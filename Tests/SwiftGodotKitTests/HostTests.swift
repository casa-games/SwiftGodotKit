import Foundation
import Testing
@testable import SwiftGodotKit

@MainActor
struct HostTests {
    @Test func missingPackReportsOneFailurePerAttempt() {
        let app = GodotApp(packFile: "absent.pck")
        var reasons: [GodotStartupFailureEvent.Reason] = []
        let handler = app.registerEventHandler { event in
            if case .startupFailure(let failure) = event {
                reasons.append(failure.reason)
            }
        }
        #expect(!app.start())
        #expect(reasons == [.sourcePathMissing])
        app.unregisterEventHandler(handler)
        #expect(!app.start())
        #expect(reasons.count == 1)
        #expect(app.instance == nil)
        #expect(SurfaceCalls.active == nil)
    }

    @Test func invalidProjectCannotReachNativeStartup() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let app = GodotApp(packFile: "ignored.pck")
        app.configureLaunch(source: directory.absoluteString, scene: "res://absent.tscn")
        var reasons: [GodotStartupFailureEvent.Reason] = []
        app.registerEventHandler { event in
            if case .startupFailure(let failure) = event {
                reasons.append(failure.reason)
            }
        }
        #expect(!app.start())
        try Data().write(to: directory.appending(path: "project.godot"))
        #expect(!app.start())
        #expect(reasons == [.projectFileMissing, .sceneMissing])
        #expect(app.instance == nil)
    }

    @Test func prematureWorkIsRejected() {
        let app = GodotApp(packFile: "absent.pck")
        var warnings: [GodotWarningEvent.Code] = []
        app.registerEventHandler { event in
            if case .warning(let warning) = event {
                warnings.append(warning.code)
            }
        }
        app.runOnGodotThread { Issue.record("Ran without an engine") }
        #expect(warnings == [.runOnGodotThreadBeforeInstance])
        app.stop()
        app.stop()
        #expect(app.instance == nil)
    }

    @Test func missingNativeEntryPointsFailInitialization() {
        #expect(SurfaceCalls(load: { _ in nil }) == nil)
    }

    @Test func viewCannotQueryUninitializedEngine() {
        let app = GodotApp(packFile: "absent.pck")
        let handle = GodotAppViewHandle(app: app)
        #expect(handle.getRoot() == nil)
        #expect(!handle.isReady())
    }

    @Test func defaultRendererMatchesRuntime() {
        let app = GodotApp(packFile: "test.pck")
        #if targetEnvironment(simulator)
        #expect(app.renderingDriver == "opengl3")
        #expect(app.renderingMethod == "gl_compatibility")
        #else
        #expect(app.renderingDriver == "metal")
        #expect(app.renderingMethod == "mobile")
        #endif
    }
}
