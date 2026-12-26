#if canImport(SwiftUI)
import AutauCore
import SwiftUI

/// Notes on a grid of time and tone, under a ruler and beside a keyboard.
///
/// An empty scroll view gives the scrolling of the platform; canvases that stay in place draw what is in sight.
struct PianoRollView: View {
    @ObservedObject var model: EditorModel
    @Binding var layout: PianoRollLayout

    static let keyboardWidth: CGFloat = 48
    private static let rulerHeight: CGFloat = 38
    private nonisolated static let space = "pianoRoll"

    @Environment(\.colorScheme) private var colorScheme
    /// The corner of the grid that is at the top left.
    @State private var offset = CGPoint.zero
    /// Where to scroll to next.
    @State private var target = CGPoint.zero
    @State private var scrollCount = 0
    /// The layout when a pinch began, and what was between the fingers then, from the corner of the song.
    @State private var pinchStart: PianoRollLayout?
    @State private var pinched = CGPoint.zero
    @State private var isPinchVertical = false
    /// The drag that goes on, and the rectangle it selects notes with.
    @State private var drag: (any EditorDrag)?
    @State private var range: CGRect?
    /// What a vibrato is being set to, and where the finger is.
    @State private var vibrato: (text: String, place: CGPoint)?
    /// When the touch that goes on has been held long enough to select.
    @State private var hold: Task<Void, Never>?
    @State private var isHeld = false
    /// Goes back by itself, also when the system takes the touch away and the drag never ends.
    @GestureState private var isTouching = false
    @FocusState private var isTyping: Bool
    /// How far down the grid was scrolled before the keyboard took its room.
    @State private var heightBeforeTyping: CGFloat?
    /// The height of the grid that `offset` was chosen for.
    @State private var settledHeight: CGFloat?
    /// The song that was scrolled to when it was opened.
    @State private var shownSong: String?
    #if os(macOS)
    @State private var mouse = Mouse()
    #endif
    @State private var barSize = CGSize(width: 330, height: 44)
    /// What the keys that were held when the touch began do to the selection.
    @State private var change: SelectionChange?
    /// A touch on the ruler: whether it has been held, and the range that it chooses, in ticks.
    @State private var isRulerHeld = false
    @State private var rulerHold: Task<Void, Never>?
    @State private var chosenLoop: Range<Int>?
    /// The place whose menu is open.
    @State private var rulerTick: Int?
    /// The key that sounds.
    @State private var key: Int?

    var body: some View {
        GeometryReader { geometry in
            let panels = RollPanels(height: geometry.size.height, settings: model.settings, isLyricEdited: model.lyricIndex != nil)
            VStack(spacing: 0) {
                roll
                if panels.arePhonemesShown {
                    PhonemeStrip(model: model, roll: layout, left: offset.x) { scroll(to: CGPoint(x: $0, y: offset.y)) }
                        .frame(height: RollPanels.phonemeHeight)
                }
                if let height = panels.expressionHeight {
                    ExpressionPanel(model: model, roll: layout, left: offset.x, height: height) { scroll(to: CGPoint(x: $0, y: offset.y)) }
                }
            }
        }
    }

    private var roll: some View {
        GeometryReader { geometry in
            let grid = CGSize(width: max(0, geometry.size.width - Self.keyboardWidth), height: max(0, geometry.size.height - Self.rulerHeight))
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in draw(in: context, grid: grid) }
                TimelineView(.animation(minimumInterval: model.status.isPlaying ? nil : 0.1, paused: !model.status.isPlaying && model.player != nil)) { _ in
                    playhead(at: model.playhead, grid: grid)
                }
                scrollView(grid: grid)
                keyboard
                #if os(macOS)
                MouseArea(mouse: mouse, menu: { menu(at: $0, grid: grid) }) { pointer(at: $0, grid: grid, change: $1) }
                #endif
                noteBar(grid: grid)
                lyricField(grid: grid)
                ruler
                notices
            }
            .onAppear { showSong(grid: grid) }
            .onChange(of: model.document.score.name) { _ in showSong(grid: grid) }
            .onChange(of: model.openedSongs) { _ in
                shownSong = nil
                showSong(grid: grid)
            }
            .onChange(of: layout) { [layout] new in
                model.settings.fittingGrid = .fitting(new)
                guard pinchStart == nil else { return }
                // Keeps the playhead where it is, or the middle when that is out of sight.
                let playhead = layout.x(ofTick: Double(model.timeAxis.tick(atMilliseconds: model.playhead * 1000))) - offset.x
                let x = (0...grid.width).contains(playhead) ? playhead : grid.width / 2, y = grid.height / 2
                scroll(to: CGPoint(x: new.x(ofTick: layout.tick(atX: offset.x + x)) - x, y: (offset.y + y) / layout.rowHeight * new.rowHeight - y))
            }
            .onChange(of: model.cursorMoves) { _ in
                let x = x(ofSeconds: model.cursor)
                if !(offset.x...offset.x + grid.width * 0.95).contains(x) { scroll(to: CGPoint(x: x - grid.width * 0.05, y: offset.y)) }
            }
            .onChange(of: model.revealed.count) { _ in reveal(model.revealed.note, grid: grid) }
            .task(id: grid.height) {
                // Hosts change the size of plugins. Once that is over, the same tones are in the middle again.
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled, model.lyricIndex == nil, grid.height > 0 else { return }
                if let old = settledHeight, old != grid.height {
                    scroll(to: CGPoint(x: offset.x, y: offset.y + (old - grid.height) / 2))
                }
                settledHeight = grid.height
            }
            .task(id: Following(isPlaying: model.status.isPlaying, width: grid.width)) {
                var wasVisible = true
                while model.status.isPlaying, !Task.isCancelled {
                    wasVisible = follow(width: grid.width, wasVisible: wasVisible)
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
        }
        .clipped()
    }

    // MARK: Scrolling

    private func scrollView(grid: CGSize) -> some View {
        ScrollViewReader { proxy in
            ScrollView([.horizontal, .vertical]) {
                Color.clear
                    .frame(width: Self.keyboardWidth + layout.width(of: model.document.score), height: Self.rulerHeight + layout.height)
                    .contentShape(Rectangle())
                    .overlay(alignment: .topLeading) {
                        Color.clear.frame(width: 1, height: 1).id("target")
                            .padding(.leading, target.x).padding(.top, target.y)
                    }
                    .gesture(SpatialTapGesture().onEnded { model.tap(at: position($0.location), layout: layout) })
                    .overlay { noteGestures }
                    #if canImport(UIKit)
                    .background { ScrollGestures(canHold: { canHold($0, grid: grid) }, pinch: pinch, hold: holdMoved) }
                    #endif
                    .onGeometryChange(for: CGPoint.self) { geometry in
                        geometry.frame(in: .named(Self.space)).origin
                    } action: { origin in
                        offset = CGPoint(x: -origin.x, y: -origin.y)
                    }
            }
            .coordinateSpace(name: Self.space)
            .onChange(of: scrollCount) { _ in
                // Once the target has moved.
                DispatchQueue.main.async { proxy.scrollTo("target", anchor: .topLeading) }
            }
        }
        #if os(macOS)
        .simultaneousGesture(MagnificationGesture()
            .onChanged { scale in
                let middle = CGPoint(x: Self.keyboardWidth + grid.width / 2, y: Self.rulerHeight + grid.height / 2)
                let center = mouse.pinchPlace ?? middle
                if pinchStart == nil { beginPinch(isVertical: NSEvent.modifierFlags.contains(.option), center: center) }
                zoom(by: scale, center: center)
            }
            .onEnded { _ in endPinch() })
        #endif
    }

    /// - Parameter center: from the corner of what is in sight, with the ruler and the keyboard.
    private func beginPinch(isVertical: Bool, center: CGPoint) {
        pinchStart = layout
        isPinchVertical = isVertical
        let center = position(center)
        pinched = CGPoint(x: max(0, center.x) + offset.x, y: max(0, center.y) + offset.y)
    }

    /// Keeps what was between the fingers, or under the pointer, there.
    private func zoom(by scale: CGFloat, center: CGPoint) {
        guard let start = pinchStart, scale.isFinite else { return }
        if isPinchVertical { layout.rowHeight = start.rowHeight * scale } else { layout.pointsPerQuarter = start.pointsPerQuarter * scale }
        let center = position(center)
        scroll(to: CGPoint(x: pinched.x / start.pointsPerQuarter * layout.pointsPerQuarter - max(0, center.x),
                           y: pinched.y / start.rowHeight * layout.rowHeight - max(0, center.y)))
    }

    /// The last change is still to come to `onChange`.
    private func endPinch() { DispatchQueue.main.async { pinchStart = nil } }

    #if os(macOS)
    /// For a click with the right button.
    private func menu(at place: CGPoint, grid: CGSize) -> [NoteMenuItem] {
        let place = position(place)
        guard CGRect(origin: .zero, size: grid).contains(place) else { return [] }
        return model.menu(at: CGPoint(x: place.x + offset.x, y: place.y + offset.y), layout: layout)
    }

    private func pointer(at place: CGPoint, grid: CGSize, change: SelectionChange) -> PointerShape? {
        let place = position(place), point = CGPoint(x: place.x + offset.x, y: place.y + offset.y)
        // The keys sound.
        if place.x < 0 { return place.y < 0 ? .arrow : .hand }
        if place.y < 0 || noticeFrames(grid: grid).contains(where: { $0.contains(place) }) { return .arrow }
        // The field for a lyric has its own.
        if let index = model.lyricIndex, model.content.score.notes.indices.contains(index) {
            let frame = layout.frame(of: model.content.score.notes[index])
            if CGRect(x: frame.minX, y: frame.midY - 15, width: max(frame.width, 96), height: 30).contains(point) { return nil }
        }
        return model.content.pointer(at: point, layout: layout, timeAxis: model.timeAxis,
                                     settings: model.settings, hasVibratoHandles: model.hasVibratoHandles, change: change)
    }
    #endif

    #if canImport(UIKit)
    private func pinch(_ pinch: ScrollGestures.Pinch) {
        switch pinch {
        case .began(let isVertical, let center):
            cancelDrag()
            beginPinch(isVertical: isVertical, center: center)
        case .changed(let scale, let center): zoom(by: scale, center: center)
        case .ended: endPinch()
        }
    }

    /// Where there is no note, one finger scrolls unless it is held first; then it selects with a rectangle.
    private func canHold(_ point: CGPoint, grid: CGSize) -> Bool {
        guard model.settings.tool == .select, !takesAllTouches, !gestureArea.path(in: .infinite).contains(point) else { return false }
        // It gets the touches on what lies over it too.
        let place = CGPoint(x: position(point).x - offset.x, y: position(point).y - offset.y)
        return place.x >= 0 && place.y >= 0 && !noticeFrames(grid: grid).contains { $0.contains(place) }
            && barFrame(grid: grid)?.contains(place) != true
    }

    private func holdMoved(_ hold: ScrollGestures.Hold) {
        switch hold {
        case .moved(let from, let to):
            guard let drag = drag ?? model.beginRange(at: position(from), layout: layout) else { return }
            move(drag, to: position(to))
        case .ended(let from, let to):
            // Without a move, there is nothing to choose.
            if hypot(from.x - to.x, from.y - to.y) < NoteDrag.minimumDistance { cancelDrag() } else { end(at: position(to)) }
        case .cancelled: cancelDrag()
        }
    }
    #endif

    // MARK: Drags

    private func move(_ drag: any EditorDrag, to point: CGPoint) {
        var drag = drag
        model.show(drag.content(at: point))
        range = drag.range(to: point)
        vibrato = (drag as? VibratoDrag).map { ("\($0.kind.title) \(Int($0.value(at: point))) \($0.kind.unit)", point) }
        model.hear(drag, at: point)
        self.drag = drag
        #if os(macOS)
        if (drag as? NoteDrag)?.moves == true || drag is PitchPointDrag { mouse.show(.closedHand) }
        #endif
    }

    private func end(at point: CGPoint) {
        guard var drag else { return }
        model.endDrag(drag.content(at: point))
        forgetDrag()
    }

    private func forgetDrag() {
        drag = nil
        range = nil
        vibrato = nil
        model.endGuide()
        #if os(macOS)
        mouse.update()
        #endif
    }

    private func cancelDrag() {
        hold?.cancel()
        guard drag != nil else { return }
        forgetDrag()
        model.show(nil)
    }

    /// From the corner of what scrolls to that of the grid.
    private func position(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - Self.keyboardWidth, y: point.y - Self.rulerHeight)
    }

    /// Takes the touches that are not for scrolling: those on notes, and with some tools all of them. A mouse does not
    /// scroll, so there it is always all.
    private var noteGestures: some View {
        Color.clear
            .contentShape(gestureArea)
            .gesture(DragGesture(minimumDistance: 0)
                .updating($isTouching) { _, isTouching, _ in isTouching = true }
                .onChanged { value in
                    guard pinchStart == nil else { return }
                    let change = change ?? .byKeys
                    self.change = change
                    let start = position(value.startLocation)
                    if drag == nil, hypot(value.translation.width, value.translation.height) < NoteDrag.minimumDistance {
                        if hold == nil { beginHold(at: start, change: change) }
                        return
                    }
                    hold?.cancel()
                    guard let drag = drag ?? model.beginDrag(at: start, layout: layout, change: change) else { return }
                    move(drag, to: position(value.location))
                }
                .onEnded { value in
                    guard pinchStart == nil else { return }
                    if drag != nil {
                        end(at: position(value.location))
                    } else if !isHeld {
                        model.tap(at: position(value.startLocation), layout: layout, change: change ?? .replace)
                    }
                })
            .onChange(of: isTouching) { isTouching in
                guard !isTouching else { return }
                hold?.cancel()
                hold = nil
                isHeld = false
                change = nil
                // Those that ended have none any more.
                cancelDrag()
            }
    }

    /// Selects the note under a finger that stays, without going on to its lyric.
    private func beginHold(at point: CGPoint, change: SelectionChange) {
        hold = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, drag == nil, model.settings.tool == .select || model.settings.tool == .draw,
                  layout.hit(at: point, in: model.document.score.notes) != nil else { return }
            isHeld = true
            model.tap(at: point, layout: layout, isLong: true, change: change)
        }
    }


    private var takesAllTouches: Bool {
        #if os(macOS)
        true
        #else
        // Two fingers still scroll.
        model.settings.tool == .drawPitch || model.settings.tool == .draw || model.settings.isSelectingSeveral
        #endif
    }

    private var gestureArea: GestureArea {
        GestureArea(isEverywhere: takesAllTouches, notes: model.document.score.notes,
                    bends: model.settings.tool == .pitchPoint ? model.document.score.pitchPointPlaces(timeAxis: model.timeAxis) : nil,
                    vibrato: model.hasVibratoHandles ? model.content.singleNote.map { layout.vibratoReach(of: model.content.score.notes[$0]) } ?? [] : [],
                    layout: layout, origin: CGPoint(x: Self.keyboardWidth, y: Self.rulerHeight))
    }

    private struct GestureArea: Shape {
        var isEverywhere: Bool
        var notes: [Note]
        /// With the tool for pitch points, which takes these instead of notes.
        var bends: [[PitchPointPlace]]?
        /// Where the handles of a vibrato are.
        var vibrato: [CGRect]
        var layout: PianoRollLayout
        var origin: CGPoint

        func path(in rect: CGRect) -> Path {
            if isEverywhere { return Path(rect) }
            var path = Path()
            if let bends {
                let reach = PianoRollLayout.pointReach
                for places in bends {
                    if let frame = layout.reach(ofBend: places) { path.addRect(frame.offsetBy(dx: origin.x, dy: origin.y).intersection(rect)) }
                    for place in places {
                        let position = layout.position(of: place)
                        path.addEllipse(in: CGRect(x: position.x - reach, y: position.y - reach, width: 2 * reach, height: 2 * reach)
                            .offsetBy(dx: origin.x, dy: origin.y))
                    }
                }
                return path
            }
            for reach in vibrato { path.addRect(reach.offsetBy(dx: origin.x, dy: origin.y)) }
            for note in notes {
                var frame = layout.frame(of: note)
                frame.size.width += PianoRollLayout.endMargin
                path.addRect(frame.offsetBy(dx: origin.x, dy: origin.y).intersection(rect))
            }
            return path
        }
    }

    /// Sounds as long as it is touched, also the keys that the finger goes on to.
    private var keyboard: some View {
        Color.clear.contentShape(Rectangle()).frame(width: Self.keyboardWidth)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let tone = layout.tone(atY: value.location.y - Self.rulerHeight + offset.y)
                    guard tone != key else { return }
                    key = tone
                    model.guide(tone)
                }
                .onEnded { _ in
                    key = nil
                    model.endGuide()
                })
            .onDisappear { model.endGuide() }
            .accessibilityLabel("鍵盤")
    }

    // MARK: Next to the notes

    @ViewBuilder
    private func noteBar(grid: CGSize) -> some View {
        if hasNoteBar, drag == nil, pinchStart == nil, model.lyricIndex == nil, !model.isBarHidden, model.settings.tool != .drawPitch, grid.height >= 130,
           let frame = barFrame(grid: grid) {
            NoteBar(model: model)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { barSize = $0 }
                .offset(x: Self.keyboardWidth + frame.minX, y: Self.rulerHeight + frame.minY)
                #if os(macOS)
                // Only text, which notes under it can be clicked through.
                .allowsHitTesting(false)
                #endif
        }
    }

    private var hasNoteBar: Bool {
        #if os(macOS)
        model.problem != nil
        #else
        true
        #endif
    }

    private func barFrame(grid: CGSize) -> CGRect? {
        let content = model.content, room = CGRect(origin: .zero, size: grid)
        func shown(_ frame: CGRect) -> CGRect { frame.offsetBy(dx: -offset.x, dy: -offset.y) }
        let notes = content.score.notes.map { shown(layout.frame(of: $0)) }, others = notes.filter(room.intersects) + noticeFrames(grid: grid)
        var below: CGFloat = 0
        if model.settings.tool == .pitchPoint {
            // Pitch points are taken above and below the notes too.
            below = PianoRollLayout.pointReach
        } else if model.hasVibratoHandles, let single = content.singleNote, let reach = layout.vibratoReach(of: content.score.notes[single]).first {
            below = shown(reach).maxY - notes[single].maxY
        }
        return PianoRollLayout.barFrame(size: barSize, selected: content.selection.filter(notes.indices.contains).map { notes[$0] },
                                        notes: others, room: room, below: below)
    }

    /// Where `notices` are, about.
    private func noticeFrames(grid: CGSize) -> [CGRect] {
        var frames: [CGRect] = []
        if !model.status.problems.isEmpty { frames.append(CGRect(x: grid.width - 200, y: 4, width: 200, height: 40)) }
        if model.status.isTempoWrong { frames.append(CGRect(x: grid.width - 380, y: 4 + 38 * CGFloat(frames.count), width: 380, height: 40)) }
        return frames
    }

    /// What is wrong with the song, at the top right.
    private var notices: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if !model.status.problems.isEmpty {
                Button { model.showNextProblem() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text("歌えない音 \(model.status.problems.count)")
                        Image(systemName: "chevron.right")
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(Capsule().fill(.regularMaterial))
                    .overlay(Capsule().stroke(Color.orange, lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("歌えない音符へ順に移ります。")
                .accessibilityHint("歌えない音符へ順に移ります。")
            }
            if model.status.isTempoWrong {
                Label("DAW と曲のテンポが違うため、位置がずれます。", systemImage: "metronome")
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(Capsule().fill(.regularMaterial))
                    .overlay(Capsule().stroke(Color.orange, lineWidth: 1))
                    .allowsHitTesting(false)
            }
        }
        .font(.callout)
        .foregroundColor(.orange)
        .padding(.trailing, 10)
        .padding(.top, Self.rulerHeight + 8)
        .frame(maxWidth: .infinity, alignment: .topTrailing)
    }

    // MARK: Lyrics

    @ViewBuilder
    private func lyricField(grid: CGSize) -> some View {
        if let index = model.lyricIndex, model.document.score.notes.indices.contains(index) {
            let frame = layout.frame(of: model.document.score.notes[index])
            TextField(model.document.score.notes[index].lyric, text: $model.lyric)
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .focused($isTyping)
                .onSubmit { submitLyric() }
                .modifier(TabKey(action: submitLyric))
                .padding(.horizontal, 6)
                .frame(width: max(frame.width, 96), height: 30)
                .background(RoundedRectangle(cornerRadius: 6).fill(.background).shadow(radius: 3))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: 2))
                .overlay(alignment: .topLeading) { typedKana.offset(y: 34) }
                .offset(x: Self.keyboardWidth + frame.minX - offset.x, y: Self.rulerHeight + frame.midY - 15 - offset.y)
                .onAppear {
                    isTyping = true
                    heightBeforeTyping = offset.y
                    reveal(index, grid: grid)
                }
                .onDisappear {
                    if let y = heightBeforeTyping { scroll(to: CGPoint(x: offset.x, y: y)) }
                    heightBeforeTyping = nil
                }
                .onChange(of: isTyping) { isTyping in
                    guard !isTyping else { return }
                    // Unless it only goes on to the next note.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        if !self.isTyping { model.endLyric() }
                    }
                }
                .onChange(of: index) { reveal($0, grid: grid) }
                .onChange(of: grid.height) { reveal(index, grid: CGSize(width: grid.width, height: $0)) }
                .accessibilityLabel("歌詞")
        }
    }

    /// What romaji becomes, where no input method shows it.
    @ViewBuilder
    private var typedKana: some View {
        let kana = model.lyrics(from: model.lyric)
        // An "n" may be the first letter of what an input method makes.
        if kana != model.lyric, model.lyric != "n" {
            Text(kana)
                .font(.system(size: 14))
                .fixedSize()
                .padding(.horizontal, 6)
                .frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(.background).shadow(radius: 2))
                .allowsHitTesting(false)
        }
    }

    private func submitLyric() {
        model.submitLyric()
        // The field gives up the focus when it submits.
        if model.lyricIndex != nil { DispatchQueue.main.async { isTyping = true } }
    }

    /// Where it can be told apart from typing.
    private struct TabKey: ViewModifier {
        var action: () -> Void

        func body(content: Content) -> some View {
            if #available(iOS 17, macOS 14, *) {
                content.onKeyPress(.tab) {
                    action()
                    return .handled
                }
            } else {
                content
            }
        }
    }

    /// Scrolls to a note that is out of sight, such as under the keyboard of the screen.
    private func reveal(_ index: Int, grid: CGSize) {
        guard model.document.score.notes.indices.contains(index) else { return }
        let frame = layout.frame(of: model.document.score.notes[index])
        var corner = offset
        if frame.minX < offset.x || frame.minX + 96 > offset.x + grid.width { corner.x = frame.minX - grid.width * 0.2 }
        if frame.minY < offset.y + 8 || frame.maxY > offset.y + grid.height - 8 { corner.y = frame.midY - grid.height / 2 }
        if corner != offset { scroll(to: corner) }
    }

    private func scroll(to point: CGPoint) {
        target = CGPoint(x: max(0, point.x), y: max(0, point.y))
        scrollCount += 1
    }

    private func showSong(grid: CGSize) {
        guard grid.height > 0, shownSong != model.document.score.name else { return }
        shownSong = model.document.score.name
        scroll(to: layout.start(of: model.document.score, visibleHeight: grid.height))
    }

    private struct Following: Equatable {
        var isPlaying: Bool
        var width: CGFloat
    }

    /// Turns the page when the playhead leaves it, but lets the user look elsewhere. Returns whether the playhead is
    /// in sight.
    private func follow(width: CGFloat, wasVisible: Bool) -> Bool {
        let x = x(ofSeconds: model.playhead)
        let isVisible = x >= offset.x && x <= offset.x + width * 0.95
        if wasVisible, !isVisible {
            scroll(to: CGPoint(x: x - width * 0.05, y: offset.y))
        }
        return isVisible
    }

    private func x(ofSeconds seconds: Double) -> CGFloat {
        layout.x(ofTick: Double(model.timeAxis.tick(atMilliseconds: seconds * 1000)))
    }

    // MARK: Drawing

    private func draw(in context: GraphicsContext, grid: CGSize) {
        let colors = PianoRollColors(isDark: colorScheme == .dark)
        let area = CGRect(x: Self.keyboardWidth, y: Self.rulerHeight, width: grid.width, height: grid.height)
        let visible = CGRect(origin: offset, size: grid)
        let tones = layout.tones(from: visible.minY, to: visible.maxY)
        let lines = layout.lines(from: visible.minX, to: visible.maxX, grid: model.settings.gridStep)

        var inside = context
        inside.clip(to: Path(area))
        inside.translateBy(x: area.minX - offset.x, y: area.minY - offset.y)
        drawGrid(tones, lines, in: inside, visible: visible, colors: colors)
        drawNotes(in: inside, visible: visible, colors: colors)
        if model.settings.tool == .pitchPoint { drawPitchPoints(in: inside, visible: visible, colors: colors) }
        if model.hasVibratoHandles, let index = model.content.singleNote { drawVibrato(of: model.content.score.notes[index], in: inside, visible: visible, colors: colors) }
        if let range {
            inside.fill(Path(range), with: .color(.accentColor.opacity(0.15)))
            inside.stroke(Path(range), with: .color(.accentColor), lineWidth: 1)
        }
        drawRuler(lines, in: context, area: area, colors: colors)
        drawKeyboard(tones, in: context, area: area, colors: colors)
    }

    private func drawGrid(_ tones: ClosedRange<Int>, _ lines: [PianoRollLayout.Line], in context: GraphicsContext, visible: CGRect,
                          colors: PianoRollColors) {
        context.fill(Path(visible), with: .color(colors.whiteRow))
        for tone in tones {
            let row = CGRect(x: visible.minX, y: layout.y(ofTone: tone), width: visible.width, height: layout.rowHeight)
            if tone % 12 == 0 {
                context.fill(Path(row), with: .color(colors.cRow))
                context.fill(Path(CGRect(x: row.minX, y: row.maxY - 0.5, width: row.width, height: 1)), with: .color(colors.barLine))
            } else if PianoRollLayout.isBlackKey(tone) {
                context.fill(Path(row), with: .color(colors.blackRow))
            }
        }
        colors.draw(lines, in: context, visible: visible, layout: layout)
    }

    private func drawNotes(in context: GraphicsContext, visible: CGRect, colors: PianoRollColors) {
        let selection = model.content.selection
        let notes = model.content.score.notes.enumerated().compactMap { index, note in
            let frame = layout.frame(of: note)
            let isSelected = selection.contains(index)
            // What a drag is about to change has not been looked at yet.
            let isProblem = model.preview == nil && model.status.problems[index] != nil
            let isWaiting = model.preview == nil && model.status.unfinishedNotes.contains(index)
            return frame.intersects(visible) ? (note: note, frame: frame, fill: colors.fill(isSelected: isSelected, isProblem: isProblem, isWaiting: isWaiting),
                                                border: isSelected ? Color.accentColor : isProblem ? colors.problemBorder : isWaiting ? colors.waitingBorder : colors.noteBorder,
                                                isSelected: isSelected, isProblem: isProblem) : nil
        }
        for note in notes {
            let shape = Path(note.frame.insetBy(dx: 0.5, dy: 0.5))
            context.fill(shape, with: .color(note.fill))
            context.stroke(shape, with: .color(note.border),
                           style: StrokeStyle(lineWidth: note.isSelected ? 2 : 1, dash: note.isProblem ? [4, 3] : []))
        }
        // The tools for the pitch are of no use without it.
        if model.settings.isPitchShown || model.settings.tool == .pitchPoint || model.settings.tool == .drawPitch {
            drawPitch(in: context, visible: visible, colors: colors)
        }
        for (note, frame, fill, _, _, _) in notes where frame.width >= 10 {
            let text = context.resolve(Text(note.lyric).font(.system(size: 14)).foregroundColor(colors.lyric))
            let size = text.measure(in: CGSize(width: 1000, height: layout.rowHeight))
            var context = context
            if model.settings.tool == .pitchPoint {
                // Above the note, as pitch points are where the lyric would be.
                context.clip(to: Path(frame.offsetBy(dx: 0, dy: -layout.rowHeight)))
                context.draw(text, at: CGPoint(x: frame.minX + 4, y: frame.midY - layout.rowHeight), anchor: .leading)
                continue
            }
            context.clip(to: Path(frame.insetBy(dx: 1, dy: 1)))
            // Keeps the pitch line from crossing the lyric.
            context.fill(Path(CGRect(x: frame.minX + 3, y: frame.minY, width: size.width + 2, height: frame.height)),
                         with: .color(fill))
            context.draw(text, at: CGPoint(x: frame.minX + 4, y: frame.midY), anchor: .leading)
        }
    }

    private func drawPitch(in context: GraphicsContext, visible: CGRect, colors: PianoRollColors) {
        let spacing = layout.x(ofTick: Double(PitchLine.interval))
        // No more than a value per point.
        let step = max(1, Int((1 / spacing).rounded(.up)))
        for line in model.pitchLines {
            let left = layout.x(ofTick: Double(line.start))
            let last = line.tones.count - 1
            guard left <= visible.maxX, left + CGFloat(last) * spacing >= visible.minX else { continue }
            let from = max(0, Int((visible.minX - left) / spacing) - step) / step * step
            let to = min(last, Int((visible.maxX - left) / spacing) + step)
            var path = Path()
            for index in Array(stride(from: from, to: to, by: step)) + [to] {
                let point = CGPoint(x: left + CGFloat(index) * spacing, y: layout.y(ofPitch: line.tones[index]))
                if index == from { path.move(to: point) } else { path.addLine(to: point) }
            }
            context.stroke(path, with: .color(colors.pitch), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
    }

    private func drawPitchPoints(in context: GraphicsContext, visible: CGRect, colors: PianoRollColors) {
        let content = model.content
        for (note, places) in content.score.pitchPointPlaces(timeAxis: model.timeAxis).enumerated() {
            guard let reach = layout.reach(ofBend: places), reach.insetBy(dx: -8, dy: 0).intersects(visible) else { continue }
            for (index, place) in places.enumerated() {
                let position = layout.position(of: place)
                let isSelected = content.pitchPoint == PitchPointIndex(note: note, point: index)
                let radius: CGFloat = isSelected ? 7 : 4.5
                let circle = Path(ellipseIn: CGRect(x: position.x - radius, y: position.y - radius, width: 2 * radius, height: 2 * radius))
                context.fill(circle, with: .color(isSelected ? .accentColor : colors.whiteRow))
                context.stroke(circle, with: .color(isSelected ? .white : colors.pitch), lineWidth: 2)
            }
        }
    }

    private func drawVibrato(of note: Note, in context: GraphicsContext, visible: CGRect, colors: PianoRollColors) {
        let handles = layout.vibratoHandles(of: note)
        guard let first = handles.first, let last = handles.last else { return }
        var line = Path()
        line.move(to: first.position)
        line.addLine(to: last.position)
        context.stroke(line, with: .color(colors.pitch), lineWidth: 1.5)
        for (handle, position) in handles {
            let circle = Path(ellipseIn: CGRect(x: position.x - 11, y: position.y - 11, width: 22, height: 22))
            context.fill(circle, with: .color(colors.whiteRow))
            context.stroke(circle, with: .color(colors.pitch), lineWidth: 1.5)
            context.draw(Text(Image(systemName: handle.image)).font(.system(size: 11, weight: .semibold)).foregroundColor(colors.pitch), at: position)
        }
        guard let vibrato else { return }
        let text = context.resolve(Text(vibrato.text).font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundColor(.primary))
        let size = text.measure(in: CGSize(width: 1000, height: 100))
        // Above the finger.
        let frame = CGRect(x: min(max(vibrato.place.x - size.width / 2, visible.minX + 6), visible.maxX - size.width - 6),
                           y: max(first.position.y - 70 - layout.rowHeight, visible.minY + 4), width: size.width, height: size.height)
        context.fill(Path(roundedRect: frame.insetBy(dx: -6, dy: -3), cornerRadius: 5), with: .color(colors.ruler))
        context.draw(text, in: frame)
    }

    private func drawRuler(_ lines: [PianoRollLayout.Line], in context: GraphicsContext, area: CGRect, colors: PianoRollColors) {
        context.fill(Path(CGRect(x: 0, y: 0, width: area.maxX, height: area.minY)), with: .color(colors.ruler))
        context.fill(Path(CGRect(x: 0, y: area.minY - 1, width: area.maxX, height: 1)), with: .color(colors.barLine))
        var ruler = context
        ruler.clip(to: Path(CGRect(x: area.minX, y: 0, width: area.width, height: area.minY)))
        ruler.translateBy(x: area.minX - offset.x, y: 0)
        if let loop = chosenLoop ?? model.loop {
            let left = layout.x(ofTick: Double(loop.lowerBound)), right = layout.x(ofTick: Double(loop.upperBound))
            let isOn = chosenLoop != nil || model.isLooping
            ruler.fill(Path(CGRect(x: left, y: 0, width: right - left, height: area.minY - 1)), with: .color(isOn ? .accentColor.opacity(0.3) : .gray.opacity(0.3)))
        }
        for line in lines {
            guard let number = line.barNumber else { continue }
            let x = layout.x(ofTick: Double(line.tick))
            ruler.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1, height: area.minY)), with: .color(colors.barLine))
            ruler.draw(Text("\(number)").font(.system(size: 12).monospacedDigit()).foregroundColor(.primary),
                       at: CGPoint(x: x + 6, y: area.minY * 0.28), anchor: .leading)
        }
        for tempo in shownTempos where tempo.x <= offset.x + area.width {
            ruler.draw(Text(Self.text(ofTempo: tempo.bpm)).font(.system(size: 11).monospacedDigit()).foregroundColor(.secondary),
                       at: CGPoint(x: tempo.x, y: area.minY * 0.72), anchor: .leading)
        }
    }

    private static func text(ofTempo bpm: Double) -> String { "♩=" + String(format: "%.2f", bpm) }

    /// Those with room on the ruler, which none has that would cover the one before.
    private var shownTempos: [(tick: Int, bpm: Double, x: CGFloat, width: CGFloat)] {
        var shown: [(tick: Int, bpm: Double, x: CGFloat, width: CGFloat)] = []
        for tempo in model.document.score.tempos {
            let x = layout.x(ofTick: Double(tempo.position)) + 6
            guard x >= shown.last.map({ $0.x + $0.width }) ?? -.infinity else { continue }
            // Digits of this font are this wide.
            shown.append((tempo.position, tempo.bpm, x, CGFloat(Self.text(ofTempo: tempo.bpm).count) * 7 + 6))
        }
        return shown
    }

    private func drawKeyboard(_ tones: ClosedRange<Int>, in context: GraphicsContext, area: CGRect, colors: PianoRollColors) {
        var keyboard = context
        keyboard.clip(to: Path(CGRect(x: 0, y: area.minY, width: area.minX, height: area.height)))
        keyboard.translateBy(x: 0, y: area.minY - offset.y)
        let height = layout.rowHeight
        keyboard.fill(Path(CGRect(x: 0, y: offset.y, width: area.minX, height: area.height)), with: .color(.white))
        for tone in tones {
            let y = layout.y(ofTone: tone)
            if PianoRollLayout.isBlackKey(tone) {
                // The white keys on both sides meet behind it.
                keyboard.fill(Path(CGRect(x: 0, y: y + height / 2 - 0.5, width: area.minX, height: 1)), with: .color(colors.keyLine))
                keyboard.fill(Path(CGRect(x: 0, y: y + 0.5, width: area.minX * 0.6, height: height - 1)), with: .color(colors.blackKey))
            } else if tone % 12 == 0 || tone % 12 == 5 {
                keyboard.fill(Path(CGRect(x: 0, y: y + height - 0.5, width: area.minX, height: 1)), with: .color(colors.keyLine))
            }
            if tone == key { keyboard.fill(Path(CGRect(x: 0, y: y, width: area.minX, height: height)), with: .color(.accentColor.opacity(0.5))) }
            if tone % 12 == 0 {
                keyboard.draw(Text(PianoRollLayout.name(ofTone: tone)).font(.system(size: 11)).foregroundColor(.black),
                              at: CGPoint(x: area.minX - 5, y: y + height / 2), anchor: .trailing)
            }
        }
        context.fill(Path(CGRect(x: area.minX - 1, y: 0, width: 1, height: area.maxY)), with: .color(colors.barLine))
    }

    private func playhead(at seconds: Double, grid: CGSize) -> some View {
        let x = x(ofSeconds: seconds) - offset.x
        return Rectangle()
            .fill(Color.blue)
            .frame(width: 1.5, height: grid.height + Self.rulerHeight)
            .offset(x: Self.keyboardWidth + x - 0.75)
            .opacity(x >= 0 && x <= grid.width ? 1 : 0)
    }

    // MARK: Ruler

    /// Moves the playhead, where it is not the host's. Held first, it chooses the range to loop, or opens a menu.
    private var ruler: some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($isTouching) { _, isTouching, _ in isTouching = true }
                .onChanged { value in
                    let isStill = hypot(value.translation.width, value.translation.height) < NoteDrag.minimumDistance
                    if rulerHold == nil {
                        rulerHold = Task {
                            try? await Task.sleep(for: .milliseconds(400))
                            if !Task.isCancelled { isRulerHeld = true }
                        }
                    }
                    guard !isStill else { return }
                    guard isRulerHeld else {
                        rulerHold?.cancel()
                        return
                    }
                    guard model.player != nil else { return }
                    let a = rulerTick(at: value.startLocation.x), b = rulerTick(at: value.location.x)
                    chosenLoop = min(a, b)..<max(a, b)
                }
                .onEnded { value in
                    if let chosenLoop {
                        model.setLoop(chosenLoop)
                    } else if isRulerHeld {
                        rulerTick = rulerTick(at: value.startLocation.x)
                    } else if let tempo = tempo(at: value.startLocation) {
                        rulerTick = tempo
                    } else if model.player != nil {
                        let tick = layout.tick(atX: value.location.x - Self.keyboardWidth + offset.x)
                        model.moveCursor(to: model.timeAxis.milliseconds(atTick: max(0, tick)) / 1000)
                    }
                    forgetRulerTouch()
                })
            .onChange(of: isTouching) { if !$0 { forgetRulerTouch() } }
            .overlay(alignment: .leading) {
                if let tick = rulerTick {
                    Color.clear.frame(width: 1)
                        .popover(isPresented: Binding(get: { rulerTick != nil }, set: { if !$0 { rulerTick = nil } })) { RulerMenu(model: model, tick: tick) }
                        .padding(.leading, max(0, Self.keyboardWidth + layout.x(ofTick: Double(tick)) - offset.x))
                }
            }
            .frame(height: Self.rulerHeight)
    }

    private func forgetRulerTouch() {
        rulerHold?.cancel()
        rulerHold = nil
        isRulerHeld = false
        chosenLoop = nil
    }

    private func rulerTick(at x: CGFloat) -> Int { max(0, model.settings.gridStep.rounded(layout.tick(atX: x - Self.keyboardWidth + offset.x))) }

    /// Where the tempo at a point changes.
    private func tempo(at point: CGPoint) -> Int? {
        let x = point.x - Self.keyboardWidth + offset.x
        guard point.x >= Self.keyboardWidth, point.y >= Self.rulerHeight * 0.45 else { return nil }
        return shownTempos.first { $0.x - 6 <= x && x <= $0.x + $0.width }?.tick
    }
}

private extension VibratoHandle {
    var image: String {
        switch self {
        case .start: "arrow.left.and.right"
        case .depth: "arrow.up.and.down"
        case .period: "waveform.path"
        }
    }
}

struct PianoRollColors {
    let isDark: Bool

    var whiteRow: Color { color(0xFFFFFF, 0x2D3039) }
    var blackRow: Color { color(0xECECF4, 0x23262E) }
    var cRow: Color { color(0xE0E9FF, 0x303E59) }
    var barLine: Color { color(0x8A93A8, 0x737C92) }
    var beatLine: Color { color(0xC3C8D4, 0x4B5160) }
    var divisionLine: Color { color(0xDFE2EA, 0x3B404C) }
    var ruler: Color { color(0xF3F4F7, 0x3A3F4C) }
    var keyLine: Color { color(0x9AA1B2, 0x9AA1B2) }
    var blackKey: Color { color(0x23262E, 0x23262E) }
    var note: Color { color(0xB5EBAE, 0x2F6547) }
    var noteBorder: Color { color(0x4C8A55, 0x7CC48C) }
    var problem: Color { color(0xFFE0B0, 0x6B4A1E) }
    var problemBorder: Color { color(0xC97A00, 0xF0A840) }
    /// Of notes that are not rendered yet.
    var waiting: Color { color(0xD3D7E0, 0x474D5C) }
    var waitingBorder: Color { color(0x8A93A8, 0x8F98AD) }
    var lyric: Color { color(0x1C1E24, 0xFFFFFF) }
    var pitch: Color { color(0xD0303F, 0xFF8F96) }

    var selected: Color { color(0x9CC8FF, 0x2C5C99) }

    func fill(isSelected: Bool, isProblem: Bool, isWaiting: Bool = false) -> Color {
        isSelected ? selected : isProblem ? problem : isWaiting ? waiting : note
    }

    func draw(_ lines: [PianoRollLayout.Line], in context: GraphicsContext, visible: CGRect, layout: PianoRollLayout) {
        for line in lines {
            let color = line.kind == .bar ? barLine : line.kind == .beat ? beatLine : divisionLine
            context.fill(Path(CGRect(x: layout.x(ofTick: Double(line.tick)) - 0.5, y: visible.minY, width: 1, height: visible.height)), with: .color(color))
        }
    }

    private func color(_ light: UInt32, _ dark: UInt32) -> Color {
        let value = isDark ? dark : light
        return Color(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}
#endif
