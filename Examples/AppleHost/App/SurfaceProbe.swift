#if DEBUG && targetEnvironment(simulator)
import SwiftGodot
import SwiftGodotKit
import SwiftUI

/// XCTest reads values returned by the running engine. It computes the expected
/// pixels independently from the simulator's screenshot and the view's frame.
struct SurfaceProbe: View {
    @State private var monitor = SurfaceMonitor()
    @State private var compact = false
    @State private var reading = 0

    var body: some View {
        VStack {
            Text(monitor.dimensions).accessibilityIdentifier("pixels")
            Text(monitor.contact).accessibilityIdentifier("contact")
            Text(String(reading)).accessibilityIdentifier("frames")
            GodotAppView(onReady: monitor.attach)
                .environment(\.godotApp, monitor.engine)
                .frame(width: compact ? 180 : 240, height: compact ? 200 : 280)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Surface")
                .accessibilityIdentifier("surface")
            Button("Resize") { compact.toggle() }
            HStack {
                Button("Pause") {
                    monitor.engine.pause()
                    reading = monitor.frames
                }
                Button("Read") { reading = monitor.frames }
                Button("Resume") { monitor.engine.resume() }
            }
            .buttonStyle(.bordered)
        }
    }
}

@MainActor @Observable
private final class SurfaceMonitor {
    let engine = GodotApp(packFile: "Signal.pck", extraArgs: ["--audio-driver", "Dummy"])
    var dimensions = "Waiting"
    var contact = "None"
    @ObservationIgnored var frames = 0
    @ObservationIgnored private var origin = Vector2.zero
    @ObservationIgnored private var drag = Vector2.zero

    init() {
        if ProcessInfo.processInfo.arguments.contains("--half") { engine.simulatorRenderScale = 0.5 }
        engine.onFrameTiming = { [weak self] sample in
            if sample.timestamp > 0, sample.targetTimestamp > sample.timestamp {
                self?.frames += 1
            }
        }
    }

    func attach(_ handle: GodotAppViewHandle) {
        guard let window = handle.getRoot() as? SwiftGodot.Window else { return }
        // Disable the sample's own canvas stretch to observe raw pixel coordinates.
        window.contentScaleMode = .disabled
        window.sizeChanged.connect { [weak self, weak window] in
            if let window { self?.report(window.size) }
        }
        report(window.size)
        window.windowInput.connect { [weak self] event in
            guard let self else { return }
            if let motion = event as? InputEventScreenDrag {
                self.drag = motion.position
            } else if let touch = event as? InputEventScreenTouch {
                if touch.pressed {
                    self.origin = touch.position
                    self.drag = .zero
                } else {
                    self.contact = [self.origin, self.drag, touch.position].map {
                        "\(Int($0.x)),\(Int($0.y))"
                    }.joined(separator: " ")
                }
            }
        }
    }

    private func report(_ size: Vector2i) {
        // Initial attachment and resize can be synchronous during SwiftUI layout.
        Task { @MainActor in dimensions = "\(size.x)x\(size.y)" }
    }
}
#endif
