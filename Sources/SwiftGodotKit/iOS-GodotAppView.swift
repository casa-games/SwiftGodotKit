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
        if uiView.contentScaleFactor != context.environment.displayScale {
            uiView.contentScaleFactor = context.environment.displayScale
            uiView.setNeedsLayout()
        }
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

/// The rendering layer and UIKit use points. Godot's window and input use pixels.
/// Preserve out-of-bounds drags, but keep the last fractional in-bounds point
/// inside the integer viewport even when the drawable scale is fractional.
struct DrawableGeometry {
    let bounds: CGRect
    let scale: CGFloat

    // A view can briefly lose its bounds while attaching or moving. Passing
    // a zero-sized window to canvas stretch can produce a nonfinite viewport.
    var size: Vector2i {
        let width = bounds.size.width * scale
        let height = bounds.size.height * scale
        let range = CGFloat(1)...CGFloat(Int32.max)
        // The embedded server also reads integer points from CALayer.
        guard bounds.origin.x.isFinite, bounds.origin.y.isFinite, scale > 0,
              bounds.size.width >= 1, bounds.size.height >= 1,
              range.contains(width), range.contains(height) else { return .zero }
        return Vector2i(x: Int32(width), y: Int32(height))
    }

    func pixel(_ point: CGPoint) -> Vector2i {
        var x = Int32((point.x - bounds.minX) * scale)
        var y = Int32((point.y - bounds.minY) * scale)
        if point.x < bounds.maxX, size.x > 0 { x = min(x, size.x - 1) }
        if point.y < bounds.maxY, size.y > 0 { y = min(y, size.y - 1) }
        return Vector2i(x: x, y: y)
    }
}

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

    var drawable: DrawableGeometry {
        DrawableGeometry(bounds: bounds, scale: renderingLayer?.contentsScale ?? drawableScale)
    }

    func resizeWindow() {
        guard app?.instance != nil, let embedded else { return }
        let pixels = drawable.size
        guard pixels.x > 0, pixels.y > 0 else { return }
        DisplayServerAppleEmbeddedBridge.resizeWindow(
            embedded,
            size: pixels,
            id: Int32(DisplayServer.mainWindowId)
        )
    }

    public override func layoutSubviews() {
        defer { super.layoutSubviews() }
        let target = DrawableGeometry(bounds: bounds, scale: drawableScale)
        guard target.size.x > 0 else { return }
        if let renderingLayer {
            if renderingLayer.contentsScale != drawableScale {
                renderingLayer.contentsScale = drawableScale
            }
            renderingLayer.frame = bounds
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
        forward(touches, phase: .began)
    }

    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        forward(touches, phase: .moved)
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        forward(touches, phase: .ended)
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        forward(touches, phase: .cancelled)
    }

    private func forward(_ touches: Set<UITouch>, phase: UITouch.Phase) {
        guard let app, app.instance != nil, renderingLayer != nil else { return }
        app.performEngineCall {
            guard let display = DisplayServerAppleEmbeddedBridge.getSingleton() else { return }
            let window = Int32(DisplayServer.mainWindowId)
            let geometry = drawable
            for touch in touches {
                let point = touch.location(in: self)
                if phase == .began && !geometry.bounds.contains(point) { continue }

                // Only a press allocates a contact. Ignore moves and releases
                // belonging to a rejected or already cancelled contact.
                let id = phase == .began ? app.getTouchId(touch: touch) : (app.touches.firstIndex(of: touch) ?? -1)
                guard id >= 0 else { continue }
                if phase == .ended || phase == .cancelled { app.removeTouchId(id: id) }

                let index = Int32(id)
                switch phase {
                case .began, .ended:
                    let location = geometry.pixel(point)
                    DisplayServerAppleEmbeddedBridge.touchPress(
                        display, idx: index, x: location.x, y: location.y,
                        pressed: phase == .began, doubleClick: phase == .began && touch.tapCount > 1,
                        window: window
                    )
                case .moved:
                    let location = geometry.pixel(point)
                    let previous = geometry.pixel(touch.previousLocation(in: self))
                    let direction = touch.azimuthUnitVector(in: self)
                    let tilt = Float(cos(touch.altitudeAngle))
                    let maximum = touch.maximumPossibleForce
                    DisplayServerAppleEmbeddedBridge.touchDrag(
                        display, idx: index, prevX: previous.x, prevY: previous.y,
                        x: location.x, y: location.y,
                        pressure: maximum > 0 ? Double(touch.force / maximum) : 0,
                        tilt: Vector2(x: Float(direction.dx) * tilt, y: Float(direction.dy) * tilt),
                        window: window
                    )
                case .cancelled:
                    DisplayServerAppleEmbeddedBridge.touchesCanceled(display, idx: index, window: window)
                default:
                    break
                }
            }
        }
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
