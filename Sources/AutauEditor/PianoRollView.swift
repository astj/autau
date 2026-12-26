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
    /// The width of a quarter when a pinch began.
    @State private var pinchStart: CGFloat?
    /// The drag that goes on, and the rectangle it selects notes with.
    @State private var drag: (any EditorDrag)?
    @State private var range: CGRect?
    /// Goes back by itself, also when the system takes the touch away and the drag never ends.
    @GestureState private var isTouching = false
    @FocusState private var isTyping: Bool
    /// How far down the grid was scrolled before the keyboard took its room.
    @State private var heightBeforeTyping: CGFloat?
    /// The height of the grid that `offset` was chosen for.
    @State private var settledHeight: CGFloat?
    /// The song that was scrolled to when it was opened.
    @State private var shownSong: String?

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                roll
                // Not where it would leave next to nothing for the notes, as over the keyboard of the screen.
                if model.settings.isLaneShown, geometry.size.height >= LaneView.height + 90 {
                    Divider()
                    LaneView(model: model, roll: layout, left: offset.x) { scroll(to: CGPoint(x: $0, y: offset.y)) }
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
                scrollView
                keyboard
                lyricField(grid: grid)
                ruler.frame(height: Self.rulerHeight)
            }
            .onAppear { showSong(grid: grid) }
            .onChange(of: model.document.score.name) { _ in showSong(grid: grid) }
            .onChange(of: model.openedSongs) { _ in
                shownSong = nil
                showSong(grid: grid)
            }
            .onChange(of: layout.pointsPerQuarter) { [layout] new in
                // Keeps the playhead where it is, or the middle when that is out of sight.
                let playhead = layout.x(ofTick: Double(model.timeAxis.tick(atMilliseconds: model.playhead * 1000))) - offset.x
                let anchor = (0...grid.width).contains(playhead) ? playhead : grid.width / 2
                let tick = layout.tick(atX: offset.x + anchor)
                var changed = layout
                changed.pointsPerQuarter = new
                scroll(to: CGPoint(x: changed.x(ofTick: tick) - anchor, y: offset.y))
            }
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

    private var scrollView: some View {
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
        .simultaneousGesture(MagnificationGesture()
            .onChanged { scale in
                let start = pinchStart ?? layout.pointsPerQuarter
                pinchStart = start
                layout.pointsPerQuarter = start * scale
            }
            .onEnded { _ in pinchStart = nil })
    }

    /// From the corner of what scrolls to that of the grid.
    private func position(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - Self.keyboardWidth, y: point.y - Self.rulerHeight)
    }

    /// Takes the touches that are not for scrolling: those on notes, and with the range tool all of them. A mouse does
    /// not scroll, so there it is always all.
    private var noteGestures: some View {
        Color.clear
            .contentShape(GestureArea(isEverywhere: takesAllTouches, notes: model.document.score.notes,
                                      bends: model.settings.tool == .pitchPoint ? model.document.score.pitchPointPlaces(timeAxis: model.timeAxis) : nil,
                                      layout: layout, origin: CGPoint(x: Self.keyboardWidth, y: Self.rulerHeight)))
            .gesture(DragGesture(minimumDistance: 0)
                .updating($isTouching) { _, isTouching, _ in isTouching = true }
                .onChanged { value in
                    guard drag != nil || hypot(value.translation.width, value.translation.height) >= NoteDrag.minimumDistance else { return }
                    guard var drag = drag ?? model.beginDrag(at: position(value.startLocation), layout: layout) else { return }
                    model.show(drag.content(at: position(value.location)))
                    range = drag.range(to: position(value.location))
                    self.drag = drag
                }
                .onEnded { value in
                    if var drag {
                        model.endDrag(drag.content(at: position(value.location)))
                    } else {
                        model.tap(at: position(value.startLocation), layout: layout)
                    }
                    drag = nil
                    range = nil
                })
            .onChange(of: isTouching) { isTouching in
                guard !isTouching, drag != nil else { return }
                drag = nil
                range = nil
                model.show(nil)
            }
    }

    private var takesAllTouches: Bool {
        #if os(macOS)
        true
        #else
        model.settings.tool == .range || model.settings.tool == .drawPitch
        #endif
    }

    private struct GestureArea: Shape {
        var isEverywhere: Bool
        var notes: [Note]
        /// With the tool for pitch points, which takes these instead of notes.
        var bends: [[PitchPointPlace]]?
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
            for note in notes {
                var frame = layout.frame(of: note)
                frame.size.width += PianoRollLayout.endMargin
                path.addRect(frame.offsetBy(dx: origin.x, dy: origin.y).intersection(rect))
            }
            return path
        }
    }

    /// Keeps touches on the keyboard from the notes that are scrolled under it.
    private var keyboard: some View {
        Color.clear.contentShape(Rectangle()).frame(width: Self.keyboardWidth).onTapGesture {}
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
                .onSubmit {
                    model.submitLyric()
                    // The field gives up the focus when it submits.
                    if model.lyricIndex != nil { DispatchQueue.main.async { isTyping = true } }
                }
                .padding(.horizontal, 6)
                .frame(width: max(frame.width, 96), height: 30)
                .background(RoundedRectangle(cornerRadius: 6).fill(.background).shadow(radius: 3))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: 2))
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
        let lines = layout.lines(from: visible.minX, to: visible.maxX)

        var inside = context
        inside.clip(to: Path(area))
        inside.translateBy(x: area.minX - offset.x, y: area.minY - offset.y)
        drawGrid(tones, lines, in: inside, visible: visible, colors: colors)
        drawNotes(in: inside, visible: visible, colors: colors)
        if model.settings.tool == .pitchPoint { drawPitchPoints(in: inside, visible: visible, colors: colors) }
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
            return frame.intersects(visible) ? (note: note, frame: frame, fill: colors.fill(isSelected: isSelected, isProblem: isProblem),
                                                border: isSelected ? Color.accentColor : isProblem ? colors.problemBorder : colors.noteBorder,
                                                isSelected: isSelected, isProblem: isProblem) : nil
        }
        for note in notes {
            let shape = Path(note.frame.insetBy(dx: 0.5, dy: 0.5))
            context.fill(shape, with: .color(note.fill))
            context.stroke(shape, with: .color(note.border),
                           style: StrokeStyle(lineWidth: note.isSelected ? 2 : 1, dash: note.isProblem ? [4, 3] : []))
        }
        drawPitch(in: context, visible: visible, colors: colors)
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

    private func drawRuler(_ lines: [PianoRollLayout.Line], in context: GraphicsContext, area: CGRect, colors: PianoRollColors) {
        context.fill(Path(CGRect(x: 0, y: 0, width: area.maxX, height: area.minY)), with: .color(colors.ruler))
        context.fill(Path(CGRect(x: 0, y: area.minY - 1, width: area.maxX, height: 1)), with: .color(colors.barLine))
        var ruler = context
        ruler.clip(to: Path(CGRect(x: area.minX, y: 0, width: area.width, height: area.minY)))
        ruler.translateBy(x: area.minX - offset.x, y: 0)
        for line in lines {
            guard let number = line.barNumber else { continue }
            let x = layout.x(ofTick: Double(line.tick))
            ruler.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1, height: area.minY)), with: .color(colors.barLine))
            ruler.draw(Text("\(number)").font(.system(size: 12).monospacedDigit()).foregroundColor(.primary),
                       at: CGPoint(x: x + 6, y: area.minY * 0.28), anchor: .leading)
        }
        var end = -CGFloat.infinity
        for tempo in model.document.score.tempos {
            let x = layout.x(ofTick: Double(tempo.position)) + 6
            // Not where it would cover the one before.
            guard x >= end, x <= offset.x + area.width else { continue }
            let text = ruler.resolve(Text("♩=\(tempo.bpm, specifier: "%.2f")").font(.system(size: 11).monospacedDigit()).foregroundColor(.secondary))
            ruler.draw(text, at: CGPoint(x: x, y: area.minY * 0.72), anchor: .leading)
            end = x + text.measure(in: CGSize(width: 1000, height: area.minY)).width + 6
        }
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

    /// Moves the playhead, where it is not the host's.
    @ViewBuilder
    private var ruler: some View {
        if model.player != nil {
            Color.clear
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onEnded { value in
                    let tick = layout.tick(atX: value.location.x - Self.keyboardWidth + offset.x)
                    model.moveCursor(to: model.timeAxis.milliseconds(atTick: max(0, tick)) / 1000)
                })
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
    var lyric: Color { color(0x1C1E24, 0xFFFFFF) }
    var pitch: Color { color(0xD0303F, 0xFF8F96) }

    var selected: Color { color(0x9CC8FF, 0x2C5C99) }

    func fill(isSelected: Bool, isProblem: Bool) -> Color { isSelected ? selected : isProblem ? problem : note }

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
