import AppKit

/// Layer-backed container view that re-resolves dynamic NSColors when switching
/// between Light Mode and Dark Mode.
final class DynamicCardView: NSView {
    var fillColor: NSColor
    var borderColor: NSColor
    var cornerRadius: CGFloat
    var borderWidth: CGFloat

    init(
        fillColor: NSColor,
        borderColor: NSColor = .separatorColor,
        cornerRadius: CGFloat = 10,
        borderWidth: CGFloat = 1
    ) {
        self.fillColor = fillColor
        self.borderColor = borderColor
        self.cornerRadius = cornerRadius
        self.borderWidth = borderWidth
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        updateColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        updateColors()
    }

    private func updateColors() {
        guard let layer else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.backgroundColor = fillColor.cgColor
            layer.borderColor = borderColor.cgColor
            layer.cornerRadius = cornerRadius
            layer.borderWidth = borderWidth
        }
    }
}

final class FittingTextView: NSTextView {
    override var intrinsicContentSize: NSSize {
        guard let layoutManager, let textContainer else {
            return NSSize(width: NSView.noIntrinsicMetric, height: 18)
        }
        let width = bounds.width > 40 ? bounds.width : 220
        textContainer.containerSize = NSSize(width: width, height: 10_000)
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)
        let height = max(16, ceil(used.height + textContainerInset.height * 2))
        return NSSize(width: NSView.noIntrinsicMetric, height: height)
    }

    override func layout() {
        super.layout()
        if abs(intrinsicContentSize.height - bounds.height) > 0.5 {
            invalidateIntrinsicContentSize()
        }
    }
}
