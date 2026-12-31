import SwiftUI
import AppKit

/// Animations that run while a model works. They are handed to Core Animation once and the system plays them, so the
/// app does no work per frame: a `TimelineView` redrawing 12 times a second kept a whole CPU core busy.
class SystemAnimationView: NSView {
    var reduceMotion = false {
        didSet { if reduceMotion != oldValue { restart() } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        restart()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyColors()
    }

    private func restart() {
        stop()
        applyColors()
        if window != nil, !reduceMotion { start() }
    }

    private func applyColors() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance { recolor() }
        CATransaction.commit()
    }

    func recolor() {}
    func start() {}
    func stop() {}
}

// MARK: - Four-dot spinner

struct FourDotSpinner: NSViewRepresentable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> FourDotSpinnerView { FourDotSpinnerView() }
    func updateNSView(_ view: FourDotSpinnerView, context: Context) { view.reduceMotion = reduceMotion }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FourDotSpinnerView, context: Context) -> CGSize? {
        CGSize(width: FourDotSpinnerView.side, height: FourDotSpinnerView.side)
    }
}

final class FourDotSpinnerView: SystemAnimationView {
    static let side: CGFloat = 10.5
    private static let step = 0.16
    /// Clockwise from the top left.
    private let dots = (0..<4).map { _ in CALayer() }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let far: CGFloat = 6.5
        for (dot, origin) in zip(dots, [CGPoint(x: 0, y: 0), CGPoint(x: far, y: 0), CGPoint(x: far, y: far), CGPoint(x: 0, y: far)]) {
            dot.frame = CGRect(origin: origin, size: CGSize(width: 4, height: 4))
            dot.cornerRadius = 2
            dot.opacity = 0.6
            layer?.addSublayer(dot)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func recolor() {
        let color = NSColor(DMTheme.textPrimary).cgColor
        dots.forEach { $0.backgroundColor = color }
    }

    override func start() {
        for (index, dot) in dots.enumerated() {
            let pulse = CAKeyframeAnimation(keyPath: "opacity")
            // Lit on its turn, half lit on the next one.
            pulse.values = (0..<4).map { [1.0, 0.6, 0.28, 0.28][($0 - index + 4) % 4] }
            pulse.keyTimes = [0, 0.25, 0.5, 0.75, 1]
            pulse.calculationMode = .discrete
            pulse.duration = Self.step * 4
            pulse.repeatCount = .infinity
            pulse.isRemovedOnCompletion = false
            dot.add(pulse, forKey: "pulse")
        }
    }

    override func stop() { dots.forEach { $0.removeAllAnimations() } }
}

// MARK: - Dot wave

/// Matrix of dots with a diagonal wave of light, shown while an image is being created.
struct DotWave: NSViewRepresentable {
    let side: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> DotWaveView { DotWaveView(side: side) }
    func updateNSView(_ view: DotWaveView, context: Context) { view.reduceMotion = reduceMotion }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: DotWaveView, context: Context) -> CGSize? {
        CGSize(width: side, height: side)
    }
}

final class DotWaveView: SystemAnimationView {
    /// How far the wave moves, on each axis, before it repeats.
    private static let travel: CGFloat = 105
    private let dim = CAShapeLayer()
    private let bright = CAShapeLayer()
    private let wave = CAGradientLayer()

    init(side: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        dim.path = Self.dots(side: side, radius: 0.95)
        dim.opacity = 0.2
        bright.path = Self.dots(side: side, radius: 1.9)
        bright.opacity = 0.66
        for dots in [dim, bright] {
            dots.frame = bounds
            layer?.addSublayer(dots)
        }

        // Whole periods across the diagonal, with one spare so the card stays covered while the wave moves.
        let periods = Int((side / Self.travel).rounded(.up)) + 1
        let length = CGFloat(periods) * Self.travel
        let samples = periods * 8
        wave.frame = CGRect(x: -Self.travel, y: -Self.travel, width: length, height: length)
        wave.startPoint = CGPoint(x: 0, y: 0)
        wave.endPoint = CGPoint(x: 1, y: 1)
        wave.locations = (0...samples).map { NSNumber(value: Double($0) / Double(samples)) }
        wave.colors = (0...samples).map { sample in
            CGColor(gray: 1, alpha: 0.5 - 0.5 * cos(Double(sample) / 8 * 2 * .pi))
        }
        bright.mask = wave
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func recolor() {
        let color = NSColor(DMTheme.textSecondary).cgColor
        for dots in [dim, bright] {
            dots.fillColor = color
            // Kept as a picture, so the dots are not drawn again on every frame.
            dots.shouldRasterize = dots === dim
            dots.rasterizationScale = window?.backingScaleFactor ?? 2
        }
    }

    override func start() {
        let move = CABasicAnimation(keyPath: "transform.translation")
        move.fromValue = CGSize.zero
        move.toValue = CGSize(width: Self.travel, height: Self.travel)
        move.duration = 2.9
        move.repeatCount = .infinity
        move.isRemovedOnCompletion = false
        // A slow wave looks the same at a low rate, and leaves the GPU to the image.
        move.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 24, preferred: 15)
        wave.add(move, forKey: "move")
    }

    override func stop() { wave.removeAllAnimations() }

    private static func dots(side: CGFloat, radius: CGFloat) -> CGPath {
        let count = 22
        let padding: CGFloat = 14
        let step = (side - padding * 2) / CGFloat(count - 1)
        let center = Double(count - 1) / 2
        let path = CGMutablePath()
        for row in 0..<count {
            for column in 0..<count {
                // Rounded corners.
                let dx = max(0, abs(Double(column) - center) - (center - 2.2))
                let dy = max(0, abs(Double(row) - center) - (center - 2.2))
                if (dx * dx + dy * dy).squareRoot() > 2.2 { continue }
                let x = padding + CGFloat(column) * step
                let y = padding + CGFloat(row) * step
                path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
            }
        }
        return path
    }
}
