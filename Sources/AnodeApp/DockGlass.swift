import AppKit

/// The Dock replica's shelf material, tuned to the real Dock's Liquid Glass (measured on macOS 27.3, dark appearance, against
/// black, white, magenta, a checkerboard and gray ramps; docs/dock-replica-metrics.md "Glass"):
/// - the backdrop is not blurred at all (the system's own glass blurs it by 5);
/// - the face maps black to about 5 % and white to about 75 % of the range with a soft top (face matrix black 0.055, white 0.88,
///   max luma 0.765) and a saturation of 1.2, which reproduces the measured gray ramp within a few levels;
/// - the refraction at the rim is the system's own.
/// The look is set through the glass layer's own filter inputs, which are not public: when a build of macOS lacks them nothing is
/// changed and the shelf is the system's regular glass.
@available(macOS 26, *)
final class DockGlassView: NSGlassEffectView, DockGlassRimHost {
    /// Which of the Dock's two glass surfaces this is: the shelf, or the hover label's capsule (lighter at the dark end: the
    /// real label's flat middle reads 41, 68, 105, 145, 173 and 191 over backdrops of 0, 30, 81, 146, 202 and 255; the shelf 13 and 190).
    enum Look {
        case shelf, label
        var inputs: [(String, Double)] {
            switch self {
            case .shelf:
                return [("inputBlurRadius", 0), ("inputFaceColorMatrixBlack", 0.055), ("inputFaceColorMatrixWhite", 0.88),
                        ("inputFaceColorMatrixMaxLuma", 0.765), ("inputFaceColorMatrixMaxLumaSDR", 0.765),
                        ("inputFaceColorMatrixSaturation", 1.2)]
            case .label:
                return [("inputBlurRadius", 0), ("inputFaceColorMatrixBlack", 0.125), ("inputFaceColorMatrixWhite", 1.04),
                        ("inputFaceColorMatrixMaxLuma", 0.675), ("inputFaceColorMatrixMaxLumaSDR", 0.675),
                        ("inputFaceColorMatrixSaturation", 1.2)]
            }
        }
        var defaultsKey: String { self == .shelf ? "dockGlassTuning" : "dockLabelGlassTuning" }
    }

    private let look: Look

    init(look: Look = .shelf) {
        self.look = look
        super.init(frame: .zero)
        style = .regular
    }

    /// The glass takes the shape of `path` (in the view's own coordinates) instead of a rounded rectangle.
    func setShape(_ path: CGPath) {
        let selector = NSSelectorFromString("_setPath:")
        if responds(to: selector) { perform(selector, with: path) }
    }

    /// Applies the look now rather than at the next check: the system restores its own values whenever it rebuilds the glass
    /// layers, which it does as a window comes back (the slide-in), and until then the shelf would show as plain frosted glass.
    func retune() { tuneNow() }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        tuneSoon()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        tuneSoon()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        tuneSoon()
    }

    private var timer: Timer?

    /// The system builds the glass layers lazily and rebuilds them on some changes (a window shown again, a resize), restoring its
    /// own values, so the look is checked every half second while the view is in a window and applied again when it was reset.
    /// A check is a walk over a handful of layers and changes nothing once the filter already carries the look.
    private func tuneSoon() {
        guard timer == nil, window != nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tuneNow() }
        timer?.tolerance = 0.25
        tuneNow()
    }

    private func tuneNow() {
        guard window != nil, let layer = layer else { timer?.invalidate(); timer = nil; return }
        // Measured in the dark appearance only; the light one keeps the system's own look.
        guard effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua else { return }
        let count = Self.tune(layer, look: look)
        if count > 0 { FeatureLog.append("run.log", "dock glass: tuned \(count) glass filter(s)") }
    }

    /// Returns how many glass filters were changed.
    @discardableResult
    private static func tune(_ layer: CALayer, look: Look) -> Int {
        var changed = 0
        if let filters = layer.filters, let index = filters.firstIndex(where: { isGlassBackground($0) }),
           let old = filters[index] as? NSObject, !alreadyTuned(old, look: look) {
            guard let cls = NSClassFromString("CAFilter") as? NSObject.Type,
                  let fresh = cls.perform(NSSelectorFromString("filterWithType:"), with: "glassBackground")?
                      .takeUnretainedValue() as? NSObject else { return 0 }
            for key in (old.value(forKey: "inputKeys") as? [String]) ?? [] {
                if let value = old.value(forKey: key) { fresh.setValue(value, forKey: key) }
            }
            for (key, value) in values(look) { fresh.setValue(value, forKey: key) }
            var copy = filters
            copy[index] = fresh
            layer.filters = copy
            changed += 1
        }
        for sub in layer.sublayers ?? [] { changed += tune(sub, look: look) }
        return changed
    }

    private static func isGlassBackground(_ filter: Any) -> Bool {
        ((filter as? NSObject)?.value(forKey: "type") as? String) == "glassBackground"
    }

    private static func alreadyTuned(_ filter: NSObject, look: Look) -> Bool {
        values(look).allSatisfy { key, value in
            guard let now = (filter.value(forKey: key) as? NSNumber)?.doubleValue else { return false }
            return abs(now - value) < 1e-6
        }
    }

    /// The tuned inputs, with any a measuring session sets in the `dockGlassTuning` default (input name without the `input`
    /// prefix, number) laid over them: lets the look be adjusted against the real Dock without a rebuild.
    private static func values(_ look: Look) -> [(String, Double)] {
        var out = look.inputs
        CFPreferencesAppSynchronize("dev.anode.app" as CFString)
        let extra = CFPreferencesCopyAppValue(look.defaultsKey as CFString, "dev.anode.app" as CFString) as? [String: Any] ?? [:]
        for (key, value) in extra {
            guard let number = (value as? NSNumber)?.doubleValue else { continue }
            let full = "input" + key
            if let i = out.firstIndex(where: { $0.0 == full }) { out[i].1 = number } else { out.append((full, number)) }
        }
        return out
    }
}

/// Marks the shelf materials that are the tuned glass (the rim is drawn only on those).
protocol DockGlassRimHost {}

/// The glass's bright inner rim, as measured on the real Dock (dark appearance): over black it is 132 at the first pixel, over
/// white 224 (below the white backdrop), and over saturated colours it is the colour made lighter, not whiter (magenta 241 89 249
/// reads 255 111 255 at the rim, where a white overlay gives 243 153 248). That is what a LUMINOSITY blend does: the light is
/// laid over the backdrop's own hue. Seen from the edge it fades inward over about 6 pt (alphas below, each step half a point, 0.52
/// of the strength at the edge, then 0.33, 0.115, 0.09 ... down to nothing). Drawn as stacked rounded borders so the corners
/// follow the shelf's own curve. In the light appearance, which was not measured, a plain white overlay stays.
///
/// Chosen by scoring variants (blend mode, strength, gray level) against captures of the real Dock over black, white, magenta,
/// red, green, blue and orange (sum of channel differences over the first five rows, 1618 for the plain white overlay at 0.88 and
/// 1055 for this one); a plain white layer added under it scored worse.
final class DockGlassRim: NSView {
    static let shelfAlphas: [CGFloat] = [0.52, 0.33, 0.115, 0.09, 0.07, 0.06, 0.045, 0.04, 0.028, 0.02, 0.02, 0.012, 0.005, 0.005]
    /// The hover label's rim: it adds light (a plus-lighter blend) instead of laying a luminosity over the hue, as the label's face
    /// is lighter than that light's gray. Levels measured over the face, over black, gray and white: +12 at the outer pixel
    /// (half covered), +35 at the next, then +9, +6, +5, +4, +3 ... of 255, each pixel half a point.
    static let labelAlphas: [CGFloat] = [12, 35, 9, 6, 5, 4, 3, 3, 2, 2, 1, 1].map { $0 / 255 }
    private let alphas: [CGFloat]
    private let adds: Bool
    private static let step: CGFloat = 0.5
    /// The plain white overlay of the light appearance: the system's own glass already adds a little light at the edge over dark
    /// backdrops, so the measured overlay is taken at 88 %.
    private static let plainStrength: CGFloat = 0.88
    /// The luminosity rim of the dark appearance: the light's own gray level and its strength.
    private static let lumaGray: CGFloat = 0.65
    private static let lumaStrength: CGFloat = 1.4
    private var rings: [CALayer] = []
    var cornerRadius: CGFloat = 0 { didSet { if cornerRadius != oldValue { needsLayout = true } } }

    init(alphas: [CGFloat] = DockGlassRim.shelfAlphas, adds: Bool = false) {
        self.alphas = alphas
        self.adds = adds
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        for _ in alphas {
            let ring = CALayer()
            ring.cornerCurve = .continuous
            ring.borderWidth = Self.step
            layer?.addSublayer(ring)
            rings.append(ring)
        }
        applyLook()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyLook()
    }

    private func applyLook() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, ring) in rings.enumerated() {
            if adds {
                ring.borderColor = NSColor.white.withAlphaComponent(alphas[i]).cgColor
                ring.compositingFilter = "plusL"
            } else if dark {
                ring.borderColor = NSColor(white: Self.lumaGray, alpha: min(1, alphas[i] * Self.lumaStrength)).cgColor
                ring.compositingFilter = "luminosityBlendMode"
            } else {
                ring.borderColor = NSColor.white.withAlphaComponent(alphas[i] * Self.plainStrength).cgColor
                ring.compositingFilter = nil
            }
        }
        CATransaction.commit()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Keeps the light off the round ends of a capsule (the real label's ends carry a dark outline instead): full along the
    /// straight part, gone by `radius` in from each end. Each ring carries its own mask: a mask on this view's own layer would
    /// make it a group, and the rings' blend would then see nothing behind them.
    var endFadeRadius: CGFloat? { didSet { needsLayout = true } }

    private func applyEndFade(to ring: CALayer) {
        guard let radius = endFadeRadius, ring.bounds.width > 0 else { ring.mask = nil; return }
        let fade = (ring.mask as? CAGradientLayer) ?? CAGradientLayer()
        let share = min(0.5, radius / ring.bounds.width)
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        fade.frame = ring.bounds
        fade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        fade.locations = [NSNumber(value: Double(share * 0.3)), NSNumber(value: Double(share)),
                          NSNumber(value: Double(1 - share)), NSNumber(value: Double(1 - share * 0.3))]
        ring.mask = fade
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, ring) in rings.enumerated() {
            let inset = CGFloat(i) * Self.step
            ring.frame = bounds.insetBy(dx: inset, dy: inset)
            ring.cornerRadius = max(0, cornerRadius - inset)
            applyEndFade(to: ring)
        }
        CATransaction.commit()
    }
}
