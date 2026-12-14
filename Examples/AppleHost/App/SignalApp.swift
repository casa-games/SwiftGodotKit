import SwiftGodot
import SwiftGodotKit
import SwiftUI

@main
struct SignalApp: App {
    @State private var link = SignalLink()

    var body: some Scene {
        WindowGroup {
            ZStack {
                GodotAppView(onReady: link.connect)
                    .environment(\.godotApp, link.engine)
                    .ignoresSafeArea()
                VStack(spacing: 12) {
                    Text("ORBITAL STATION")
                        .font(.caption.weight(.bold)).tracking(3)
                        .foregroundStyle(.mint)
                    Text(link.status)
                        .font(.system(.largeTitle, design: .rounded).bold().monospacedDigit())
                        .accessibilityIdentifier("status")
                    Spacer()
                    Text("Tap the planet to send a signal")
                        .font(.callout)
                    Button("Reset", systemImage: "arrow.counterclockwise", action: link.reset)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .tint(.mint).foregroundStyle(.black)
                        .disabled(!link.connected)
                }
                .padding(.vertical, 28)
                .foregroundStyle(.white)
            }
            .preferredColorScheme(.dark)
        }
    }
}

// The Godot scene owns the count. Every value displayed by SwiftUI, including
// zero after a reset, must travel back over the scene's received signal.
@MainActor @Observable
private final class SignalLink {
    let engine: GodotApp
    private(set) var status = "Connecting…"
    var connected: Bool { scene != nil }

    private var scene: Node?
    private var receiver: Callable?

    init() {
        let missing = ProcessInfo.processInfo.arguments.contains("--missing-pack")
        engine = GodotApp(packFile: missing ? "Missing.pck" : "Signal.pck",
                          extraArgs: ["--audio-driver", "Dummy"])
        _ = engine.registerEventHandler { [weak self] event in
            if case .startupFailure = event {
                self?.status = "Startup failed"
            }
        }
    }

    func connect(_ handle: GodotAppViewHandle) {
        guard scene == nil else { return }
        guard let node = handle.getRoot()?.findChild(pattern: "Signal", recursive: true, owned: false),
              node.hasMethod("reset_signal") else {
            status = "Missing scene"
            return
        }
        let signal = Callable { [weak self] (value: String) in
            Task { @MainActor [weak self] in self?.status = "Signal " + value }
        }
        guard node.connect(signal: "received", callable: signal) == .ok else {
            status = "Missing signal"
            return
        }
        receiver = signal
        scene = node
        reset()
    }

    func reset() {
        _ = scene?.call(method: "reset_signal")
    }
}
