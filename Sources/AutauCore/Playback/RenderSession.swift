import Foundation

/// Keeps a kernel supplied with the audio of a score that changes. Rendering happens on background threads, only for
/// phrases whose sound is not known yet, from the playback position on. Safe to use from several threads, but not from
/// the audio thread.
public final class RenderSession: @unchecked Sendable {
    public struct Status: Sendable {
        public var phraseCount = 0
        /// Phrases that play, or that failed.
        public var finishedCount = 0
        /// Where the others are, in milliseconds from the start of the song. Those that touch are one.
        public var unfinished: [Range<Double>] = []
        public var problems: [RenderProblem] = []
        public var phonemes: [PhonemePlace] = []
        public var errors: [RenderError] = []
        /// Whether everything asked for so far is in.
        public var isFinished = true
    }

    private struct Request {
        var score: Score
        var startBeat: Double
        var sampleRate: Int
        /// Nothing plays without one.
        var renderer: Renderer?
        /// Counts the renderers.
        var rendererNumber = 0
    }

    /// What a clip was made from.
    private struct Key: Hashable {
        var sound: Phrase
        var sampleRate: Int
        /// Phrases name files, but those may have changed on disk when a voicebank is read again.
        var rendererNumber: Int
    }

    private struct Item {
        var phrase: Phrase
        var key: Key
        var start: Int
    }

    private struct CachedClip {
        var clip: Clip
        var lastUse: Int
    }

    private struct Plan {
        var request: Request
        var timeAxis: TimeAxis
        var items: [Item]
        var problems: [RenderProblem]
        var phonemes: [PhonemePlace]
    }

    public let kernel = RenderKernel()

    private let queue = DispatchQueue(label: "autau.render", qos: .userInitiated, attributes: .concurrent)
    private let maxWorkers: Int
    /// Bytes of audio to keep that the score does not use at the moment, for undo and the like.
    private let cacheLimit: Int
    private let availableMemory: @Sendable () -> Int?

    /// Guards everything below, and is signalled when any of it changes.
    private let condition = NSCondition()
    private var latest: Request
    private var hasRequest = false
    private var isPlanning = false
    private var plan: Plan?
    private var clips: [Key: CachedClip] = [:]
    private var errors: [Key: RenderError] = [:]
    private var inProgress: Set<Key> = []
    /// What rendering those takes.
    private var memoryInProgress = 0
    private var workers = 0
    private var useCount = 0
    private var renderCountStorage = 0

    /// - Parameters:
    ///   - workers: how many phrases to render at a time; by default one core is left alone.
    ///   - availableMemory: how many bytes the process may still use, nil without a limit; fewer are rendered at a time
    ///     when there is little.
    public init(renderer: Renderer? = nil, sampleRate: Int = Renderer.sampleRate, workers: Int? = nil, cacheLimit: Int? = nil,
                availableMemory: @escaping @Sendable () -> Int? = ProcessMemory.available) {
        latest = Request(score: Score(), startBeat: 0, sampleRate: sampleRate, renderer: renderer)
        maxWorkers = max(1, workers ?? ProcessInfo.processInfo.activeProcessorCount - 1)
        self.cacheLimit = cacheLimit ?? CacheLimit.bytes
        self.availableMemory = availableMemory
    }

    // MARK: Changes. All return at once.

    /// `startBeat`: where the host has the start of the song, in quarter notes.
    public func setScore(_ score: Score, startBeat: Double = 0) {
        request {
            $0.score = score
            $0.startBeat = startBeat
        }
    }

    public func setSampleRate(_ sampleRate: Int) {
        request { $0.sampleRate = sampleRate }
    }

    /// For another voicebank, or the same one read again.
    public func setRenderer(_ renderer: Renderer?) {
        request {
            $0.renderer = renderer
            $0.rendererNumber += 1
        }
    }

    /// Tries again what failed, when the reason may be gone.
    public func retry() { request { _ in } }

    private func request(_ change: (inout Request) -> Void) {
        condition.lock()
        defer { condition.unlock() }
        change(&latest)
        hasRequest = true
        if !isPlanning {
            isPlanning = true
            queue.async { [weak self] in
                while self?.makePlan() == true {}
            }
        }
    }

    // MARK: Results

    public var status: Status {
        kernel.collect()
        condition.lock()
        defer { condition.unlock() }
        var status = Status()
        if let plan {
            status.phraseCount = plan.items.count
            status.finishedCount = plan.items.count { clips[$0.key] != nil || errors[$0.key] != nil }
            for item in plan.items where clips[item.key] == nil && errors[item.key] == nil {
                let start = item.phrase.startMs, end = max(start, start + item.phrase.lengthMs)
                if let last = status.unfinished.last, start <= last.upperBound {
                    status.unfinished[status.unfinished.count - 1] = min(last.lowerBound, start)..<max(last.upperBound, end)
                } else {
                    status.unfinished.append(start..<end)
                }
            }
            status.problems = plan.problems
            status.phonemes = plan.phonemes
            status.errors = plan.items.compactMap { errors[$0.key] }
        }
        status.isFinished = isFinished
        return status
    }

    /// Waits until the kernel has all audio of the latest score. For offline rendering, where the host allows it.
    /// Returns false when `timeout` seconds pass first; without one there is no limit.
    @discardableResult
    public func waitUntilFinished(timeout: TimeInterval? = nil) -> Bool {
        let deadline = timeout.map { Date(timeIntervalSinceNow: $0) }
        condition.lock()
        defer { condition.unlock() }
        while !isFinished {
            if let deadline {
                if !condition.wait(until: deadline) {
                    return isFinished
                }
            } else {
                condition.wait()
            }
        }
        return true
    }

    public struct Mixdown: Sendable {
        /// What was sung. It may have changed since `waitUntilFinished`.
        public var score: Score
        public var isFinished: Bool
        /// Phrases that failed are silent.
        public var errors: [RenderError]
        /// Empty when there is nothing to sing.
        public var audio: WaveFile
    }

    /// The whole song from its start on, once `waitUntilFinished` is done.
    public func mixdown() -> Mixdown {
        condition.lock()
        let score = plan?.request.score ?? Score(), isFinished = isFinished
        let errors = (plan?.items ?? []).compactMap { self.errors[$0.key] }
        let sampleRate = plan?.request.sampleRate ?? Renderer.sampleRate
        let parts = (plan?.items ?? []).compactMap { item in clips[item.key].map { (start: item.start, clip: $0.clip) } }
        condition.unlock()
        var audio = [Float](repeating: 0, count: max(0, parts.map { $0.start + $0.clip.samples.count }.max() ?? 0))
        for part in parts {
            for k in max(0, -part.start)..<max(0, -part.start, part.clip.samples.count) {
                audio[part.start + k] += part.clip.samples[k]
            }
        }
        return Mixdown(score: score, isFinished: isFinished, errors: errors, audio: WaveFile(samples: audio, sampleRate: sampleRate))
    }

    /// How many phrases were rendered so far.
    var renderCount: Int { condition.withLock { renderCountStorage } }

    private var isFinished: Bool {
        !hasRequest && !isPlanning && (plan?.items.allSatisfy { clips[$0.key] != nil || errors[$0.key] != nil } ?? true)
    }

    // MARK: Planning

    /// Returns whether to go on. Only the latest of the requests that came in meanwhile is looked at.
    private func makePlan() -> Bool {
        condition.lock()
        guard hasRequest else {
            isPlanning = false
            condition.broadcast()
            condition.unlock()
            return false
        }
        hasRequest = false
        let request = latest
        condition.unlock()

        let made = request.renderer?.plan(of: request.score) ?? Phrase.Plan(phrases: [], problems: [], phonemes: [])
        let items = made.phrases.map { phrase in
            Item(phrase: phrase, key: Key(sound: phrase.sound, sampleRate: request.sampleRate, rendererNumber: request.rendererNumber),
                 start: Int(phrase.startMs * Double(request.sampleRate) / 1000))
        }
        let timeAxis = TimeAxis(tempos: request.score.tempos)

        condition.lock()
        defer { condition.unlock() }
        plan = Plan(request: request, timeAxis: timeAxis, items: items, problems: made.problems, phonemes: made.phonemes)
        // A failure may have been fixed since.
        errors = [:]
        useCount += 1
        for item in items {
            clips[item.key]?.lastUse = useCount
        }
        trimCache()
        publish()
        while workers < maxWorkers, workers < items.count {
            workers += 1
            queue.async { [weak self] in
                while self?.renderNext() == true {}
            }
        }
        return true
    }

    /// Drops the clips that were not used for the longest time.
    private func trimCache() {
        let unused = clips.filter { $0.value.lastUse != useCount }.sorted { $0.value.lastUse > $1.value.lastUse }
        var bytes = 0
        for (key, cached) in unused {
            bytes += cached.clip.samples.count * MemoryLayout<Float>.size
            if bytes > cacheLimit {
                clips[key] = nil
            }
        }
    }

    /// With the lock held.
    private func publish() {
        guard let plan else { return }
        kernel.publish(plan.items.compactMap { item in clips[item.key].map { (item.start, $0.clip) } }, timeAxis: plan.timeAxis,
                       sampleRate: Double(plan.request.sampleRate), startBeat: plan.request.startBeat)
        condition.broadcast()
    }

    // MARK: Rendering

    /// Returns whether to go on.
    private func renderNext() -> Bool {
        condition.lock()
        // One is always rendered. Its worker goes on with the rest when others stop here.
        guard let plan, let renderer = plan.request.renderer, let item = nextItem(of: plan),
              case let memory = renderer.memory(for: item.phrase), inProgress.isEmpty || hasRoom(for: memory) else {
            workers -= 1
            condition.unlock()
            return false
        }
        inProgress.insert(item.key)
        memoryInProgress += memory
        condition.unlock()

        let result = Result {
            let samples = try renderer.render(item.phrase).samples.map { $0 * Renderer.songGain }
            return Clip(WaveFile(samples: samples).resampled(to: item.key.sampleRate).samples)
        }

        condition.lock()
        defer { condition.unlock() }
        inProgress.remove(item.key)
        memoryInProgress -= memory
        renderCountStorage += 1
        switch result {
        case .success(let clip): clips[item.key] = CachedClip(clip: clip, lastUse: useCount)
        case .failure(let error):
            errors[item.key] = error as? RenderError ?? RenderError(alias: "", file: renderer.voicebank.directory, underlying: error)
        }
        publish()
        return true
    }

    /// Whether another phrase can be rendered besides those in progress, of which nobody knows how far they are. Half is
    /// left for the rest of the program.
    private func hasRoom(for memory: Int) -> Bool {
        availableMemory().map { memoryInProgress + memory <= $0 / 2 } ?? true
    }

    /// What plays next comes first, then what is before it.
    private func nextItem(of plan: Plan) -> Item? {
        let position = kernel.status.seconds * 1000
        var fallback: Item?
        for item in plan.items where clips[item.key] == nil && errors[item.key] == nil && !inProgress.contains(item.key) {
            if item.phrase.startMs + item.phrase.lengthMs > position {
                return item
            }
            fallback = fallback ?? item
        }
        return fallback
    }
}
