import SwiftUI

/// The least of a DAW: a transport, a place for the plugin, and a project to save.
@main
struct HostApp: App {
    @StateObject private var host = Host()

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
                    Spacer()
                    Text(host.message).font(.caption).lineLimit(2)
                }
                .buttonStyle(.bordered)
                .padding(8)
                .background(Color.yellow.opacity(0.2))
                if let view = host.view {
                    PluginView(controller: view).id(ObjectIdentifier(view))
                } else {
                    Spacer()
                }
            }
            .task { await host.reopen() }
        }
    }
}

private struct PluginView: UIViewControllerRepresentable {
    var controller: UIViewController

    func makeUIViewController(context: Context) -> UIViewController { controller }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}
