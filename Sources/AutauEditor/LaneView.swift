#if canImport(SwiftUI)
import AutauCore
import SwiftUI

/// The phonemes of the notes above it, or a curve that is drawn. Scrolls and zooms with the piano roll.
struct LaneView: View {
    @ObservedObject var model: EditorModel
    var roll: PianoRollLayout
    /// How far the piano roll is scrolled.
    var left: CGFloat
    /// Scrolls the piano roll.
    var scroll: (CGFloat) -> Void

    static let height = headerHeight + laneHeight
    private static let headerHeight: CGFloat = 32
    private static let laneHeight: CGFloat = 100
    /// Between the taps of a double tap, in seconds.
    private static let doubleTapTime = 0.35

    @Environment(\.colorScheme) private var colorScheme
    /// The drag that goes on, and where it is.
    @State private var drag: (any EditorDrag)?
    @State private var touch: CGPoint?
    /// Where the piano roll was when a drag began to scroll it.
    @State private var scrollStart: CGFloat?
    /// A phoneme as a drag leaves it, until the song has been looked at again.
    @State private var moved: PhonemePlace?
    @State private var lastTap: (time: Date, place: CGPoint)?
    /// Goes back by itself, also when the system takes the touch away and the drag never ends.
    @GestureState private var isTouching = false

    private var layout: LaneLayout { LaneLayout(roll: roll, height: Self.laneHeight, timeAxis: model.timeAxis) }

    var body: some View {
        VStack(spacing: 0) {
            header.frame(height: Self.headerHeight)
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
                }
            }
            .frame(height: Self.laneHeight)
            .clipped()
        }
        .onChange(of: isTouching) { isTouching in
            guard !isTouching else { return }
            scrollStart = nil
            touch = nil
            guard drag != nil else { return }
            drag = nil
            moved = nil
            model.show(nil)
        }
        .onChange(of: model.status.phonemes) { _ in
            if drag == nil { moved = nil }
        }
    }

    // MARK: Header

    private var header: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Menu {
                    Picker("表示", selection: Binding(get: { model.lane }, set: { model.settings.lane = $0 })) {
                        ForEach(model.lanes, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Text(model.lane.title)
                }
                .fixedSize()
                .accessibilityLabel("表示: \(model.lane.title)")
                switch model.lane {
                case .phonemes: phonemeSettings
                case .curve(let expression): curveSettings(expression)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .padding(.horizontal, 12)
            .frame(height: Self.headerHeight)
        }
    }

    @ViewBuilder
    private var phonemeSettings: some View {
        ToolHelp(title: LaneKind.phonemes.title, text: """
            音符の歌詞から作られた音素です。
            縦の線をドラッグすると、音素の位置が動きます。
            左下の丸をドラッグすると、先行発声（preutter）が変わります。左へ動かすほど長くなります。
            上の丸をドラッグすると、前の音素とのオーバーラップ（overlap）が変わります。
            ダブルタップすると、その音素の変更をすべて元に戻します。
            """)
        Button("音素タイミングとエンベロープをリセット") { model.change { $0.resetPhonemes() } }
            .help("選んだ音符の音素を元に戻します。選んでいないときは、すべての音符が対象です。")
            .disabled(!model.content.canResetPhonemes)
    }

    @ViewBuilder
    private func curveSettings(_ expression: CurveExpression) -> some View {
        ToolHelp(title: LaneKind.curve(expression).title, text: """
            なぞったとおりにカーブを描きます。横の線が標準の値（\(expression.text(for: expression.usual))）です。
            「リセット」に切り替えてなぞると、そこが標準の値に戻ります。
            音符を動かしても、描いたカーブは元の場所に残ります。
            """)
        Picker("カーブの描き方", selection: $model.settings.lanePen) {
            Text("描画").tag(PitchPen.draw)
            Text("リセット").tag(PitchPen.reset)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    // MARK: Touches

    private var gesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isTouching) { _, isTouching, _ in isTouching = true }
            .onChanged { value in
                if let scrollStart { return scroll(scrollStart - value.translation.width) }
                guard drag != nil || hypot(value.translation.width, value.translation.height) >= NoteDrag.minimumDistance else { return }
                guard var drag = drag ?? model.beginLaneDrag(at: position(value.startLocation), layout: layout) else {
                    scrollStart = left
                    return
                }
                let point = position(value.location)
                model.show(drag.content(at: point))
                moved = (drag as? PhonemeDrag)?.place(at: point)
                touch = point
                self.drag = drag
            }
            .onEnded { value in
                let point = position(value.location)
                if var drag {
                    model.endDrag(drag.content(at: point))
                    moved = (drag as? PhonemeDrag)?.place(at: point)
                    // When nothing comes of it, no other phonemes come either.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        if self.drag == nil { moved = nil }
                    }
                } else if scrollStart == nil {
                    tap(at: position(value.startLocation))
                }
                drag = nil
                scrollStart = nil
                touch = nil
            }
    }

    private func tap(at point: CGPoint) {
        if let last = lastTap, -last.time.timeIntervalSinceNow < Self.doubleTapTime, hypot(last.place.x - point.x, last.place.y - point.y) < LaneLayout.reach {
            lastTap = nil
            model.doubleTapLane(at: point, layout: layout)
        } else {
            lastTap = (Date(), point)
            model.tapLane(at: point, layout: layout)
        }
    }

    /// From the corner of the view to that of the song.
    private func position(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x - PianoRollView.keyboardWidth + left, y: point.y) }

    // MARK: Drawing

    private func draw(in context: GraphicsContext, width: CGFloat) {
        let colors = PianoRollColors(isDark: colorScheme == .dark)
        let visible = CGRect(x: left, y: 0, width: width, height: Self.laneHeight)
        let column = PianoRollView.keyboardWidth
        var inside = context
        inside.clip(to: Path(CGRect(x: column, y: 0, width: width, height: Self.laneHeight)))
        inside.translateBy(x: column - left, y: 0)
        inside.fill(Path(visible), with: .color(colors.whiteRow))
        colors.draw(roll.lines(from: visible.minX, to: visible.maxX), in: inside, visible: visible, layout: roll)
        context.fill(Path(CGRect(x: 0, y: 0, width: column, height: Self.laneHeight)), with: .color(colors.ruler))
        switch model.lane {
        case .phonemes: drawPhonemes(in: inside, visible: visible, colors: colors)
        case .curve(let expression):
            drawCurve(expression, in: inside, visible: visible, colors: colors)
            for value in Set([expression.range.lowerBound, expression.usual, expression.range.upperBound]) {
                let y = min(max(layout.y(ofValue: value, of: expression), 8), Self.laneHeight - 8)
                // In dB, without the unit there is no room for.
                let text = expression == .dynamics ? "\(value / 10)" : "\(value)"
                context.draw(Text(text).font(.system(size: 11).monospacedDigit()).foregroundColor(.secondary), at: CGPoint(x: column - 5, y: y), anchor: .trailing)
            }
        }
        context.fill(Path(CGRect(x: column - 1, y: 0, width: 1, height: Self.laneHeight)), with: .color(colors.barLine))
    }

    private func drawPhonemes(in context: GraphicsContext, visible: CGRect, colors: PianoRollColors) {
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

    private func drawCurve(_ expression: CurveExpression, in context: GraphicsContext, visible: CGRect, colors: PianoRollColors) {
        let layout = layout
        context.fill(Path(CGRect(x: visible.minX, y: layout.y(ofValue: expression.usual, of: expression) - 0.5, width: visible.width, height: 1)),
                     with: .color(colors.barLine))
        var path = Path()
        path.addLines(layout.line(of: model.content.score[expression], expression, from: visible.minX, to: visible.maxX))
        context.stroke(path, with: .color(colors.pitch), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        guard let touch else { return }
        let value = model.settings.lanePen == .reset ? expression.usual : layout.value(atY: layout.snapped(touch.y, of: expression), of: expression)
        let text = context.resolve(Text(expression.text(for: value)).font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundColor(.primary))
        let size = text.measure(in: CGSize(width: 1000, height: Self.laneHeight))
        // Beside the finger, on the side with room for it.
        let isLeft = touch.x + 28 + size.width > visible.maxX
        let frame = CGRect(x: isLeft ? touch.x - 28 - size.width : touch.x + 28, y: min(max(touch.y - 24, 2), Self.laneHeight - size.height - 2),
                           width: size.width, height: size.height)
        context.fill(Path(roundedRect: frame.insetBy(dx: -4, dy: -1), cornerRadius: 4), with: .color(colors.ruler))
        context.draw(text, in: frame)
    }

    private func playhead(width: CGFloat) -> some View {
        let x = roll.x(ofTick: Double(model.timeAxis.tick(atMilliseconds: model.playhead * 1000))) - left
        return Rectangle()
            .fill(Color.blue)
            .frame(width: 1.5, height: Self.laneHeight)
            .offset(x: PianoRollView.keyboardWidth + x - 0.75)
            .opacity(x >= 0 && x <= width ? 1 : 0)
    }
}
#endif
