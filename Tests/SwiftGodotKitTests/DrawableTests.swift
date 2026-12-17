import UIKit
import Testing
@testable import SwiftGodotKit

@MainActor
struct DrawableTests {
    @Test func keepTheLastFractionalPointInsideWithoutClippingOutsideDrags() {
        let geometry = DrawableGeometry(bounds: CGRect(x: 5, y: 7, width: 393, height: 817), scale: 1.5)
        #expect(geometry.size.x == 589)
        #expect(geometry.size.y == 1225)
        let last = geometry.pixel(CGPoint(x: 397.99, y: 823.99))
        #expect(last.x == 588 && last.y == 1224)
        let outside = geometry.pixel(CGPoint(x: 3, y: 830))
        #expect(outside.x == -3 && outside.y == 1234)
    }

    @Test func rejectInvalidOrSubpixelDimensionsBeforeIntegerConversion() {
        for side: CGFloat in [0, -1, 0.1, 0.75, .nan, .infinity, .greatestFiniteMagnitude] {
            for size in [CGSize(width: side, height: 700), CGSize(width: 350, height: side)] {
                let geometry = DrawableGeometry(bounds: CGRect(origin: .zero, size: size), scale: 2)
                #expect(geometry.size.x == 0 && geometry.size.y == 0)
            }
        }
    }

    #if targetEnvironment(simulator)
    @Test func retainTheLastDrawableUntilTheNextUsableLayout() throws {
        let app = GodotApp(packFile: "unused.pck")
        let view = UIGodotAppView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        view.app = app
        view.startGodotInstance()
        defer { app.stop() }
        let layer = try #require(view.renderingLayer)
        view.layoutSubviews()
        let original = layer.frame
        view.bounds = .zero
        view.layoutSubviews()
        #expect(layer.frame == original && !original.isEmpty)
        view.bounds = CGRect(x: 0, y: 0, width: 240, height: 480)
        view.layoutSubviews()
        #expect(layer.frame == view.bounds)
    }

    @Test(arguments: [1.0, 0.5, 0.25])
    func layoutAndInputShareTheSameSurface(multiplier: Double) throws {
        let app = GodotApp(packFile: "unused.pck")
        app.simulatorRenderScale = multiplier
        let view = UIGodotAppView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        view.app = app
        view.contentScaleFactor = 3
        view.startGodotInstance()
        defer { app.stop() }
        let layer = try #require(view.renderingLayer)
        for scale: CGFloat in [3, 2] {
            view.contentScaleFactor = scale
            for width in [320, 240, 160] {
                view.bounds = CGRect(x: 3, y: 7, width: width, height: width * 2)
                view.setNeedsLayout()
                view.layoutIfNeeded()
                let expectedScale = scale * CGFloat(multiplier)
                let extent = Int32(CGFloat(width) * expectedScale)
                #expect(layer.contentsScale == expectedScale)
                #expect(layer.frame == view.bounds)
                #expect(view.drawable.size.x == extent && view.drawable.size.y == 2 * extent)
                let start = view.drawable.pixel(view.bounds.origin)
                let center = view.drawable.pixel(CGPoint(x: view.bounds.midX, y: view.bounds.midY))
                let end = view.drawable.pixel(CGPoint(x: view.bounds.maxX - 0.1, y: view.bounds.maxY - 0.1))
                #expect(start.x == 0 && start.y == 0)
                #expect(center.x == extent / 2 && center.y == extent)
                #expect(end.x == extent - 1 && end.y == 2 * extent - 1)
            }
        }
    }
    #endif
}
