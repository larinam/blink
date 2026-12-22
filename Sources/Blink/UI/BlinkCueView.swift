import AppKit
import QuartzCore
import SwiftUI

enum BlinkCueTiming {
    static let duration = 3.0
    static let fadeIn = 0.22
    static let fadeOut = 0.28
    static let fadeOutStart = duration - fadeOut
}

/// One eyelid keyframe: the openness (1 open, 0 closed) reached at the end of `duration`.
struct EyelidStep: Equatable {
    var openness: Double
    var duration: TimeInterval
}

/// A once-a-minute cue that never changes stops being seen. Each variant pairs its wording
/// with a matching eye motion and tint, so the cue differs in what it asks, not just how it looks.
/// Every motion starts and ends open and finishes before the fade, keeping one 3-second cue.
enum BlinkCueVariant: CaseIterable {
    case fully, twoSlow, closeBriefly, soft

    var title: String {
        switch self {
        case .fully: "Blink fully"
        case .twoSlow: "Two slow blinks"
        case .closeBriefly: "Close your eyes"
        case .soft: "Blink softly"
        }
    }

    var detail: String {
        switch self {
        case .fully: "and deliberately."
        case .twoSlow: "all the way closed."
        case .closeBriefly: "for a moment."
        case .soft: "and relax your face."
        }
    }

    var steps: [EyelidStep] {
        // The leading open step is the settle before the first close.
        switch self {
        case .fully:
            [.init(openness: 1, duration: 0.45), .init(openness: 0, duration: 0.18),
             .init(openness: 0, duration: 0.12), .init(openness: 1, duration: 0.28)]
        case .twoSlow:
            [.init(openness: 1, duration: 0.45), .init(openness: 0, duration: 0.24),
             .init(openness: 0, duration: 0.14), .init(openness: 1, duration: 0.32),
             .init(openness: 1, duration: 0.22), .init(openness: 0, duration: 0.24),
             .init(openness: 0, duration: 0.14), .init(openness: 1, duration: 0.32)]
        case .closeBriefly:
            [.init(openness: 1, duration: 0.45), .init(openness: 0, duration: 0.30),
             .init(openness: 0, duration: 0.70), .init(openness: 1, duration: 0.40)]
        case .soft:
            [.init(openness: 1, duration: 0.45), .init(openness: 0, duration: 0.26),
             .init(openness: 0, duration: 0.10), .init(openness: 1, duration: 0.38)]
        }
    }

    var tint: Color {
        switch self {
        case .fully: BlinkStyle.accent
        case .twoSlow: BlinkStyle.adaptive(light: (0.07, 0.36, 0.44), dark: (0.53, 0.80, 0.86))
        case .closeBriefly: BlinkStyle.adaptive(light: (0.29, 0.30, 0.62), dark: (0.69, 0.71, 0.96))
        case .soft: BlinkStyle.adaptive(light: (0.58, 0.31, 0.08), dark: (0.96, 0.73, 0.50))
        }
    }
}

/// Hands out variants in shuffled rounds: each variant once per round and never the same one
/// twice in a row, including across a round boundary.
struct BlinkCueSequence {
    private var pending: [BlinkCueVariant] = []
    private var last: BlinkCueVariant?
    private let shuffle: (inout [BlinkCueVariant]) -> Void

    init(shuffle: @escaping (inout [BlinkCueVariant]) -> Void = { $0.shuffle() }) {
        self.shuffle = shuffle
    }

    mutating func next() -> BlinkCueVariant {
        if pending.isEmpty {
            var round = BlinkCueVariant.allCases
            shuffle(&round)
            // Variants are taken from the end.
            if round.count > 1, round.last == last { round.swapAt(0, round.count - 1) }
            pending = round
        }
        let variant = pending.removeLast()
        last = variant
        return variant
    }
}

struct BlinkCueView: View {
    static let size = CGSize(width: 232, height: 64)
    static let insets = EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
    var variant: BlinkCueVariant
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        BlinkCueCard(variant: variant, reduceMotion: reduceMotion, contrast: contrast)
    }
}

/// The presentation accepts appearance inputs so native renders can also inspect
/// Increased Contrast without changing the user's system accessibility settings.
struct BlinkCueCard: View {
    var variant: BlinkCueVariant
    var reduceMotion: Bool
    var contrast: ColorSchemeContrast

    var body: some View {
        BlinkCueLabel(variant: variant, reduceMotion: reduceMotion, contrast: contrast)
            .padding(BlinkCueView.insets)
            .frame(width: BlinkCueView.size.width, height: BlinkCueView.size.height, alignment: .leading)
            .background(BlinkStyle.canvas, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color.primary.opacity(contrast == .increased ? 1 : 0.06)))
            .accessibilityElement(children: .combine)
    }
}

/// The eye and instruction at their natural size; the card's fixed frame must contain it.
struct BlinkCueLabel: View {
    var variant: BlinkCueVariant
    var reduceMotion: Bool
    var contrast: ColorSchemeContrast

    var body: some View {
        HStack(spacing: 12) {
            AnimatedBlinkEye(reduceMotion: reduceMotion, steps: variant.steps,
                             color: contrast == .increased ? .primary : variant.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(variant.title)
                    .font(.title2.weight(.semibold))
                Text(variant.detail)
                    .font(.body)
            }
            // Both lines are essential parts of the same instruction.
            .foregroundStyle(Color.primary)
            .fixedSize()
        }
    }
}

/// The render server interpolates the eyelid between keyframes, so a cue does not re-evaluate
/// SwiftUI for every frame.
struct AnimatedBlinkEye: NSViewRepresentable {
    var reduceMotion: Bool
    var steps: [EyelidStep] = BlinkCueVariant.fully.steps
    var color: Color

    func makeNSView(context: Context) -> BlinkEyeView {
        BlinkEyeView(steps: reduceMotion ? [] : steps)
    }

    func updateNSView(_ view: BlinkEyeView, context: Context) {
        view.setColor(color.resolve(in: context.environment).cgColor)
        // Enabling Reduce Motion stops the blink immediately. Toggling back does not
        // resume a partly completed blink; the next cue has a new view and can animate.
        if reduceMotion { view.stopBlinking() }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: BlinkEyeView, context: Context) -> CGSize? {
        BlinkEyeView.size
    }
}

/// An eyelid outline whose aperture clips a round pupil. It rests open and blinks once, when
/// it first enters a window.
final class BlinkEyeView: NSView {
    static let size = CGSize(width: 38, height: 28)
    private let lid = CAShapeLayer()
    private let pupil = CAShapeLayer()
    private let aperture = CAShapeLayer()
    private var pendingSteps: [EyelidStep]

    init(steps: [EyelidStep]) {
        pendingSteps = steps
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        wantsLayer = true
        for shape in [lid, pupil, aperture] { shape.frame = bounds }
        lid.path = Self.eyelid(openness: 1)
        lid.fillColor = nil
        lid.lineWidth = 2.2
        lid.lineCap = .round
        lid.lineJoin = .round
        pupil.path = CGPath(ellipseIn: CGRect(x: bounds.midX - 5.5, y: bounds.midY - 5.5, width: 11, height: 11),
                            transform: nil)
        aperture.path = Self.eyelid(openness: 1)
        pupil.mask = aperture
        layer?.addSublayer(pupil)
        layer?.addSublayer(lid)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var intrinsicContentSize: NSSize { Self.size }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !pendingSteps.isEmpty else { return }
        let blink = Self.animation(for: pendingSteps)
        pendingSteps = []
        lid.add(blink, forKey: Self.blinkKey)
        aperture.add(blink, forKey: Self.blinkKey)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        guard let scale = window?.backingScaleFactor else { return }
        // Shape layers rasterize at their own scale; AppKit only updates the view's layer.
        for shape in [lid, pupil, aperture] { shape.contentsScale = scale }
    }

    func setColor(_ color: CGColor) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lid.strokeColor = color
        pupil.fillColor = color
        CATransaction.commit()
    }

    /// The layers' own paths stay open, so removing the animation shows an open eye.
    func stopBlinking() {
        pendingSteps = []
        lid.removeAnimation(forKey: Self.blinkKey)
        aperture.removeAnimation(forKey: Self.blinkKey)
    }

    private static let blinkKey = "blink"

    private static func animation(for steps: [EyelidStep]) -> CAKeyframeAnimation {
        let duration = steps.map(\.duration).reduce(0, +)
        var elapsed = 0.0
        let animation = CAKeyframeAnimation(keyPath: #keyPath(CAShapeLayer.path))
        animation.duration = duration
        animation.values = [eyelid(openness: 1)] + steps.map { eyelid(openness: $0.openness) }
        animation.keyTimes = [0] + steps.map { step in
            elapsed += step.duration
            return NSNumber(value: min(1, elapsed / duration))
        }
        animation.timingFunctions = steps.map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
        return animation
    }

    /// Every openness uses the same path elements, which is what lets one interpolate to another.
    private static func eyelid(openness: Double) -> CGPath {
        let rect = CGRect(origin: .zero, size: size)
        let left = CGPoint(x: rect.minX + 1, y: rect.midY)
        let right = CGPoint(x: rect.maxX - 1, y: rect.midY)
        let height = rect.height * 0.78 * min(1, max(0, openness))
        let path = CGMutablePath()
        path.move(to: left)
        path.addQuadCurve(to: right, control: CGPoint(x: rect.midX, y: rect.midY - height))
        path.addQuadCurve(to: left, control: CGPoint(x: rect.midX, y: rect.midY + height))
        path.closeSubpath()
        return path
    }
}
