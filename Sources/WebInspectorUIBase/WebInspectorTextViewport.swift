#if canImport(UIKit)
import UIKit

// TextKit calls this delegate during UIKit layout, but the protocol is not main actor isolated.
@MainActor
package final class WebInspectorTextViewport: UIView, @preconcurrency NSTextViewportLayoutControllerDelegate {
    private let textLayout: WebInspectorTextLayout
    private let textInsets: UIEdgeInsets
    private let fragmentViews = NSMapTable<NSTextLayoutFragment, WebInspectorTextFragmentView>.weakToWeakObjects()
    private var staleViews: Set<WebInspectorTextFragmentView> = []

    package var fragmentAccessibilityLabel: ((NSTextLayoutFragment) -> String?)?
    package var fragmentAccessibilityAction: ((NSTextLayoutFragment) -> (() -> Bool)?)?
    package var backgroundColors: ((NSTextLayoutFragment) -> [CGColor])?
    private let findDecorations = WebInspectorFindDecorations()
    package var findColors: (found: UIColor, current: UIColor)?

    package init(textLayout: WebInspectorTextLayout, textInsets: UIEdgeInsets = .zero) {
        self.textLayout = textLayout
        self.textInsets = textInsets
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        textLayout.layoutManager.textViewportLayoutController.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    package func viewportBounds(for controller: NSTextViewportLayoutController) -> CGRect {
        guard let scrollView = superview as? UIScrollView else { return bounds }
        let insets = scrollView.adjustedContentInset
        let visible = scrollView.bounds
        return CGRect(
            x: visible.minX - insets.left - textInsets.left,
            y: visible.minY - insets.top - textInsets.top,
            width: visible.width + insets.left + insets.right + textInsets.left + textInsets.right,
            height: visible.height + insets.top + insets.bottom + textInsets.top + textInsets.bottom
        )
    }

    package func visibleTextRect(horizontalPadding: CGFloat = 0) -> CGRect {
        guard let superview else { return bounds }
        let visible = superview.bounds.offsetBy(dx: -frame.minX, dy: -frame.minY)
        let intersection = visible.insetBy(dx: -horizontalPadding, dy: 0).intersection(bounds)
        if !intersection.isNull, intersection.width > 0 {
            return intersection
        }
        return CGRect(origin: .zero, size: superview.bounds.size)
    }

    package func textViewportLayoutControllerWillLayout(_ controller: NSTextViewportLayoutController) {
        for case let view as WebInspectorTextFragmentView in subviews {
            staleViews.insert(view)
        }
    }

    package func textViewportLayoutController(
        _ controller: NSTextViewportLayoutController,
        configureRenderingSurfaceFor fragment: NSTextLayoutFragment
    ) {
        let view: WebInspectorTextFragmentView
        if let existing = fragmentViews.object(forKey: fragment) {
            view = existing
            staleViews.remove(existing)
        } else {
            view = WebInspectorTextFragmentView(fragment: fragment)
            if let label = fragmentAccessibilityLabel?(fragment), !label.isEmpty {
                view.isAccessibilityElement = true
                view.activation = fragmentAccessibilityAction?(fragment)
                view.accessibilityTraits = view.activation == nil ? .staticText : .button
                view.accessibilityLabel = label
            }
            fragmentViews.setObject(view, forKey: fragment)
        }
        view.updateFrame(visibleRect: visibleTextRect(horizontalPadding: 64))
        view.backgroundColors = backgroundColors?(fragment) ?? []
        updateFindHighlights(in: view)
        if view.superview !== self {
            addSubview(view)
        }
    }

    package func textViewportLayoutControllerDidLayout(_ controller: NSTextViewportLayoutController) {
        for view in staleViews {
            view.removeFromSuperview()
        }
        staleViews.removeAll(keepingCapacity: true)
    }

    package func resetFragmentViews() {
        for case let view as WebInspectorTextFragmentView in subviews {
            view.removeFromSuperview()
        }
        fragmentViews.removeAllObjects()
        staleViews.removeAll(keepingCapacity: true)
    }

    package func invalidateFragments(in rect: CGRect = .infinite) {
        for case let view as WebInspectorTextFragmentView in subviews where view.frame.intersects(rect) {
            let localRect = view.frame.intersection(rect).offsetBy(dx: -view.frame.minX, dy: -view.frame.minY)
            view.setNeedsDisplay(localRect)
        }
    }

    package func updateBackgrounds() {
        for case let view as WebInspectorTextFragmentView in subviews {
            view.backgroundColors = backgroundColors?(view.fragment) ?? []
        }
    }

    package func decorateFindTextRange(_ range: NSRange, style: UITextSearchFoundTextStyle) {
        if findDecorations.decorate(range, style: style) {
            updateFindHighlights()
        }
    }

    package func clearFindDecorations() {
        if findDecorations.clear() {
            updateFindHighlights()
        }
    }

    package func beginFindDecorationBatch() {
        findDecorations.beginBatch()
    }

    package func endFindDecorationBatch() {
        if findDecorations.endBatch() {
            updateFindHighlights()
        }
    }

    package func updateFindHighlights() {
        for case let view as WebInspectorTextFragmentView in subviews {
            updateFindHighlights(in: view)
        }
    }

    private func updateFindHighlights(in view: WebInspectorTextFragmentView) {
        guard !findDecorations.isEmpty, let findColors else {
            view.found = nil
            view.current = nil
            return
        }
        let matches = findDecorations.intersections(in: textLayout.nsRange(for: view.fragment))
        view.found = highlight(in: view, ranges: matches.found, color: findColors.found)
        view.current = highlight(in: view, ranges: matches.highlighted, color: findColors.current)
    }

    private func highlight(
        in view: WebInspectorTextFragmentView, ranges: [NSRange], color: UIColor
    ) -> WebInspectorTextFragmentView.Highlight? {
        guard !ranges.isEmpty else { return nil }
        var rects: [CGRect] = []
        for range in ranges {
            guard let textRange = textLayout.textRange(for: range) else { continue }
            textLayout.layoutManager.enumerateTextSegments(
                in: textRange, type: .standard, options: [.rangeNotRequired]
            ) { _, rect, _, _ in
                let localRect = rect.offsetBy(dx: -view.frame.minX, dy: -view.frame.minY)
                if localRect.intersects(view.bounds) {
                    rects.append(localRect)
                }
                return true
            }
        }
        guard !rects.isEmpty else { return nil }
        return .init(rects: rects, color: color.resolvedColor(with: traitCollection).cgColor)
    }
}

final class WebInspectorTextFragmentView: UIView {
    struct Highlight: Equatable {
        let rects: [CGRect]
        let color: CGColor
    }

    var activation: (() -> Bool)?

    override func accessibilityActivate() -> Bool {
        activation?() ?? super.accessibilityActivate()
    }

    let fragment: NSTextLayoutFragment
    private var drawPoint = CGPoint.zero
    var backgroundColors: [CGColor] = [] {
        didSet { if oldValue != backgroundColors { setNeedsDisplay() } }
    }
    var found: Highlight? {
        didSet { if oldValue != found { setNeedsDisplay() } }
    }
    var current: Highlight? {
        didSet { if oldValue != current { setNeedsDisplay() } }
    }

    init(fragment: NSTextLayoutFragment) {
        self.fragment = fragment
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateFrame(visibleRect: CGRect) {
        let layout = fragment.layoutFragmentFrame
        // Ink can extend above or below the line, while long lines need only a viewport-wide surface.
        var extent = layout
        if fragment.state == .layoutAvailable || fragment.state == .calculatedUsageBounds {
            let ink = fragment.renderingSurfaceBounds.offsetBy(dx: layout.minX, dy: layout.minY)
            extent = layout.union(ink)
        }
        // One wrapped paragraph can be much taller than the screen.
        let height = min(extent.height, visibleRect.height + 128)
        let top = min(max(extent.minY, visibleRect.minY - 64), extent.maxY - height)
        let surface = CGRect(
            x: visibleRect.minX,
            y: top,
            width: max(visibleRect.width, 1),
            height: height
        )
        let origin = CGPoint(x: layout.minX - surface.minX, y: layout.minY - surface.minY)
        if frame != surface || drawPoint != origin {
            frame = surface
            drawPoint = origin
            setNeedsDisplay()
        }
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let line = CGRect(x: 0, y: drawPoint.y, width: bounds.width, height: fragment.layoutFragmentFrame.height)
        context.saveGState()
        for color in backgroundColors {
            context.setFillColor(color)
            context.fill(line)
        }
        for case let highlight? in [found, current] {
            context.setFillColor(highlight.color)
            for area in highlight.rects where area.intersects(rect) {
                context.fill(area)
            }
        }
        context.restoreGState()
        fragment.draw(at: drawPoint, in: context)
    }
}
#endif
