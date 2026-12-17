//
//  GodotAppView.swift
//
//

import OSLog
import QuartzCore
import SwiftUI
import SwiftGodot
import libgodot

#if os(iOS)
public struct GodotAppView: UIViewRepresentable {
    @SwiftUI.Environment(\.godotApp) var app: GodotApp?
    var view = UIGodotAppView(frame: CGRect.zero)
    let source: String?
    let scene: String?
    let onReady: (@MainActor (GodotAppViewHandle) -> Void)?
    let onMessage: (@MainActor (VariantDictionary) -> Void)?
    
    public init(
        source: String? = nil,
        scene: String? = nil,
        onReady: (@MainActor (GodotAppViewHandle) -> Void)? = nil,
        onMessage: (@MainActor (VariantDictionary) -> Void)? = nil
    ) {
        self.source = source
        self.scene = scene
        self.onReady = onReady
        self.onMessage = onMessage
    }

    public func makeUIView(context: Context) -> UIGodotAppView {
        guard let app else {
            Logger.App.error("No GodotApp instance, you must pass it on the environment using \\.godotApp")
            return view
        }

        app.configureLaunch(source: source, scene: scene)
        app.start()
        view.contentScaleFactor = context.environment.displayScale
        view.isMultipleTouchEnabled = true
        view.app = app
        view.source = source
        view.scene = scene
        view.onReady = onReady
        view.onMessage = onMessage
        view.syncCallbackRegistration()
        return view
    }

    public func updateUIView(_ uiView: UIGodotAppView, context: Context) {
        app?.configureLaunch(source: source, scene: scene)
        uiView.source = source
        uiView.scene = scene
        uiView.onReady = onReady
        uiView.onMessage = onMessage
        uiView.syncCallbackRegistration()
        uiView.startGodotInstance()
    }
}

typealias TTGodotAppView = UIGodotAppView
typealias TTGodotWindow = UIGodotWindow

public class UIGodotAppView: UIView {
    public var renderingLayer: CALayer? = nil
    private var displayLink : CADisplayLink? = nil
    private var didInitializeRenderingLayer = false
    
    private var embedded: DisplayServerAppleEmbeddedBridge.Handle?
    private var callbackToken: UUID?
    private weak var callbackApp: GodotApp?
    private var didEmitDisplayServerNotEmbeddedWarning = false
    
    public var app: GodotApp?
    public var source: String?
    public var scene: String?
    public var onReady: (@MainActor (GodotAppViewHandle) -> Void)?
    public var onMessage: (@MainActor (VariantDictionary) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }
    
    private func commonInit() {
        guard let app else {
            Logger.App.error("commonInit: GodotApp was nil")
            return
        }
        let layerPointer = app.renderingDriver.withCString {
            libgodot.libgodot_ios_create_rendering_layer($0)
        }
        guard let layerPointer else {
            Logger.App.error("commonInit: unsupported rendering driver \(app.renderingDriver, privacy: .public)")
            return
        }
        let renderingLayer = Unmanaged<CALayer>.fromOpaque(layerPointer).takeRetainedValue()
        // SwiftUI may attach the window after the first layer is created.
        // Keep a nonempty drawable until layout supplies the view bounds.
        let initial = window?.windowScene?.screen.bounds.size ?? bounds.size
        let size = max(1, initial.width, initial.height)
        renderingLayer.frame.size = CGSize(width: size, height: size)
        renderingLayer.contentsScale = drawableScale
        
        layer.addSublayer(renderingLayer)
        self.renderingLayer = renderingLayer
    }
    
    isolated deinit {
        renderingLayer?.removeFromSuperlayer()
        unregisterCallbacks()
    }
    
    public override var bounds: CGRect {
        didSet {
            resizeWindow()
        }
    }
    
    var drawableScale: CGFloat {
        #if targetEnvironment(simulator)
        if let scale = app?.simulatorRenderScale, (0.25...1).contains(scale) {
            return contentScaleFactor * scale
        }
        #endif
        return contentScaleFactor
    }

    func resizeWindow() {
        guard app?.instance != nil, let embedded else { return }

        // Use the scale captured at layer creation, as all touch paths do.
        let scale = renderingLayer?.contentsScale ?? contentScaleFactor
        DisplayServerAppleEmbeddedBridge.resizeWindow(
            embedded,
            size: Vector2i(x: Int32(bounds.width * scale), y: Int32(bounds.height * scale)),
            id: Int32(DisplayServer.mainWindowId)
        )
    }

    public override func layoutSubviews() {
        if let renderingLayer {
            renderingLayer.frame = self.bounds
            if didInitializeRenderingLayer {
                let layerPointer = Unmanaged.passUnretained(renderingLayer).toOpaque()
                libgodot.libgodot_ios_layout_rendering_layer(layerPointer)
            }
        }
        if let instance = app?.instance {
            if instance.isStarted() {
                if embedded == nil {
                    if let displayServer = DisplayServerAppleEmbeddedBridge.getSingleton() {
                        embedded = displayServer
                    } else {
                        emitDisplayServerNotEmbeddedWarning(context: "layoutSubviews")
                    }
                }
                if embedded != nil {
                    resizeWindow()
                }
            }
        }
        super.layoutSubviews()
    }
    
    func startGodotInstance() {
        syncCallbackRegistration()
        guard let app else {
            return
        }
        app.performEngineCall { bindRenderingLayer(to: app) }
    }

    private func bindRenderingLayer(to app: GodotApp) {
        if renderingLayer == nil {
            commonInit()
        }
        guard let renderingLayer else {
            Logger.App.error("startGodotInstance: renderingLayer was nil")
            return
        }
        if let instance = app.instance {
            guard app.prepareSurface(
                for: self,
                bind: { installSurface(renderingLayer) },
                start: { instance.isStarted() || instance.start() }
            ) else { return }
            if displayLink == nil {
                let displayLink = CADisplayLink(target: self, selector: #selector(iterate))
                displayLink.add(to: .current, forMode: RunLoop.Mode.default)
                self.displayLink = displayLink
            }
            if embedded == nil {
                if let displayServer = DisplayServerAppleEmbeddedBridge.getSingleton() {
                    embedded = displayServer
                } else {
                    emitDisplayServerNotEmbeddedWarning(context: "startGodotInstance")
                }
            }
            if embedded != nil {
                resizeWindow()
            }
            app.pollBridgeAndReadiness()
        } else {
            app.queueStart(self)
        }
    }

    private func installSurface(_ renderingLayer: CALayer) -> Bool {
        let layerPointer = Unmanaged.passUnretained(renderingLayer).toOpaque()
        if !didInitializeRenderingLayer {
            libgodot.libgodot_ios_initialize_rendering_layer(layerPointer)
            didInitializeRenderingLayer = true
        }
        guard let surface = AppleNativeSurfaceBridge.create(layer: UInt(bitPattern: layerPointer)),
              DisplayServerAppleEmbeddedBridge.setNativeSurface(surface) else {
            Logger.App.error("startGodotInstance: native surface binding failed")
            return false
        }
        return true
    }

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let app, app.instance != nil, let renderingLayer else { return }
        let contentsScale = renderingLayer.contentsScale
        
        var touchData: [[String : Any]] = []
        for touch in touches {
            var location = touch.location(in: self)
            if !bounds.contains(location) {
                continue
            }
            let touchId = app.getTouchId(touch: touch)
            if touchId == -1 {
                continue
            }
            location.x -= renderingLayer.frame.origin.x
            location.y -= renderingLayer.frame.origin.y
            let tapCount = touch.tapCount
            touchData.append([ "touchId": touchId, "location": location, "tapCount": tapCount ])
        }
        {
            let windowId = Int32(DisplayServer.mainWindowId)
            for touch in touchData {
                guard let touchId = touch["touchId"] as? Int,
                      let location = touch["location"] as? CGPoint,
                      let tapCount = touch["tapCount"] as? Int,
                      let displayServer = DisplayServerAppleEmbeddedBridge.getSingleton()
                else { continue }
                
                DisplayServerAppleEmbeddedBridge.touchPress(
                    displayServer,
                    idx: Int32(touchId),
                    x: Int32(location.x * contentsScale),
                    y: Int32(location.y * contentsScale),
                    pressed: true,
                    doubleClick: tapCount > 1,
                    window: windowId
                )
            }
        }()
    }
    
    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let app, let renderingLayer, app.instance != nil else { return }
        let contentsScale = renderingLayer.contentsScale
        
        var touchData: [[String : Any]] = []
        for touch in touches {
            let touchId = app.getTouchId(touch: touch)
            if touchId == -1 {
                continue
            }
            var location = touch.location(in: self)
            location.x -= renderingLayer.frame.origin.x
            location.y -= renderingLayer.frame.origin.y
            var prevLocation = touch.previousLocation(in: self)
            prevLocation.x -= renderingLayer.frame.origin.x
            prevLocation.y -= renderingLayer.frame.origin.y
            let alt = touch.altitudeAngle
            let azim = touch.azimuthUnitVector(in: self)
            let force = touch.force
            let maximumPossibleForce = touch.maximumPossibleForce
            touchData.append([ "touchId": touchId, "location": location, "prevLocation": prevLocation, "alt": alt, "azim": azim, "force": force, "maximumPossibleForce": maximumPossibleForce ])
        }
        
        {
            let windowId = Int32(DisplayServer.mainWindowId)
            for touch in touchData {
                guard let touchId = touch["touchId"] as? Int,
                      let location = touch["location"] as? CGPoint,
                      let prevLocation = touch["prevLocation"] as? CGPoint,
                      let alt = touch["alt"] as? CGFloat,
                      let azim = touch["azim"] as? CGVector,
                      let force = touch["force"] as? CGFloat,
                      let maximumPossibleForce = touch["maximumPossibleForce"] as? CGFloat,
                      let displayServer = DisplayServerAppleEmbeddedBridge.getSingleton() else { continue }
                DisplayServerAppleEmbeddedBridge.touchDrag(displayServer, idx: Int32(touchId), prevX: Int32(prevLocation.x  * contentsScale), prevY: Int32(prevLocation.y  * contentsScale), x: Int32(location.x * contentsScale), y: Int32(location.y * contentsScale), pressure: Double(force) / Double(maximumPossibleForce), tilt: Vector2(x: Float(azim.dx) * Float(cos(alt)), y: Float(azim.dy) * cos(Float(alt))), window: windowId)
            }
        }()
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let app, let renderingLayer, app.instance != nil else { return }
        let contentsScale = renderingLayer.contentsScale
        
        var touchData: [[String : Any]] = []
        for touch in touches {
            let touchId = app.getTouchId(touch: touch)
            if touchId == -1 {
                continue
            }
            var location = touch.location(in: self)
            app.removeTouchId(id: touchId)
            location.x -= renderingLayer.frame.origin.x
            location.y -= renderingLayer.frame.origin.y
            touchData.append([ "touchId": touchId, "location": location ])
        }
        
        {
            let windowId = Int32(DisplayServer.mainWindowId)
            for touch in touchData {
                guard let touchId = touch["touchId"] as? Int,
                      let location = touch["location"] as? CGPoint,
                      let displayServer = DisplayServerAppleEmbeddedBridge.getSingleton() else { continue }
                DisplayServerAppleEmbeddedBridge.touchPress(
                    displayServer,
                    idx: Int32(touchId),
                    x: Int32(location.x * contentsScale),
                    y: Int32(location.y * contentsScale),
                    pressed: false,
                    doubleClick: false,
                    window: windowId
                )
            }
        }()
    }
    
    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let app, app.instance != nil else { return }
        var touchData: [[String : Any]] = []
        for touch in touches {
            let touchId = app.getTouchId(touch: touch)
            if touchId == -1 {
                continue
            }
            app.removeTouchId(id: touchId)
            touchData.append([ "touchId": touchId ])
        }
        
        {
            let windowId = Int32(DisplayServer.mainWindowId)
            for touch in touchData {
                guard let touchId = touch["touchId"] as? Int,
                      let displayServer = DisplayServerAppleEmbeddedBridge.getSingleton() else { continue }
                
                DisplayServerAppleEmbeddedBridge.touchesCanceled(displayServer, idx: Int32(touchId), window: windowId)
            }
        }()
    }
    
    public override func removeFromSuperview() {
        unregisterCallbacks()
        super.removeFromSuperview()
    }
    
    public override func didMoveToSuperview() {
        if superview == nil {
            return
        }
        if renderingLayer == nil {
            commonInit()
        }
        startGodotInstance()
    }

    @objc
    func iterate(_ link: CADisplayLink) {
        guard let app, !app.isPaused, app.isDrawing else { return }
        app.performEngineCall {
            guard let instance = app.instance, instance.isStarted() else { return }
            let layer = renderingLayer
            app.runFrame(link, beginRendering: {
                if let layer {
                    libgodot.libgodot_ios_start_rendering_layer(Unmanaged.passUnretained(layer).toOpaque())
                }
            }, iteration: {
                _ = instance.iteration()
            }, endRendering: {
                if let layer {
                    libgodot.libgodot_ios_stop_rendering_layer(Unmanaged.passUnretained(layer).toOpaque())
                }
            }, bridge: app.pollBridgeAndReadiness)
        }
    }
}

private extension UIGodotAppView {
    func emitDisplayServerNotEmbeddedWarning(context: String) {
        guard !didEmitDisplayServerNotEmbeddedWarning else { return }
        didEmitDisplayServerNotEmbeddedWarning = true
        let detail = "DisplayServer.shared is not DisplayServerAppleEmbedded (\(context))"
        Logger.App.error("\(detail, privacy: .public)")
        app?.emitRuntimeEvent(
            .warning(
                GodotWarningEvent(
                    code: .displayServerNotEmbedded,
                    detail: detail
                )
            )
        )
    }

    func syncCallbackRegistration() {
        guard let app else { return }

        if callbackApp !== app {
            unregisterCallbacks()
            callbackApp = app
        }

        if callbackToken == nil {
            let token = app.registerViewCallbacks(
                handle: GodotAppViewHandle(app: app),
                onReady: { [weak self] handle in
                    self?.onReady?(handle)
                },
                onMessage: { [weak self] message in
                    self?.onMessage?(message)
                },
                onDetach: { [weak self] in
                    self?.detachFromEngine()
                }
            )
            callbackToken = token
        }
    }

    func unregisterCallbacks() {
        callbackApp?.removePendingView(self)
        callbackApp?.unregisterViewCallbacks(id: callbackToken)
        detachFromEngine()
    }

    func detachFromEngine() {
        displayLink?.invalidate()
        displayLink = nil
        embedded = nil
        didEmitDisplayServerNotEmbeddedWarning = false
        callbackToken = nil
        callbackApp = nil
    }
}
#endif
