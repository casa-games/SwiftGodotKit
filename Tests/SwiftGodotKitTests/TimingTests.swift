import QuartzCore
import Testing
@testable import SwiftGodotKit

@MainActor
struct TimingTests {
    @Test func startupReportsAttemptedPhasesAndClearsObserversOnStop() {
        let app = GodotApp(packFile: "absent.pck")
        let view = UIGodotAppView(frame: .zero)
        var samples: [GodotStartupTiming] = []
        app.onStartupTiming = { samples.append($0) }
        #expect(!app.start())
        #expect(samples.map(\.phase) == [.prepare])
        for _ in 0..<2 {
            let ready = app.prepareSurface(for: view, bind: { true }, start: { true })
            #expect(ready)
        }
        #expect(samples.map(\.phase) == [.prepare, .bindSurface, .startInstance])
        #expect(samples.allSatisfy { $0.startTime > 0 && $0.durationMS >= 0 && $0.cpuMS >= 0 })
        app.onFrameTiming = { _ in Issue.record("Unexpected frame") }
        app.stop()
        #expect(app.onStartupTiming == nil)
        #expect(app.onFrameTiming == nil)
    }

    @Test func framePreservesCallOrderAndReportsMainThreadWork() throws {
        let app = GodotApp(packFile: "unused.pck")
        let view = UIGodotAppView(frame: .zero)
        let link = CADisplayLink(target: view, selector: #selector(UIGodotAppView.iterate(_:)))
        defer { link.invalidate() }
        var calls: [String] = []
        func tick() {
            app.runFrame(link, beginRendering: { calls.append("begin") }, iteration: {
                calls.append("iteration")
                for _ in 0..<10_000 { _ = CACurrentMediaTime() }
            }, endRendering: { calls.append("end") }, bridge: { calls.append("bridge") })
        }
        tick()
        #expect(calls == ["begin", "iteration", "end", "bridge"])
        calls.removeAll()
        var sample: GodotFrameTiming?
        app.onFrameTiming = {
            calls.append("sample")
            sample = $0
        }
        tick()
        #expect(calls == ["begin", "iteration", "end", "bridge", "sample"])
        let frame = try #require(sample)
        #expect(frame.timestamp == link.timestamp)
        #expect(frame.targetTimestamp == link.targetTimestamp)
        #expect(frame.iterationCPUMS > 0)
        #expect(frame.cpuMS >= frame.iterationCPUMS)
        let sum = frame.beginRenderingMS + frame.iterationMS + frame.endRenderingMS + frame.bridgeMS
        #expect(abs(sum - frame.durationMS) < 0.000001)
    }

    #if targetEnvironment(simulator)
    @Test func simulatorOverridesOnlyTheDrawableScale() {
        let app = GodotApp(packFile: "unused.pck")
        let view = UIGodotAppView(frame: .zero)
        view.app = app
        view.contentScaleFactor = 3
        #expect(view.drawableScale == 3)
        for invalid in [0, -1, 1.5, Double.nan, Double.infinity] {
            app.simulatorRenderScale = invalid
            #expect(view.drawableScale == 3)
        }
        app.simulatorRenderScale = 0.5
        view.startGodotInstance()
        #expect(view.renderingLayer?.contentsScale == 1.5)
        #expect(view.contentScaleFactor == 3)
        app.stop()
    }
    #endif
}
