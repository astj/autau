import SwiftUI

/// The least of a DAW: a transport, a place for the plugin, and a project to save.
@main
struct HostApp: App {
    @StateObject private var host = Host()
    /// As DAWs may show plugins: over the whole window, or in a low or narrow part of it.
    private static let sizes: [(name: String, size: CGSize?)] = [
        ("全体", nil), ("1024×300", CGSize(width: 1024, height: 300)), ("1024×220", CGSize(width: 1024, height: 220)),
        ("375×500", CGSize(width: 375, height: 500)), ("375×300", CGSize(width: 375, height: 300)),
    ]
    @State private var size = 0
    @State private var avoidsKeyboard = true

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Button(host.isPlaying ? "停止" : "再生") { host.isPlaying.toggle() }
                    Button("先頭へ") { host.rewind() }
                    TimelineView(.animation(minimumInterval: 0.1)) { _ in Text(String(format: "%.1f 拍", host.beat)).monospacedDigit() }
                    Stepper("♩=\(Int(host.tempo))", value: $host.tempo, in: 40...240).fixedSize()
                    Divider().frame(height: 20)
                    Button("保存") { host.save() }
                    Button("開き直す") { Task { await host.reopen() } }
                    Button("バウンス") { Task { await host.bounce() } }
                    Menu("試す") {
                        Picker("枠", selection: $size) { ForEach(Self.sizes.indices, id: \.self) { Text(Self.sizes[$0].name) } }
                        Picker("伝える情報", selection: $host.told) { ForEach(Host.Told.allCases, id: \.self) { Text($0.rawValue) } }
                        Toggle("キーボードを避ける", isOn: $avoidsKeyboard)
                        Button("新しい版の状態にする") { Task { await host.spoil(tooNew: true) } }
                        Button("状態を壊す") { Task { await host.spoil(tooNew: false) } }
                    }
                    Spacer()
                    Text(host.message).font(.caption).lineLimit(2)
                }
                .buttonStyle(.bordered)
                .padding(8)
                .background(Color.yellow.opacity(0.2))
                if let view = host.view {
                    if Self.sizes[size].size != nil { Spacer(minLength: 0) }
                    PluginView(controller: view).id(ObjectIdentifier(view))
                        .frame(width: Self.sizes[size].size?.width, height: Self.sizes[size].size?.height)
                } else {
                    Spacer()
                }
            }
            .ignoresSafeArea(avoidsKeyboard ? [] : .keyboard)
            .task { await host.reopen() }
        }
    }
}

private struct PluginView: UIViewControllerRepresentable {
    var controller: UIViewController

    func makeUIViewController(context: Context) -> UIViewController { controller }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}
