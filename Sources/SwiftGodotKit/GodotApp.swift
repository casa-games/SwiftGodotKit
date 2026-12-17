//
//  GodotApp.swift
//
//

import SwiftUI
import SwiftGodot
import Foundation
import OSLog
#if canImport(Dispatch)
import Dispatch
#endif
#if os(iOS)
import UIKit
#endif

@MainActor
public final class GodotAppViewHandle {
    private weak var app: GodotApp?
    fileprivate var viewId: Int64?

    internal init(app: GodotApp) {
        self.app = app
    }

    fileprivate func invalidate() {
        app = nil
        viewId = nil
    }

    public func pause() {
        app?.pause()
    }

    public func resume() {
        app?.resume()
    }

    public func getRoot() -> Node? {
        guard let instance = app?.instance, instance.isStarted(),
              let sceneTree = Engine.getMainLoop() as? SceneTree else { return nil }
        return sceneTree.root
    }

    public func isReady() -> Bool {
        getRoot() != nil
    }

    public func emitMessage(_ message: VariantDictionary) {
        app?.emitMessage(message, from: viewId)
    }

    public func startDrawing() {
        app?.startDrawing()
    }

    public func stopDrawing() {
        app?.stopDrawing()
    }
}

private struct ViewCallback {
    let handle: GodotAppViewHandle
    let viewId: Int64
    let onReady: (@MainActor (GodotAppViewHandle) -> Void)?
    let onMessage: (@MainActor (VariantDictionary) -> Void)?
    let onDetach: (@MainActor () -> Void)?
    var didSendReady = false
}

/// You create a single Godot App per application, this contains your game PCK
@MainActor
@Observable
public class GodotApp: ObservableObject {
    let path: String
    let renderingDriver: String
    let renderingMethod: String
    let displayDriver: String
    let extraArgs: [String]
    let maxTouchCount = 32
    // Views retain the app. Queuing them strongly would keep a failed launch alive.
    @ObservationIgnored private let pendingStart = NSHashTable<TTGodotAppView>.weakObjects()
    @ObservationIgnored private let pendingLayout = NSHashTable<TTGodotAppView>.weakObjects()
    @ObservationIgnored private let pendingWindow = NSHashTable<TTGodotWindow>.weakObjects()
    @ObservationIgnored private var isStarting = false
    private enum EngineStartup { case waiting, starting, running, failed }
    @ObservationIgnored private var engineStartup = EngineStartup.waiting
    @ObservationIgnored private var isStopping = false
    @ObservationIgnored private var stopRequested = false
    @ObservationIgnored private var callDepth = 0
    @ObservationIgnored private var pendingMessages: [UUID: VariantDictionary] = [:]

    /// Set before start() to time source preparation and native engine setup.
    @ObservationIgnored public var onStartupTiming: (@MainActor (GodotStartupTiming) -> Void)?

    #if os(macOS)
    internal let appDelegate: GodotAppDelegate
    #endif

    #if os(iOS)
    /// Receives one sample per executed display-link iteration. Keep the callback short.
    @ObservationIgnored public var onFrameTiming: (@MainActor (GodotFrameTiming) -> Void)?
    #if targetEnvironment(simulator)
    /// Opt-in diagnostic multiplier for the main drawable. Set before attaching the view.
    /// Values outside 0.25...1 use the original display scale.
    @ObservationIgnored public var simulatorRenderScale: Double = 1
    #endif
    @ObservationIgnored let windows = NSHashTable<TTGodotWindow>.weakObjects()
    @ObservationIgnored var touches: [UITouch?] = []
    @ObservationIgnored private var lifecycleObservers: [NSObjectProtocol] = []
    #endif
    
    /// The Godot instance for this host, if it was successfully created
    @ObservationIgnored private(set) var instance: GodotInstance?
    @ObservationIgnored public private(set) var isPaused = false
    @ObservationIgnored public private(set) var isDrawing = true
    @ObservationIgnored private var hostBridge: SwiftGodotHostBridge?
    @ObservationIgnored private var callbacks: [UUID: ViewCallback] = [:]
    @ObservationIgnored private var runtimeEventHandlers: [UUID: @MainActor (GodotAppEvent) -> Void] = [:]
    @ObservationIgnored private var launchSourceOverride: String?
    @ObservationIgnored private var launchSceneOverride: String?
    @ObservationIgnored private var nextViewId: Int64 = 1
    @ObservationIgnored private var lifecycleHasFocus = true
    @ObservationIgnored private var lifecycleIsPaused = false

    private enum StartupSource {
        case directory(String)
        case packFile(String)
    }

    /// Initializes Godot to render a scene.
    /// - Parameters:
    ///  - packFile: the name of the pack file in the godotPackPath.
    ///  - godotPackPath: the directory where a scene can be created from, if it is not
    /// provided, this will try the `Bundle.main.resourcePath` directory, and if that is nil,
    /// then current "." directory will be used as the basis
    ///  - renderingDriver: the name of the Godot driver to use. The default is `metal` on devices and macOS, and `opengl3` in the iOS Simulator.
    ///  - renderingMethod: the Godot rendering method to use. The default is `mobile` on devices and macOS, and `gl_compatibility` in the iOS Simulator.
    ///  - displayDriver: the Godot display driver, defaults to `embedded`
    public init (
        packFile: String,
        godotPackPath: String? = nil,
        renderingDriver: String? = nil,
        renderingMethod: String? = nil,
        displayDriver: String = "embedded",
        extraArgs: [String] = []
    ) {
        let dir = godotPackPath ?? Bundle.main.resourcePath ?? "."
        path = "\(dir)/\(packFile)"
        #if os(iOS) && targetEnvironment(simulator)
        self.renderingDriver = renderingDriver ?? "opengl3"
        self.renderingMethod = renderingMethod ?? "gl_compatibility"
        #else
        self.renderingDriver = renderingDriver ?? "metal"
        self.renderingMethod = renderingMethod ?? "mobile"
        #endif
        self.displayDriver = displayDriver
        self.extraArgs = extraArgs
        
        #if os(macOS)
        self.appDelegate = GodotAppDelegate()
        self.appDelegate.app = self
        #endif

        #if os(iOS)
        registerLifecycleObservers()
        switch UIApplication.shared.applicationState {
        case .active:
            lifecycleHasFocus = true
            lifecycleIsPaused = false
        case .background:
            lifecycleHasFocus = false
            lifecycleIsPaused = true
        case .inactive:
            lifecycleHasFocus = false
            lifecycleIsPaused = false
        @unknown default:
            lifecycleHasFocus = false
            lifecycleIsPaused = false
        }
        #endif
    }

    isolated deinit {
        #if os(iOS)
        for observer in lifecycleObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        lifecycleObservers.removeAll()
        #endif
    }

    func startPending() {
        guard instance != nil else { return }

        let starts = pendingStart.allObjects
        pendingStart.removeAllObjects()
        for view in starts where !stopRequested {
            view.startGodotInstance()
        }

        let layouts = pendingLayout.allObjects
        pendingLayout.removeAllObjects()
        for view in layouts {
#if os(macOS)
            view.needsLayout = true
#else
            view.setNeedsLayout()
#endif
        }

        drainPendingWindows()
    }

    @discardableResult
    public func start() -> Bool {
        guard !isStarting, !isStopping, !stopRequested,
              engineStartup != .starting, engineStartup != .failed else { return false }
        isStarting = true
        defer { isStarting = false }
        performEngineCall { startEngine() }
        return instance != nil && engineStartup != .failed
    }

    private func startEngine() {
        if instance != nil {
            if isPaused {
                resume()
            }
            return
        }

        #if os(iOS)
        touches = [UITouch?](repeating: nil, count: maxTouchCount)
        #endif
        let scene = normalizedScene(launchSceneOverride)
        let sourcePath = normalizedPath(launchSourceOverride) ?? path
        let args = measureStartup(.prepare) { launchArguments(sourcePath: sourcePath, scene: scene) }
        guard let args, !stopRequested else { return }
        Logger.App.info("GodotApp.start renderer=\(self.renderingMethod, privacy: .public)")

        measureStartup(.createInstance) { instance = GodotInstance.create(args: args) }
        guard let instance else {
            Logger.App.error("GodotApp.start failed to create GodotInstance")
            emitRuntimeEvent(
                .startupFailure(
                    GodotStartupFailureEvent(
                        reason: .instanceCreationFailed,
                        sourcePath: sourcePath,
                        scene: scene
                    )
                )
            )
            return
        }
        isPaused = false
        Logger.App.info("GodotApp.start created instance. isStarted=\(instance.isStarted())")

#if os(macOS)
        NSApplication.shared.delegate = appDelegate
#endif

        guard !stopRequested else { return }
        startPending()
        pollBridgeAndReadiness()
    }

    private func launchArguments(sourcePath: String, scene: String?) -> [String]? {
        guard let startupSource = validateStartupSource(sourcePath: sourcePath, scene: scene) else {
            return nil
        }

        guard !stopRequested else { return nil }
        var args: [String] = []
        switch startupSource {
        case .directory(let directory):
            args.append(contentsOf: ["--path", directory])
        case .packFile(let packFile):
            args.append(contentsOf: ["--main-pack", packFile])
        }
        args.append(contentsOf: [
            "--rendering-driver", renderingDriver,
            "--rendering-method", renderingMethod
        ])
        #if os(macOS)
        let godotDisplayDriver = self.displayDriver
        if godotDisplayDriver == "embedded" {
            args.append("--embedded")
        }
        #elseif os(iOS)
        let godotDisplayDriver = self.displayDriver == "embedded" ? "iOS" : self.displayDriver
        #else
        let godotDisplayDriver = self.displayDriver
        #endif
        args.append(contentsOf: [
            "--display-driver", godotDisplayDriver
        ])
        if let scene {
            args.append(scene)
        }
        args.append(contentsOf: extraArgs)
        return args
    }

    /// A SwiftUI update can reenter while the native layer or the engine is starting.
    /// Guard both steps, since rebinding a surface mid-start replaces Godot's active layer.
    func prepareSurface(for view: TTGodotAppView, bind: () -> Bool, start: () -> Bool) -> Bool {
        guard !isStopping, !stopRequested else { return false }
        switch engineStartup {
        case .starting:
            queueStart(view)
            return false
        case .failed:
            return false
        case .running:
            return bind() && !stopRequested
        case .waiting:
            break
        }

        engineStartup = .starting
        guard measureStartup(.bindSurface, bind), !stopRequested else {
            engineStartup = .waiting
            return false
        }
        // Native setup may have partially initialized global state. Do not retry it.
        guard measureStartup(.startInstance, start) else {
            engineStartup = .failed
            pendingStart.removeAllObjects()
            emitRuntimeEvent(.startupFailure(GodotStartupFailureEvent(
                reason: .engineStartFailed,
                sourcePath: normalizedPath(launchSourceOverride) ?? path,
                scene: normalizedScene(launchSceneOverride)
            )))
            return false
        }
        guard !stopRequested else { return false }
        engineStartup = .running
        pendingStart.remove(view)
        startPending()
        return !stopRequested
    }

    /// Finish an active Swift/native call before destroying the objects it still uses.
    /// Main-actor isolation alone does not prevent synchronous callbacks from reentering stop().
    func performEngineCall(_ body: () -> Void) {
        guard !isStopping, !stopRequested else { return }
        callDepth += 1
        defer {
            callDepth -= 1
            if callDepth == 0 && stopRequested { stop() }
        }
        body()
    }

    /// Detach views and release queued native values while the engine can still free them.
    public func stop() {
        guard !isStopping else { return }
        guard callDepth == 0 else {
            stopRequested = true
            return
        }
        isStopping = true
        stopRequested = false
        defer { isStopping = false }
        let engine = instance
        instance = nil
        engineStartup = .waiting
        let wasAttached = hostBridge != nil
        hostBridge?.onMessageToHost = nil
        hostBridge = nil
        pendingMessages.removeAll()
        pendingStart.removeAllObjects()
        pendingLayout.removeAllObjects()
        pendingWindow.removeAllObjects()
        for id in Array(callbacks.keys) { unregisterViewCallbacks(id: id) }
        #if os(iOS)
        touches.removeAll()
        for window in windows.allObjects { window.detachFromEngine() }
        #endif
        if let engine { GodotInstance.destroy(instance: engine) }
        isPaused = false
        isDrawing = true
        if wasAttached {
            emitRuntimeEvent(.bridge(GodotBridgeEvent(state: .detached)))
        }
        runtimeEventHandlers.removeAll()
        onStartupTiming = nil
        #if os(iOS)
        onFrameTiming = nil
        #endif
    }

    public func pause() {
        guard let instance else { return }
        performEngineCall {
            guard !isPaused else { return }
            isPaused = true
            instance.pause()
        }
    }

    public func resume() {
        guard let instance else { return }
        performEngineCall {
            guard isPaused else { return }
            isPaused = false
            instance.resume()
        }
    }

    public func startDrawing() {
        isDrawing = true
    }

    public func stopDrawing() {
        isDrawing = false
    }

    /// iOS hosts start and advance the engine on the main actor.
    /// From a background task, await this call to hop onto that actor.
    public func runOnGodotThread(_ block: @MainActor () -> Void) {
        guard let instance else {
            Logger.App.error("runOnGodotThread called before Godot instance was created")
            emitRuntimeEvent(
                .warning(
                    GodotWarningEvent(
                        code: .runOnGodotThreadBeforeInstance,
                        detail: "runOnGodotThread called before Godot instance was created"
                    )
                )
            )
            return
        }
        guard instance.isStarted() else { return }

        performEngineCall(block)
    }

    #if os(iOS)
    private func registerLifecycleObservers() {
        let center = NotificationCenter.default
        let didBecomeActive = center.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applicationDidBecomeActive() }
        }

        let willResignActive = center.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applicationDidResignActive() }
        }

        let didEnterBackground = center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applicationDidEnterBackground() }
        }

        let willEnterForeground = center.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applicationWillEnterForeground() }
        }

        lifecycleObservers = [didBecomeActive, willResignActive, didEnterBackground, willEnterForeground]
    }
    #endif

    func applicationDidBecomeActive() {
        instance?.focusIn()
        resume()
        setApplicationFocus(true)
    }

    func applicationDidResignActive() {
        instance?.focusOut()
        pause()
        setApplicationFocus(false)
    }

    #if os(iOS)
    func applicationDidEnterBackground() {
        setApplicationPaused(true)
    }

    func applicationWillEnterForeground() {
        setApplicationPaused(false)
    }
    #endif

    private func setApplicationFocus(_ focused: Bool) {
        guard lifecycleHasFocus != focused else { return }
        lifecycleHasFocus = focused
        let notification = Int32(focused ? MainLoop.notificationApplicationFocusIn : MainLoop.notificationApplicationFocusOut)
        postMainLoopNotification(notification, label: focused ? "focus_in" : "focus_out")
    }

    private func setApplicationPaused(_ paused: Bool) {
        guard lifecycleIsPaused != paused else { return }
        lifecycleIsPaused = paused
        let notification = Int32(paused ? MainLoop.notificationApplicationPaused : MainLoop.notificationApplicationResumed)
        postMainLoopNotification(notification, label: paused ? "paused" : "resumed")
    }

    private func postMainLoopNotification(_ notification: Int32, label: String) {
        guard let instance, instance.isStarted() else { return }
        emitRuntimeEvent(.lifecycle(GodotLifecycleEvent(label: label, notification: notification)))
        runOnGodotThread {
            Engine.getMainLoop()?.notification(what: notification)
            Logger.App.debug("MainLoop notification \(label, privacy: .public) (\(notification))")
        }
    }

    func queueStart(_ godotAppView: TTGodotAppView) {
        pendingStart.add(godotAppView)
    }

    func queueLayout(_ godotAppView: TTGodotAppView) {
        pendingLayout.add(godotAppView)
    }

    func queueGodotWindow(_ godotWindow: TTGodotWindow) {
        pendingWindow.add(godotWindow)
    }

    func removePendingView(_ view: TTGodotAppView) {
        pendingStart.remove(view)
        pendingLayout.remove(view)
    }

    func removePendingWindow(_ window: TTGodotWindow) {
        pendingWindow.remove(window)
    }

    public func configureLaunch(source: String? = nil, scene: String? = nil) {
        if instance != nil {
            let normalizedSource = normalizedPath(source)
            let normalizedScene = normalizedScene(scene)
            if launchSourceOverride != normalizedSource || launchSceneOverride != normalizedScene {
                Logger.App.error("Ignoring source/scene change because GodotApp is already started")
            }
            return
        }
        launchSourceOverride = normalizedPath(source)
        launchSceneOverride = normalizedScene(scene)
    }

    @discardableResult
    func registerViewCallbacks(
        handle: GodotAppViewHandle,
        onReady: (@MainActor (GodotAppViewHandle) -> Void)?,
        onMessage: (@MainActor (VariantDictionary) -> Void)?,
        onDetach: (@MainActor () -> Void)? = nil
    ) -> UUID {
        let viewId = nextViewId
        nextViewId += 1
        handle.viewId = viewId

        let id = UUID()
        callbacks[id] = ViewCallback(handle: handle, viewId: viewId, onReady: onReady, onMessage: onMessage, onDetach: onDetach)
        notifyReadyIfPossible(for: id)
        return id
    }

    func unregisterViewCallbacks(id: UUID?) {
        guard let id, let entry = callbacks.removeValue(forKey: id) else { return }
        entry.handle.invalidate()
        entry.onDetach?()
    }

    @discardableResult
    public func registerEventHandler(_ handler: @escaping @MainActor (GodotAppEvent) -> Void) -> UUID {
        let id = UUID()
        runtimeEventHandlers[id] = handler
        return id
    }

    public func unregisterEventHandler(_ id: UUID?) {
        guard let id else { return }
        runtimeEventHandlers[id] = nil
    }

    func emitRuntimeEvent(_ event: GodotAppEvent) {
        // Snapshot IDs, not closures. A handler may revoke another subscription.
        for id in Array(runtimeEventHandlers.keys) where !stopRequested {
            runtimeEventHandlers[id]?(event)
        }
    }

    func pollBridgeAndReadiness() {
        guard !stopRequested, engineStartup != .failed else { return }
        drainPendingWindows()
        _ = ensureHostBridgeAttached()
        notifyReadyIfPossible()
    }

    private func drainPendingWindows() {
        guard pendingWindow.count > 0 else { return }
        let windows = pendingWindow.allObjects
        pendingWindow.removeAllObjects()
        for window in windows where !stopRequested {
            window.initGodotWindow()
        }
    }

    public func emitMessage(_ message: VariantDictionary, from viewId: Int64? = nil) {
        runOnGodotThread { [weak self] in
            guard let self, let bridge = self.ensureHostBridgeAttached() else { return }
            let payload = VariantDictionary(from: message)
            if let viewId {
                payload[BridgeRouting.viewIdKey] = Variant(viewId)
            }
            bridge.receiveMessageFromHost(message: payload)
        }
    }

    private func notifyReadyIfPossible() {
        for id in callbacks.keys {
            notifyReadyIfPossible(for: id)
        }
    }

    private func notifyReadyIfPossible(for id: UUID) {
        guard
            var callback = callbacks[id],
            !callback.didSendReady,
            let instance,
            instance.isStarted(),
            Engine.getMainLoop() is SceneTree
        else {
            return
        }
        callback.didSendReady = true
        callbacks[id] = callback
        guard callback.onReady != nil else { return }
        DispatchQueue.main.async { [weak self, weak instance] in
            guard let self, let instance, self.instance === instance,
                  let current = self.callbacks[id] else { return }
            self.performEngineCall { current.onReady?(current.handle) }
        }
    }

    private func broadcastMessage(_ message: VariantDictionary) {
        let targetViewId = BridgeRouting.routedViewId(from: message)
        let recipients = callbacks.compactMap { id, callback -> UUID? in
            guard callback.onMessage != nil,
                  targetViewId == nil || callback.viewId == targetViewId else { return nil }
            return id
        }
        guard instance != nil, !recipients.isEmpty else { return }

        // The queued closure owns only a token. stop() drops the native dictionary
        // before shutdown even if the main queue has not yet delivered this message.
        let token = UUID()
        pendingMessages[token] = message
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.performEngineCall {
                guard let payload = self.pendingMessages.removeValue(forKey: token) else { return }
                for id in recipients where !self.stopRequested {
                    self.callbacks[id]?.onMessage?(payload)
                }
            }
        }
    }

    private func ensureHostBridgeAttached() -> SwiftGodotHostBridge? {
        guard let instance, instance.isStarted() else { return nil }
        guard let sceneTree = Engine.getMainLoop() as? SceneTree else {
            return nil
        }
        let root = sceneTree.root

        if let hostBridge, hostBridge.handle != nil, hostBridge.getParent() != nil {
            return hostBridge
        }

        if let existing = root.findChild(pattern: SwiftGodotHostBridge.nodeName) as? SwiftGodotHostBridge {
            existing.onMessageToHost = { [weak self] message in
                self?.broadcastMessage(message)
            }
            hostBridge = existing
            emitRuntimeEvent(.bridge(GodotBridgeEvent(state: .attachedExisting)))
            return existing
        }

        let bridge = SwiftGodotHostBridge()
        bridge.name = StringName(SwiftGodotHostBridge.nodeName)
        bridge.onMessageToHost = { [weak self] message in
            self?.broadcastMessage(message)
        }
        root.addChild(node: bridge)
        hostBridge = bridge
        emitRuntimeEvent(.bridge(GodotBridgeEvent(state: .attachedCreated)))
        return bridge
    }

    private func normalizedPath(_ source: String?) -> String? {
        guard let source, !source.isEmpty else { return nil }
        if source.hasPrefix("file://"), let url = URL(string: source), url.isFileURL {
            return url.path
        }
        return source
    }

    private func normalizedScene(_ scene: String?) -> String? {
        guard let scene, !scene.isEmpty else { return nil }
        return scene
    }

    private func validateStartupSource(sourcePath: String, scene: String?) -> StartupSource? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: sourcePath, isDirectory: &isDirectory) else {
            Logger.App.error("GodotApp.start failed: source path does not exist: \(sourcePath, privacy: .private)")
            emitRuntimeEvent(
                .startupFailure(
                    GodotStartupFailureEvent(
                        reason: .sourcePathMissing,
                        sourcePath: sourcePath,
                        scene: scene
                    )
                )
            )
            return nil
        }

        if isDirectory.boolValue {
            let projectFile = sourcePath + "/project.godot"
            guard FileManager.default.fileExists(atPath: projectFile) else {
                Logger.App.error("GodotApp.start failed: missing project.godot in source directory: \(sourcePath, privacy: .private)")
                emitRuntimeEvent(
                    .startupFailure(
                        GodotStartupFailureEvent(
                            reason: .projectFileMissing,
                            sourcePath: sourcePath,
                            scene: scene
                        )
                    )
                )
                return nil
            }

            let cacheFile = sourcePath + "/.godot/global_script_class_cache.cfg"
            if !FileManager.default.fileExists(atPath: cacheFile) {
                Logger.App.warning("GodotApp.start warning: missing global script cache at \(cacheFile, privacy: .private). Godot will need to rebuild cache.")
                emitRuntimeEvent(
                    .warning(
                        GodotWarningEvent(
                            code: .globalScriptCacheMissing,
                            detail: "Missing global script cache at \(cacheFile). Godot will rebuild cache."
                        )
                    )
                )
            }

            if let scene, let scenePath = resolveScenePathForValidation(scene: scene, sourceDirectory: sourcePath) {
                guard FileManager.default.fileExists(atPath: scenePath) else {
                    Logger.App.error("GodotApp.start failed: scene does not exist: \(scenePath, privacy: .private)")
                    emitRuntimeEvent(
                        .startupFailure(
                            GodotStartupFailureEvent(
                                reason: .sceneMissing,
                                sourcePath: sourcePath,
                                scene: scene
                            )
                        )
                    )
                    return nil
                }
            }

            return .directory(sourcePath)
        }

        if let scene {
            if scene.hasPrefix("/") {
                if !FileManager.default.fileExists(atPath: scene) {
                    Logger.App.error("GodotApp.start failed: absolute scene path does not exist: \(scene, privacy: .private)")
                    emitRuntimeEvent(
                        .startupFailure(
                            GodotStartupFailureEvent(
                                reason: .sceneMissing,
                                sourcePath: sourcePath,
                                scene: scene
                            )
                        )
                    )
                    return nil
                }
            } else if scene.hasPrefix("file://"), let scenePath = normalizedPath(scene), !FileManager.default.fileExists(atPath: scenePath) {
                Logger.App.error("GodotApp.start failed: file scene path does not exist: \(scenePath, privacy: .private)")
                emitRuntimeEvent(
                    .startupFailure(
                        GodotStartupFailureEvent(
                            reason: .sceneMissing,
                            sourcePath: sourcePath,
                            scene: scene
                        )
                    )
                )
                return nil
            } else if !scene.hasPrefix("res://") && !scene.contains("://") {
                Logger.App.warning("GodotApp.start warning: scene '\(scene, privacy: .private)' is relative while launching from a pack file; validation is limited.")
                emitRuntimeEvent(
                    .warning(
                        GodotWarningEvent(
                            code: .limitedSceneValidation,
                            detail: "Scene '\(scene)' is relative while launching from a pack file; validation is limited."
                        )
                    )
                )
            }
        }

        return .packFile(sourcePath)
    }

    private func resolveScenePathForValidation(scene: String, sourceDirectory: String) -> String? {
        if scene.hasPrefix("res://") {
            let suffix = String(scene.dropFirst("res://".count))
            return sourceDirectory + "/" + suffix
        }
        if scene.hasPrefix("file://") {
            return normalizedPath(scene)
        }
        if scene.hasPrefix("/") {
            return scene
        }
        if scene.contains("://") {
            Logger.App.warning("GodotApp.start warning: skipping filesystem validation for scene URI: \(scene, privacy: .private)")
            emitRuntimeEvent(
                .warning(
                    GodotWarningEvent(
                        code: .skippedSceneValidationUri,
                        detail: "Skipping filesystem validation for scene URI: \(scene)"
                    )
                )
            )
            return nil
        }
        return sourceDirectory + "/" + scene
    }

    #if os(iOS)
    func getTouchId(touch: UITouch) -> Int {
        var first = -1
        for i in touches.indices {
            if first == -1 && touches[i] == nil {
                first = i;
                continue;
            }
            if (touches[i] == touch) {
                return i;
            }
        }

        if (first != -1) {
            touches[first] = touch;
            return first;
        }

        return -1;
    }

    func removeTouchId(id: Int) {
        touches[id] = nil
    }
    #endif
}

public extension EnvironmentValues {
    @Entry var godotApp: GodotApp? = nil
}
