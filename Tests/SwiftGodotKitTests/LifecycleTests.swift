import CoreGraphics
import Foundation
import Testing
@testable import SwiftGodotKit

@MainActor
struct LifecycleTests {
    @Test func engineStartDefersReentrantSurfaceBinding() {
        let app = GodotApp(packFile: "fixture.pck")
        let first = UIGodotAppView(frame: .zero)
        let second = UIGodotAppView(frame: .zero)
        var calls: [String] = []
        func reenter(_ view: UIGodotAppView) {
            let ready = app.prepareSurface(for: view, bind: {
                calls.append("nested bind")
                return true
            }, start: {
                calls.append("nested start")
                return true
            })
            #expect(!ready)
        }
        let ready = app.prepareSurface(for: first, bind: {
            calls.append("bind")
            reenter(first)
            return true
        }, start: {
            calls.append("start")
            reenter(second)
            return true
        })
        #expect(ready)
        let rebound = app.prepareSurface(for: second, bind: {
            calls.append("rebind")
            return true
        }, start: {
            calls.append("second start")
            return true
        })
        #expect(rebound)
        #expect(calls == ["bind", "start", "rebind"])
    }

    @Test func failedBindingCanRetryButFailedNativeStartupCannot() {
        let app = GodotApp(packFile: "fixture.pck")
        let view = UIGodotAppView(frame: .zero)
        var failures: [GodotStartupFailureEvent.Reason] = []
        app.registerEventHandler { event in
            if case .startupFailure(let failure) = event { failures.append(failure.reason) }
        }
        var binds = 0
        var starts = 0
        for _ in 0..<3 {
            let ready = app.prepareSurface(for: view, bind: {
                binds += 1
                return binds > 1
            }, start: {
                starts += 1
                return false
            })
            #expect(!ready)
        }
        #expect(!app.start())
        #expect(binds == 2)
        #expect(starts == 1)
        #expect(failures == [.engineStartFailed])
    }

    @Test func stopDuringSurfaceStartupNeverSchedulesFrames() {
        for stopDuringBind in [true, false] {
            let app = GodotApp(packFile: "fixture.pck")
            let view = UIGodotAppView(frame: .zero)
            var starts = 0
            app.performEngineCall {
                let ready = app.prepareSurface(for: view, bind: {
                    if stopDuringBind { app.stop() }
                    return true
                }, start: {
                    starts += 1
                    app.stop()
                    return true
                })
                #expect(!ready)
            }
            #expect(starts == (stopDuringBind ? 0 : 1))
        }
    }

    @Test func startupFailureCannotRecursivelyLaunch() {
        let app = GodotApp(packFile: "absent.pck")
        var failures = 0
        app.registerEventHandler { [weak app] event in
            guard case .startupFailure = event else { return }
            failures += 1
            if failures == 1 {
                #expect(app?.start() == false)
            }
        }
        #expect(!app.start())
        #expect(failures == 1)
        #expect(!app.start())
        #expect(failures == 2)
    }

    @Test func unregisterInvalidatesOnlyThatView() {
        let app = GodotApp(packFile: "absent.pck")
        let first = GodotAppViewHandle(app: app)
        let second = GodotAppViewHandle(app: app)
        let firstID = app.registerViewCallbacks(handle: first, onReady: nil, onMessage: nil)
        app.registerViewCallbacks(handle: second, onReady: nil, onMessage: nil)
        app.unregisterViewCallbacks(id: firstID)
        first.stopDrawing()
        #expect(app.isDrawing)
        second.stopDrawing()
        #expect(!app.isDrawing)
        app.stop()
        second.stopDrawing()
        #expect(app.isDrawing)
        #expect(!second.isReady())
    }

    @Test func stopWaitsForOutermostCallAndRejectsNewWork() {
        let app = GodotApp(packFile: "absent.pck")
        var detachCount = 0
        app.registerViewCallbacks(
            handle: GodotAppViewHandle(app: app),
            onReady: nil,
            onMessage: nil,
            onDetach: { [weak app] in
                detachCount += 1
                app?.stop()
                #expect(app?.start() == false)
            }
        )
        app.performEngineCall {
            app.performEngineCall {
                app.stop()
                #expect(detachCount == 0)
            }
            #expect(detachCount == 0)
            app.performEngineCall { Issue.record("Accepted native work after stop was requested") }
        }
        #expect(detachCount == 1)
        app.stop()
        #expect(detachCount == 1)
    }

    @Test func revokedHandlersDoNotReceiveTheCurrentEvent() {
        let app = GodotApp(packFile: "absent.pck")
        final class Group { var ids: [UUID] = [] }
        let group = Group()
        var count = 0
        // The first handler to run cancels the entire group in either enumeration order.
        for _ in 0..<2 {
            group.ids.append(app.registerEventHandler { [weak app] _ in
                count += 1
                for id in group.ids { app?.unregisterEventHandler(id) }
            })
        }
        #expect(!app.start())
        #expect(!app.start())
        #expect(count == 1)
    }

    @Test func stopAfterFailureClearsPendingStateAndSubscriptions() {
        let app = GodotApp(packFile: "absent.pck")
        var failures = 0
        app.registerEventHandler { _ in failures += 1 }
        #expect(!app.start())
        app.stopDrawing()
        app.stop()
        #expect(app.isDrawing)
        #expect(!app.isPaused)
        #expect(app.touches.isEmpty)
        #expect(!app.start())
        #expect(failures == 1)
    }

    @Test func queuedViewsAndWindowsDoNotRetainAFailedApp() {
        weak var weakApp: GodotApp?
        autoreleasepool {
            let app = GodotApp(packFile: "absent.pck")
            weakApp = app
            let view = UIGodotAppView(frame: .zero)
            let window = UIGodotWindow(frame: .zero)
            view.app = app
            window.app = app
            app.queueStart(view)
            app.queueLayout(view)
            app.queueGodotWindow(window)
            #expect(!app.start())
        }
        #expect(weakApp == nil)
    }
}
