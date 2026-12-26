#if canImport(SwiftUI)
import AutauCore
import SwiftUI

/// The phonemes of the notes above it. Scrolls and zooms with the piano roll.
struct PhonemeStrip: View {
    @ObservedObject var model: EditorModel
    var roll: PianoRollLayout
    /// How far the piano roll is scrolled.
    var left: CGFloat
    /// Scrolls the piano roll.
    var scroll: (CGFloat) -> Void

    /// A phoneme as a drag leaves it, until the song has been looked at again.
    @State private var moved: PhonemePlace?
    @State private var isDragging = false
    @State private var lastTap: (time: Date, place: CGPoint)?
    /// The one whose menu is open.
    @State private var held: PhonemePlace?
    @State private var isExplained = false

    /// Between the taps of a double tap, in seconds.
    private static let doubleTapTime = 0.35

    private var layout: LaneLayout { LaneLayout(roll: roll, height: RollPanels.phonemeHeight, timeAxis: model.timeAxis) }

    var body: some View {
        Lane(model: model, layout: layout, left: left, scroll: scroll, draw: draw) { point in
            model.beginPhonemeDrag(at: point, layout: layout)
        } moved: { drag, point in
            isDragging = true
            moved = (drag as? PhonemeDrag)?.place(at: point)
        } ended: { isCancelled in
            isDragging = false
            if isCancelled { moved = nil }
            // When nothing comes of it, no other phonemes come either.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                if !isDragging { moved = nil }
            }
        } tap: { point in
            if let last = lastTap, -last.time.timeIntervalSinceNow < Self.doubleTapTime, hypot(last.place.x - point.x, last.place.y - point.y) < LaneLayout.reach {
                lastTap = nil
                if let place = model.phoneme(at: point, layout: layout) { model.beginAlias(of: place) }
            } else {
                lastTap = (Date(), point)
                model.tapPhoneme(at: point, layout: layout)
            }
        } hold: { point in
            held = model.phoneme(at: point, layout: layout)
        } pointer: { point, _ in
            layout.hitHandle(at: point, in: model.status.phonemes) == nil ? .arrow : .sideways
        }
        .overlay(alignment: .topLeading) { menuOfHeld }
        .overlay(alignment: .topLeading) { header }
        .onChange(of: model.status.phonemes) { _ in
            if !isDragging { moved = nil }
        }
    }

    private var header: some View {
        Menu {
            Button("音素タイミングとエンベロープをリセット") { model.change { $0.resetPhonemes() } }
                .disabled(!model.content.canResetPhonemes)
            Button("操作の説明") { isExplained = true }
        } label: {
            VStack(spacing: 2) {
                Text("音素").font(.system(size: 13))
                Image(systemName: "chevron.down").font(.system(size: 9))
            }
            .foregroundColor(.primary)
            .frame(width: PianoRollView.keyboardWidth, height: RollPanels.phonemeHeight)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        // macOS keeps only the text of the label.
        .frame(width: PianoRollView.keyboardWidth, height: RollPanels.phonemeHeight)
        .popover(isPresented: $isExplained) {
            Explanation(title: "音素", text: """
                音符の歌詞から作られた音素です。
                縦の線をドラッグすると、音素の位置が動きます。
                左下の丸をドラッグすると、先行発声（preutter）が変わります。左へ動かすほど長くなります。
                上の丸をドラッグすると、前の音素とのオーバーラップ（overlap）が変わります。
                ダブルタップすると、エイリアスを手動で指定できます。
                長押しすると、その音素の変更を元に戻せます。
                「リセット」は選んだ音符が対象です。選んでいないときは、すべての音符が対象です。
                """)
        }
    }

    @ViewBuilder
    private var menuOfHeld: some View {
        if let place = held {
            Color.clear.frame(width: 1, height: RollPanels.phonemeHeight)
                .popover(isPresented: Binding(get: { held != nil }, set: { if !$0 { held = nil } })) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(place.alias).font(.headline)
                        Button("エイリアスの手動指定") {
                            held = nil
                            // Once the popover has gone.
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { model.beginAlias(of: place) }
                        }
                        Button("この音素の変更をリセット") {
                            held = nil
                            model.change { $0.resetPhoneme(place) }
                        }
                        .disabled(model.content.change(of: place) == nil)
                    }
                    .padding()
                }
                .padding(.leading, max(0, PianoRollView.keyboardWidth + roll.x(ofTick: Double(place.position)) - left))
        }
    }

    private func draw(in context: GraphicsContext, visible: CGRect, column: GraphicsContext, colors: PianoRollColors) {
        let content = model.content, places = model.status.phonemes, layout = layout
        for index in places.indices {
            let place = moved.flatMap { $0.isSame(as: places[index]) ? $0 : nil } ?? places[index]
            let x = roll.x(ofTick: Double(place.position)), corners = layout.envelope(of: place)
            guard min(x, corners.first?.x ?? x) - LaneLayout.reach <= visible.maxX, max(x, corners.last?.x ?? x) + LaneLayout.reach >= visible.minX else { continue }
            let isSelected = content.selection.contains(place.noteIndex), isChanged = content.change(of: place) != nil
            let border = isSelected ? Color.accentColor : colors.noteBorder
            var shape = Path()
            shape.addLines(corners)
            shape.closeSubpath()
            context.fill(shape, with: .color(colors.fill(isSelected: isSelected, isProblem: false).opacity(0.5)))
            context.stroke(shape, with: .color(border), lineWidth: 1)

            let color = isChanged ? colors.problemBorder : border
            context.fill(Path(CGRect(x: x - 0.75, y: 0, width: 1.5, height: layout.base)), with: .color(color))
            // Not over the next one.
            let next = index + 1 < places.count ? roll.x(ofTick: Double(places[index + 1].position)) : .infinity
            if next - x >= 10 {
                var label = context
                label.clip(to: Path(CGRect(x: x, y: 0, width: min(next - x - 2, 1000), height: LaneLayout.aliasHeight)))
                label.draw(Text(isChanged ? "\(place.alias)*" : place.alias).font(.system(size: 12, weight: isChanged ? .semibold : .regular))
                    .foregroundColor(isChanged ? colors.problemBorder : colors.lyric), at: CGPoint(x: x + 4, y: LaneLayout.aliasHeight / 2), anchor: .leading)
            }
            // Only where they are apart from each other.
            guard next - x >= 24 else { continue }
            for part in LaneLayout.parts(ofPlaceAt: index, in: places) where part != .position {
                let position = layout.position(of: part, of: place)
                let circle = Path(ellipseIn: CGRect(x: position.x - 3.5, y: position.y - 3.5, width: 7, height: 7))
                context.fill(circle, with: .color(colors.whiteRow))
                context.stroke(circle, with: .color(color), lineWidth: 1.5)
            }
        }
    }
}

/// A curve that is drawn. Scrolls and zooms with the piano roll.
struct ExpressionPanel: View {
    @ObservedObject var model: EditorModel
    var roll: PianoRollLayout
    var left: CGFloat
    /// With the header.
    var height: CGFloat
    var scroll: (CGFloat) -> Void

    static let headerHeight: CGFloat = 36
    /// Where a drag is, and whether it resets.
    @State private var touch: (place: CGPoint, resets: Bool)?
    /// The height when a drag of the edge began.
    @State private var heightStart: CGFloat?

    private var layout: LaneLayout { LaneLayout(roll: roll, height: height - Self.headerHeight, timeAxis: model.timeAxis) }

    var body: some View {
        VStack(spacing: 0) {
            header.frame(height: Self.headerHeight)
            Lane(model: model, layout: layout, left: left, scroll: scroll, draw: draw) { point in
                model.beginStroke(at: point, layout: layout, change: .byKeys)
            } moved: { drag, point in
                touch = (point, (drag as? LaneStroke)?.resets == true)
            } ended: { _ in
                touch = nil
            } tap: { _ in
            } pointer: { _, change in
                model.settings.curvePen.switched(by: change).pointer
            }
        }
        .frame(height: height)
    }

    private var header: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(model.expressions, id: \.self) { expression in
                        let isSelected = model.expression == expression
                        Button { model.settings.show(expression) } label: {
                            Text(expression.abbreviation)
                                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                                .foregroundColor(isSelected ? .white : .primary)
                                .padding(.horizontal, 10)
                                .frame(height: 28)
                                .background(RoundedRectangle(cornerRadius: 6).fill(isSelected ? Color.accentColor : .clear))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(expression.title)
                        .accessibilityLabel("\(expression.abbreviation) \(expression.title)")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                    Text(model.expression.title).font(.caption).foregroundColor(.secondary).padding(.leading, 8)
                }
                .padding(.leading, 8)
            }
            Picker("カーブの描き方", selection: $model.settings.curvePen) {
                Text("描画").tag(PitchPen.draw)
                Text("リセット").tag(PitchPen.reset)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            ToolHelp(title: "\(model.expression.abbreviation) \(model.expression.title)", text: """
                なぞったとおりにカーブを描きます。横の線が標準の値（\(model.expression.text(for: model.expression.usual))）です。
                「リセット」に切り替えてなぞると、そこが標準の値に戻ります。\(PitchPen.keyHelp)
                音符を動かしても、描いたカーブは元の場所に残ります。
                薄い線は直前に見ていたカーブで、音符ごとの薄い横線は「プロパティ」で決めた値です。音符の値とカーブの値は足し合わされます。
                """)
                .padding(.trailing, 12)
        }
        .overlay(alignment: .top) { edge }
        .overlay(alignment: .top) { Divider() }
    }

    /// Changes the height of the panel. Reaches above it, as the header has buttons.
    private var edge: some View {
        Capsule().fill(Color.gray.opacity(0.6)).frame(width: 44, height: 4)
            .padding(.vertical, 6)
            .padding(.horizontal, 40)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let start = heightStart ?? height
                    heightStart = start
                    let range = RollPanels.expressionHeights
                    model.settings.expressionHeight = min(max(start - value.translation.height, range.lowerBound), range.upperBound)
                }
                .onEnded { _ in heightStart = nil })
            #if os(macOS)
            .overlay { MouseArea { _, _ in .upright } }
            #endif
            .offset(y: -6)
            .accessibilityLabel("表情の高さ")
    }

    private func draw(in context: GraphicsContext, visible: CGRect, column: GraphicsContext, colors: PianoRollColors) {
        let layout = layout, expression = model.expression, score = model.content.score
        if let last = model.settings.lastExpression, last != expression, model.expressions.contains(last) {
            var path = Path()
            path.addLines(layout.line(of: score[last], last, from: visible.minX, to: visible.maxX))
            context.stroke(path, with: .color(.secondary.opacity(0.4)), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
        }
        if let ofNotes = expression.ofNotes, model.status.renderer.expressions.contains(ofNotes) {
            for (corner, right) in layout.values(of: ofNotes, in: score, as: expression) where right >= visible.minX && corner.x <= visible.maxX {
                context.fill(Path(CGRect(x: corner.x, y: corner.y - 1, width: max(0, right - corner.x - 1), height: 2)), with: .color(colors.noteBorder.opacity(0.6)))
            }
        }
        context.fill(Path(CGRect(x: visible.minX, y: layout.y(ofValue: expression.usual, of: expression) - 0.5, width: visible.width, height: 1)),
                     with: .color(colors.barLine))
        var path = Path()
        path.addLines(layout.line(of: score[expression], expression, from: visible.minX, to: visible.maxX))
        context.stroke(path, with: .color(colors.pitch), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        for value in Set([expression.range.lowerBound, expression.usual, expression.range.upperBound]) {
            let y = min(max(layout.y(ofValue: value, of: expression), 8), visible.height - 8)
            // In dB, without the unit there is no room for.
            let text = expression == .dynamics ? "\(value / 10)" : "\(value)"
            column.draw(Text(text).font(.system(size: 11).monospacedDigit()).foregroundColor(.secondary),
                        at: CGPoint(x: PianoRollView.keyboardWidth - 5, y: y), anchor: .trailing)
        }
        guard let (touch, resets) = touch else { return }
        let value = resets ? expression.usual : layout.value(atY: layout.snapped(touch.y, of: expression), of: expression)
        let text = context.resolve(Text(expression.text(for: value)).font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundColor(.primary))
        let size = text.measure(in: CGSize(width: 1000, height: visible.height))
        // Beside the finger, on the side with room for it.
        let isLeft = touch.x + 28 + size.width > visible.maxX
        let frame = CGRect(x: isLeft ? touch.x - 28 - size.width : touch.x + 28, y: min(max(touch.y - 24, 2), visible.height - size.height - 2),
                           width: size.width, height: size.height)
        context.fill(Path(roundedRect: frame.insetBy(dx: -4, dy: -1), cornerRadius: 4), with: .color(colors.ruler))
        context.draw(text, in: frame)
    }
}

/// What both have: the grid, the playhead, and a touch that edits or scrolls. Points are from the corner of the song.
private struct Lane: View {
    @ObservedObject var model: EditorModel
    var layout: LaneLayout
    var left: CGFloat
    var scroll: (CGFloat) -> Void
    /// What scrolls, what of it is in sight, and what is beside it.
    var draw: (GraphicsContext, CGRect, GraphicsContext, PianoRollColors) -> Void
    /// nil where a drag scrolls.
    var begin: (CGPoint) -> (any EditorDrag)?
    var moved: (any EditorDrag, CGPoint) -> Void
    /// With whether it was cancelled.
    var ended: (Bool) -> Void
    var tap: (CGPoint) -> Void
    var hold: ((CGPoint) -> Void)?
    /// For a mouse, with what the keys that are held do.
    var pointer: (CGPoint, SelectionChange) -> PointerShape

    @Environment(\.colorScheme) private var colorScheme
    @State private var drag: (any EditorDrag)?
    /// Where the piano roll was when a drag began to scroll it.
    @State private var scrollStart: CGFloat?
    @State private var holding: Task<Void, Never>?
    @State private var isHeld = false
    /// Goes back by itself, also when the system takes the touch away and the drag never ends.
    @GestureState private var isTouching = false

    var body: some View {
        GeometryReader { geometry in
            let width = max(0, geometry.size.width - PianoRollView.keyboardWidth)
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in draw(in: context, width: width) }
                TimelineView(.animation(minimumInterval: model.status.isPlaying ? nil : 0.1, paused: !model.status.isPlaying && model.player != nil)) { _ in
                    playhead(width: width)
                }
                Color.clear.contentShape(Rectangle())
                    .padding(.leading, PianoRollView.keyboardWidth)
                    .gesture(gesture)
                #if os(macOS)
                MouseArea { place, change in place.x < PianoRollView.keyboardWidth ? .arrow : pointer(position(place), change) }
                #endif
            }
        }
        .frame(height: layout.height)
        .clipped()
        .onChange(of: isTouching) { isTouching in
            guard !isTouching else { return }
            scrollStart = nil
            holding?.cancel()
            holding = nil
            isHeld = false
            guard drag != nil else { return }
            drag = nil
            ended(true)
            model.show(nil)
        }
    }

    private var gesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isTouching) { _, isTouching, _ in isTouching = true }
            .onChanged { value in
                guard !isHeld else { return }
                if let scrollStart { return scroll(scrollStart - value.translation.width) }
                let start = position(value.startLocation)
                guard drag != nil || hypot(value.translation.width, value.translation.height) >= NoteDrag.minimumDistance else {
                    if let hold, holding == nil {
                        holding = Task {
                            try? await Task.sleep(for: .milliseconds(450))
                            guard !Task.isCancelled else { return }
                            isHeld = true
                            hold(start)
                        }
                    }
                    return
                }
                holding?.cancel()
                guard var drag = drag ?? begin(start) else {
                    scrollStart = left
                    return
                }
                let point = position(value.location)
                model.show(drag.content(at: point))
                moved(drag, point)
                self.drag = drag
            }
            .onEnded { value in
                guard !isHeld else { return }
                let point = position(value.location)
                if var drag {
                    model.endDrag(drag.content(at: point))
                    moved(drag, point)
                    ended(false)
                } else if scrollStart == nil {
                    tap(position(value.startLocation))
                }
                drag = nil
                scrollStart = nil
            }
    }

    private func position(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x - PianoRollView.keyboardWidth + left, y: point.y) }

    private func draw(in context: GraphicsContext, width: CGFloat) {
        let colors = PianoRollColors(isDark: colorScheme == .dark), height = layout.height
        let visible = CGRect(x: left, y: 0, width: width, height: height), column = PianoRollView.keyboardWidth
        var inside = context
        inside.clip(to: Path(CGRect(x: column, y: 0, width: width, height: height)))
        inside.translateBy(x: column - left, y: 0)
        inside.fill(Path(visible), with: .color(colors.whiteRow))
        colors.draw(layout.roll.lines(from: visible.minX, to: visible.maxX, grid: model.settings.gridStep), in: inside, visible: visible, layout: layout.roll)
        context.fill(Path(CGRect(x: 0, y: 0, width: column, height: height)), with: .color(colors.ruler))
        draw(inside, visible, context, colors)
        context.fill(Path(CGRect(x: column - 1, y: 0, width: 1, height: height)), with: .color(colors.barLine))
        context.fill(Path(CGRect(x: 0, y: 0, width: column + width, height: 1)), with: .color(colors.barLine))
    }

    private func playhead(width: CGFloat) -> some View {
        let x = layout.roll.x(ofTick: Double(model.timeAxis.tick(atMilliseconds: model.playhead * 1000))) - left
        return Rectangle()
            .fill(Color.blue)
            .frame(width: 1.5, height: layout.height)
            .offset(x: PianoRollView.keyboardWidth + x - 0.75)
            .opacity(x >= 0 && x <= width ? 1 : 0)
    }
}
#endif
