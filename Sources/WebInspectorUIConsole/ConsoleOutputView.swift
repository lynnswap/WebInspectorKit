#if canImport(UIKit)
import UIKit
import WebInspectorDataKit
import WebInspectorUIBase

@MainActor
final class ConsoleOutputView: UIScrollView {
    private static let padding = UIEdgeInsets(top: 10, left: 10, bottom: 12, right: 10)
    let textLayout = WebInspectorTextLayout()
    private lazy var viewport = WebInspectorTextViewport(textLayout: textLayout, textInsets: Self.padding)
    private let emptyLabel = UILabel()
    var onInspect: (([RuntimeObject]) -> Void)?

    @MainActor
    struct Line {
        let message: ConsoleMessage?
        let text: String
        let level: String
        let objects: [RuntimeObject]
        let runtime: RuntimeInspector?

        var showsSeverity: Bool { message != nil || level == "error" }

        var severityColor: UIColor? {
            switch level {
            case "error": .systemRed
            case "warning": .systemOrange
            case "debug": .systemPurple
            case "info": .systemBlue
            case "log": .secondaryLabel
            default: nil
            }
        }

        var color: UIColor {
            switch level {
            case "›": .systemBlue
            case "‹": .systemGreen
            default: severityColor ?? .secondaryLabel
            }
        }

        init(_ message: ConsoleMessage) {
            self.message = message
            text = message.textWithArguments
            level = message.level.rawValue
            objects = message.parameters.filter(\.isInspectable)
            runtime = nil
        }

        init(text: String, level: String, value: RuntimeObject? = nil, runtime: RuntimeInspector? = nil) {
            message = nil
            self.text = text
            self.level = level
            objects = if let value, value.isInspectable { [value] } else { [] }
            self.runtime = runtime
        }
    }

    private var lines: [Line] = []
    private var updatedLines = IndexSet()
    // One end offset per message. Filtered messages occupy an empty range.
    private var ends: [Int] = []
    private var lastSize = CGSize.zero
    private var revealTailOnLayout = true
    var filter = "" {
        didSet {
            guard filter != oldValue else { return }
            invalidateOutput(from: 0)
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentInsetAdjustmentBehavior = .never
        // Leave room for the bar on either edge, including naturally right-aligned paragraphs.
        textLayout.textContainer.lineFragmentPadding = 10
        alwaysBounceVertical = true
        keyboardDismissMode = .interactive
        viewport.configureFragment = { [weak self] view in
            self?.configureFragment(view)
        }
        let tap = UITapGestureRecognizer(target: self, action: #selector(inspectLine))
        addGestureRecognizer(tap)
        addSubview(viewport)
        viewport.enableTextSelection(after: tap)
        emptyLabel.font = .preferredFont(forTextStyle: .body)
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.adjustsFontForContentSizeCategory = true
        addSubview(emptyLabel)
        unsafe NotificationCenter.default.addObserver(
            self, selector: #selector(severityStyleChanged),
            name: UIAccessibility.differentiateWithoutColorDidChangeNotification, object: nil
        )
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: ConsoleOutputView, _) in
            view.invalidateOutput(from: 0)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    private var showsLevelNames: Bool {
        unsafe UIAccessibility.shouldDifferentiateWithoutColor
    }

    private func configureFragment(_ view: WebInspectorTextFragmentView) {
        let range = textLayout.nsRange(for: view.fragment)
        guard let index = lineIndex(at: range.location),
              let paragraph = view.fragment.textElement as? NSTextParagraph else { return }
        let line = lines[index]
        if line.showsSeverity {
            let start = index == 0 ? 0 : ends[index - 1]
            let direction = textLayout.layoutManager.baseWritingDirection(at: view.fragment.rangeInElement.location)
            view.leadingBar = (line.color, range.location == start, NSMaxRange(range) >= ends[index], direction == .rightToLeft)
        }
        var label = paragraph.attributedString.string.trimmingCharacters(in: .newlines)
        if line.severityColor != nil && !showsLevelNames {
            label = "\(line.level.uppercased())  \(label)"
        }
        guard !label.isEmpty else { return }
        view.isAccessibilityElement = true
        view.accessibilityLabel = label
        let objects = line.objects
        if objects.isEmpty {
            view.accessibilityTraits = .staticText
        } else {
            view.accessibilityTraits = .button
            view.activation = { [weak self] in
                guard let inspect = self?.onInspect else { return false }
                inspect(objects)
                return true
            }
        }
    }

    @objc private func severityStyleChanged() {
        invalidateOutput(from: 0)
    }

    // UIKit treats a UITextInput as one accessible field. Expose the actionable lines instead.
    override var accessibilityElements: [Any]? {
        get {
            if !emptyLabel.isHidden { return [emptyLabel] }
            return viewport.subviews.filter(\.isAccessibilityElement).sorted { $0.frame.minY < $1.frame.minY }
        }
        set { super.accessibilityElements = newValue }
    }

    func append(_ line: Line, reveal: Bool = false, afterEvent boundary: UInt64? = nil) {
        // More messages can arrive while the evaluation task resumes after its reply.
        var index = lines.endIndex
        if let boundary {
            while index > 0, let message = lines[index - 1].message, message.receivedSequence > boundary {
                index -= 1
            }
        }
        lines.insert(line, at: index)
        if reveal { revealTailOnLayout = true }
        invalidateOutput(from: index)
    }

    func removeEvaluations(from runtime: RuntimeInspector) {
        guard let index = lines.firstIndex(where: { $0.runtime === runtime }) else { return }
        lines.removeAll { $0.runtime === runtime }
        if lines.isEmpty { revealTailOnLayout = true }
        invalidateOutput(from: index)
    }

    func apply(_ change: WebInspectorCollectionChange<ConsoleMessage>) {
        switch change {
        case .inserted(let inserted):
            lines.append(contentsOf: inserted.map { Line($0) })
            setNeedsLayout()
        case .updated(let updated):
            for message in updated {
                if let index = lines.lastIndex(where: { $0.message?.id == message.id }), index < ends.count {
                    updatedLines.insert(index)
                }
            }
            setNeedsLayout()
        case .removed(let removed):
            let ids = Set(removed.map(\.id))
            guard let index = lines.firstIndex(where: { $0.message.map { ids.contains($0.id) } == true }) else { return }
            lines.removeAll { $0.message.map { ids.contains($0.id) } == true }
            if lines.isEmpty { revealTailOnLayout = true }
            invalidateOutput(from: index)
        case .removedAll:
            revealTailOnLayout = true
            lines.removeAll()
            invalidateOutput(from: 0)
        }
    }

    private func invalidateOutput(from index: Int) {
        if index < ends.count {
            updatedLines.remove(integersIn: index..<ends.count)
            ends.removeSubrange(index...)
        }
        setNeedsLayout()
    }

    private func renderPendingMessages() {
        let metrics = UIFontMetrics(forTextStyle: .body)
        let font = metrics.scaledFont(for: .monospacedSystemFont(ofSize: 13, weight: .regular), compatibleWith: traitCollection)
        let labelFont = metrics.scaledFont(for: .monospacedSystemFont(ofSize: 11, weight: .semibold), compatibleWith: traitCollection)
        let paragraph = NSMutableParagraphStyle()
        paragraph.paragraphSpacing = 6
        let showLevel = showsLevelNames
        func append(_ line: Line, to replacement: NSMutableAttributedString) {
            let text = line.text
            let level = line.level
            let location = line.message.flatMap { message -> String? in
                guard let url = message.url, !url.isEmpty else { return nil }
                return url + (message.line.map { ":\($0)" } ?? "") + (message.column.map { ":\($0)" } ?? "")
            }
            if line.message == nil || filter.isEmpty || text.localizedCaseInsensitiveContains(filter)
                || level.localizedCaseInsensitiveContains(filter) || location?.localizedCaseInsensitiveContains(filter) == true {
                if !line.objects.isEmpty {
                    replacement.append(NSAttributedString(
                        string: "▸ ",
                        attributes: [.font: labelFont, .foregroundColor: UIColor.link]
                    ))
                }
                let repeats = line.message?.repeatCount ?? 1
                var prefix = line.severityColor == nil || showLevel ? level.uppercased() : ""
                if repeats > 1 {
                    if !prefix.isEmpty { prefix += " " }
                    prefix += "×\(repeats)"
                }
                if !prefix.isEmpty {
                    replacement.append(NSAttributedString(
                        string: prefix + "  ",
                        attributes: [.font: labelFont, .foregroundColor: line.color]
                    ))
                }
                replacement.append(NSAttributedString(
                    string: text,
                    attributes: [.font: font, .foregroundColor: UIColor.label]
                ))
                if let location {
                    replacement.append(NSAttributedString(
                        string: "  \(location)",
                        attributes: [.font: labelFont, .foregroundColor: UIColor.secondaryLabel]
                    ))
                }
                replacement.append(NSAttributedString(string: "\n", attributes: [.font: font]))
            }
        }

        for index in updatedLines {
            let start = index == 0 ? 0 : ends[index - 1]
            let range = NSRange(location: start, length: ends[index] - start)
            let replacement = NSMutableAttributedString()
            append(lines[index], to: replacement)
            if range.length == 0 && replacement.length == 0 { continue }
            replacement.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: replacement.length))
            viewport.clearSelectionIfAffected(by: range)
            textLayout.replaceCharacters(in: range, with: replacement)
            let delta = replacement.length - range.length
            if delta != 0 {
                for following in index..<ends.count {
                    ends[following] += delta
                }
            }
        }
        updatedLines.removeAll()

        let start = ends.last ?? 0
        guard ends.count < lines.count || start < textLayout.textStorage.length else { return }
        let replacement = NSMutableAttributedString()
        for line in lines.dropFirst(ends.count) {
            append(line, to: replacement)
            ends.append(start + replacement.length)
        }
        replacement.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: replacement.length))
        let range = NSRange(location: start, length: textLayout.textStorage.length - start)
        viewport.clearSelectionIfAffected(by: range)
        textLayout.replaceCharacters(in: range, with: replacement)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        let needsEdit = !updatedLines.isEmpty || ends.count != lines.count || (ends.last ?? 0) != textLayout.textStorage.length
        let resized = lastSize != bounds.size
        let followsTail = contentOffset.y + lastSize.height >= contentSize.height - 1
        lastSize = bounds.size
        if needsEdit {
            renderPendingMessages()
        }
        let width = max(1, bounds.width - Self.padding.left - Self.padding.right)
        let manager = textLayout.layoutManager
        if textLayout.textContainer.size.width != width {
            textLayout.textContainer.size = CGSize(width: width, height: .greatestFiniteMagnitude)
        }
        if needsEdit || resized { manager.textSelectionNavigation.flushLayoutCache() }

        let empty = textLayout.textStorage.length == 0
        emptyLabel.isHidden = !empty
        if empty {
            emptyLabel.text = filter.isEmpty
                ? String(localized: "console.empty", table: "Console", bundle: WebInspectorUILocalization.bundle)
                : String(localized: "console.empty.filter", table: "Console", bundle: WebInspectorUILocalization.bundle)
            emptyLabel.frame = bounds.insetBy(dx: Self.padding.left, dy: 0)
        }
        let pin = revealTailOnLayout || (!viewport.hasSelection && followsTail && (needsEdit || resized))
        revealTailOnLayout = false
        if pin && !empty, let tail = textLayout.textRange(for: NSRange(location: textLayout.textStorage.length - 1, length: 1)) {
            manager.ensureLayout(for: tail)
        }
        func updateSize() {
            let height = max(bounds.height, ceil(manager.usageBoundsForTextContainer.maxY) + Self.padding.top + Self.padding.bottom)
            let size = CGSize(width: bounds.width, height: height)
            if contentSize != size { contentSize = size }
            viewport.frame = CGRect(origin: .zero, size: size).inset(by: Self.padding)
            if pin {
                let offset = max(0, height - bounds.height)
                if contentOffset.y != offset { contentOffset.y = offset }
            }
        }
        updateSize()
        manager.textViewportLayoutController.layoutViewport()
        updateSize()
    }

    @objc private func inspectLine(_ recognizer: UITapGestureRecognizer) {
        if viewport.hasSelection {
            viewport.clearTextSelection()
            return
        }
        guard let objects = line(at: recognizer.location(in: viewport))?.objects, !objects.isEmpty else { return }
        onInspect?(objects)
    }

    private func line(at point: CGPoint) -> Line? {
        guard let fragment = textLayout.layoutManager.textLayoutFragment(for: point),
              fragment.layoutFragmentFrame.minY <= point.y, point.y < fragment.layoutFragmentFrame.maxY else {
            return nil
        }
        let location = textLayout.nsRange(for: fragment).location
        return lineIndex(at: location).map { lines[$0] }
    }

    private func lineIndex(at location: Int) -> Int? {
        var lower = 0
        var upper = ends.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if ends[middle] <= location {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return lower < ends.count ? lower : nil
    }
}
#endif
