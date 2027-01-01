import XCTest
import SwiftUI
import Metal
import QuartzCore
@testable import DarkMatter

/// The animations shown while a model works are played by the system, not redrawn by the app.
final class SystemAnimationTests: XCTestCase {
    @MainActor
    private func host(_ view: NSView, _ appearance: NSAppearance.Name = .darkAqua) -> NSWindow {
        let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = view
        return window
    }

    @MainActor
    private func animated(_ layer: CALayer?) -> Int {
        guard let layer else { return 0 }
        let own = (layer.animationKeys() ?? []).isEmpty ? 0 : 1
        return own + animated(layer.mask) + (layer.sublayers ?? []).reduce(0) { $0 + animated($1) }
    }

    @MainActor
    func testAnimationsRunOnlyWithMotionAllowed() {
        // The result must not depend on how hot this Mac is.
        EnergyMonitor.shared.update(EnergyConditions())
        defer { EnergyMonitor.shared.update(.current) }
        let spinner = FourDotSpinnerView(frame: NSRect(x: 0, y: 0, width: 10.5, height: 10.5))
        let wave = DotWaveView(side: 290)
        let glow = UnderglowView()
        glow.frame = NSRect(x: 0, y: 0, width: 760, height: 220)
        glow.layoutSubtreeIfNeeded()
        for (view, expected) in [(spinner as SystemAnimationView, 4), (wave, 1), (glow, 2)] {
            XCTAssertEqual(animated(view.layer), 0, "Nothing moves before it is on screen")
            let window = host(view)
            XCTAssertEqual(animated(view.layer), expected)
            view.reduceMotion = true
            XCTAssertEqual(animated(view.layer), 0)
            view.reduceMotion = false
            XCTAssertEqual(animated(view.layer), expected)
            window.contentView = nil
            XCTAssertEqual(animated(view.layer), 0, "Nothing keeps moving off screen")
        }
    }

    /// Faint and still at rest, breathing while the model thinks, even while it answers.
    @MainActor
    func testTheLightFollowsTheModel() {
        EnergyMonitor.shared.update(EnergyConditions())
        defer { EnergyMonitor.shared.update(.current) }
        let light = UnderglowView()
        light.frame = NSRect(x: 0, y: 0, width: 760, height: 220)
        light.layoutSubtreeIfNeeded()
        let window = host(light)
        defer { window.contentView = nil }
        func breathes() -> Bool { light.layer?.sublayers?.first?.animation(forKey: "breath") != nil }
        XCTAssertFalse(breathes())
        XCTAssertEqual(UnderglowMood.resting.speed, 0)
        light.mood = .thinking
        XCTAssertTrue(breathes())
        light.mood = .answering
        XCTAssertFalse(breathes())
        XCTAssertGreaterThan(light.strength, UnderglowMood.resting.level)
        light.mood = .resting
        XCTAssertEqual(light.strength, UnderglowMood.resting.level)
        // Without movement, its strength still tells the difference.
        light.reduceMotion = true
        light.mood = .thinking
        XCTAssertFalse(breathes())
        XCTAssertGreaterThan(light.strength, UnderglowMood.answering.level)
    }

    /// Set DM_RENDER_DIR to look at the wave and the spinner at two moments.
    @MainActor
    func testRenderAnimations() throws {
        guard let folder = ProcessInfo.processInfo.environment["DM_RENDER_DIR"] else { throw XCTSkip("Set DM_RENDER_DIR") }
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        for appearance in [NSAppearance.Name.darkAqua, .aqua] {
            let name = appearance == .aqua ? "light" : "dark"
            for (label, view, scale) in [("wave", DotWaveView(side: 290) as NSView, 2.0),
                                         ("spinner", FourDotSpinnerView(frame: NSRect(x: 0, y: 0, width: 10.5, height: 10.5)), 12.0)] {
                let window = host(view, appearance)
                let layer = try XCTUnwrap(view.layer)
                let side = Int(view.bounds.width * scale)
                window.contentView = nil
                (view as? SystemAnimationView)?.start()
                let root = CALayer()
                root.frame = CGRect(x: 0, y: 0, width: side, height: side)
                root.backgroundColor = appearance == .aqua ? .white : CGColor(gray: 0.05, alpha: 1)
                layer.anchorPoint = .zero
                layer.position = .zero
                layer.transform = CATransform3DMakeScale(scale, scale, 1)
                root.addSublayer(layer)
                let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: side, height: side, mipmapped: false)
                descriptor.usage = [.renderTarget, .shaderRead]
                descriptor.storageMode = .shared
                let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
                let renderer = CARenderer(mtlTexture: texture, options: nil)
                renderer.layer = root
                renderer.bounds = root.bounds
                CATransaction.flush()
                let begin = CACurrentMediaTime()
                for (shot, offset) in [0.05, label == "wave" ? 1.0 : 0.21].enumerated() {
                    renderer.beginFrame(atTime: begin + offset, timeStamp: nil)
                    renderer.addUpdate(renderer.bounds)
                    renderer.render()
                    renderer.endFrame()
                    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                    var bytes = [UInt8](repeating: 0, count: side * side * 4)
                    texture.getBytes(&bytes, bytesPerRow: side * 4, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
                    let context = CGContext(data: &bytes, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                            space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
                    let image = try XCTUnwrap(context?.makeImage())
                    let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                    try png.write(to: URL(fileURLWithPath: "\(folder)/\(label)-\(name)-\(shot + 1).png"))
                }
            }
        }
    }
}
