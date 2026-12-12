#if canImport(UIKit)
import UIKit

extension WebInspectorTextViewport: UITextInput {
    package func enableTextSelection(after tap: UITapGestureRecognizer, delegate: UITextInteractionDelegate? = nil) {
        isUserInteractionEnabled = true
        let interaction = UITextInteraction(for: .nonEditable)
        interaction.delegate = delegate
        interaction.textInput = self
        addInteraction(interaction)
        // Let the host own single taps. A held touch or a handle drag must win before the host opens a row.
        for gesture in interaction.gesturesForFailureRequirements {
            if let click = gesture as? UITapGestureRecognizer, click.numberOfTapsRequired == 1 {
                gesture.require(toFail: tap)
            } else {
                tap.require(toFail: gesture)
            }
        }
    }

    package func editMenu(for range: UITextRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
        let selection = clampedTextRange(nsRange(from: range))
        guard selection.length > 0 else { return UIMenu(children: []) }
        return selectionMenu?(selection) ?? UIMenu(children: suggestedActions)
    }

    package func clampedTextRange(_ range: NSRange) -> NSRange {
        let start = clampedTextOffset(range.location)
        let count = min(max(0, range.length), documentTextUTF16Length - start)
        return NSRange(location: start, length: count)
    }

    package func text(in range: NSRange) -> String {
        (textLayout.textStorage.string as NSString).substring(with: clampedTextRange(range))
    }

    package var hasSelection: Bool {
        selectedTextNSRange.length > 0
    }

    package func clearSelectionIfAffected(by range: NSRange) {
        if hasSelection, range.location < NSMaxRange(selectedTextNSRange) {
            clearTextSelection()
        }
    }

    package var hasText: Bool {
        documentTextUTF16Length > 0
    }

    package func insertText(_ text: String) {}

    package func deleteBackward() {}

    package var selectedTextRange: UITextRange? {
        get { ViewportTextRange(range: selectedTextNSRange) }
        set { setSelectedTextRange(newValue) }
    }

    package var markedTextRange: UITextRange? {
        markedTextNSRange.map(ViewportTextRange.init(range:))
    }

    package var beginningOfDocument: UITextPosition {
        ViewportTextPosition(offset: 0)
    }

    package var endOfDocument: UITextPosition {
        ViewportTextPosition(offset: documentTextUTF16Length)
    }

    package var tokenizer: UITextInputTokenizer {
        textInputTokenizer
    }

    package var textInputView: UIView {
        self
    }

    package func text(in range: UITextRange) -> String? {
        text(in: nsRange(from: range))
    }

    package func replace(_ range: UITextRange, withText text: String) {}

    package func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        markedTextNSRange = markedText.map { _ in selectedTextNSRange }
    }

    package func unmarkText() {
        markedTextNSRange = nil
    }

    package func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
        let startOffset = offset(from: fromPosition)
        let endOffset = offset(from: toPosition)
        let lower = min(startOffset, endOffset)
        let upper = max(startOffset, endOffset)
        return ViewportTextRange(range: clampedTextRange(NSRange(location: lower, length: upper - lower)))
    }

    package func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
        let origin = self.offset(from: position)
        guard offset >= -origin, offset <= documentTextUTF16Length - origin else { return nil }
        return ViewportTextPosition(offset: origin + offset)
    }

    package func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset: Int) -> UITextPosition? {
        guard offset != 0 else { return position }
        let movement: NSTextSelectionNavigation.Direction
        switch direction {
        case .left: movement = offset > 0 ? .left : .right
        case .right: movement = offset > 0 ? .right : .left
        case .up: movement = offset > 0 ? .up : .down
        case .down: movement = offset > 0 ? .down : .up
        @unknown default: return nil
        }
        let start = NSRange(location: self.offset(from: position), length: 0)
        guard let range = textLayout.textRange(for: start) else { return nil }
        var selection = NSTextSelection(range: range, affinity: .downstream, granularity: .character)
        let navigation = textLayout.layoutManager.textSelectionNavigation
        for _ in 0..<offset.magnitude {
            guard let next = navigation.destinationSelection(
                for: selection, direction: movement, destination: .character, extending: false, confined: false
            ) else { return nil }
            selection = next
        }
        guard let location = selection.textRanges.first?.location else { return nil }
        let index = textLayout.contentStorage.offset(from: textLayout.contentStorage.documentRange.location, to: location)
        guard index >= 0, index <= documentTextUTF16Length else { return nil }
        return ViewportTextPosition(offset: index)
    }

    package func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
        let lhs = offset(from: position)
        let rhs = offset(from: other)
        if lhs == rhs {
            return .orderedSame
        }
        return lhs < rhs ? .orderedAscending : .orderedDescending
    }

    package func offset(from: UITextPosition, to toPosition: UITextPosition) -> Int {
        offset(from: toPosition) - offset(from: from)
    }

    package func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
        switch direction {
        case .up: return range.start
        case .down: return range.end
        case .left, .right:
            guard !range.isEmpty else { return range.start }
            let rects = selectionRects(for: range)
            let edge = direction == .left
                ? rects.min { $0.rect.minX < $1.rect.minX }
                : rects.max { $0.rect.maxX < $1.rect.maxX }
            guard let edge = edge as? ViewportTextSelectionRect else { return nil }
            let atStart = (direction == .left) != (edge.writingDirection == .rightToLeft)
            let location = atStart ? edge.segment.location : edge.segment.endLocation
            let index = textLayout.contentStorage.offset(from: textLayout.contentStorage.documentRange.location, to: location)
            return ViewportTextPosition(offset: clampedTextOffset(index))
        @unknown default: return nil
        }
    }

    package func characterRange(byExtending position: UITextPosition, in direction: UITextLayoutDirection) -> UITextRange? {
        guard let next = self.position(from: position, in: direction, offset: 1) else { return nil }
        return textRange(from: position, to: next)
    }

    private func composedCharacter(at offset: Int) -> UITextRange? {
        guard offset >= 0, offset < documentTextUTF16Length else { return nil }
        let range = (textLayout.textStorage.string as NSString).rangeOfComposedCharacterSequence(at: offset)
        return ViewportTextRange(range: range)
    }

    package func baseWritingDirection(for position: UITextPosition, in direction: UITextStorageDirection) -> NSWritingDirection {
        let index = offset(from: position)
        let location = direction == .backward ? max(index - 1, 0) : index
        guard let range = textLayout.textRange(for: NSRange(location: location, length: 0)) else { return .natural }
        return textLayout.layoutManager.baseWritingDirection(at: range.location) == .rightToLeft ? .rightToLeft : .leftToRight
    }

    package func setBaseWritingDirection(_ writingDirection: NSWritingDirection, for range: UITextRange) {}

    package func firstRect(for range: UITextRange) -> CGRect {
        selectionRects(for: range).first?.rect ?? .zero
    }

    package func caretRect(for position: UITextPosition) -> CGRect {
        let offset = offset(from: position)
        guard let range = textLayout.textRange(for: NSRange(location: offset, length: 0)) else {
            return .zero
        }
        textLayout.layoutManager.ensureLayout(for: range)
        var firstRect: CGRect?
        textLayout.layoutManager.enumerateTextSegments(
            in: range,
            type: .standard,
            options: [.rangeNotRequired, .upstreamAffinity]
        ) { _, rect, _, _ in
            firstRect = rect
            return false
        }
        guard let segmentRect = firstRect else {
            return .zero
        }
        let localRect = CGRect(
            x: segmentRect.minX,
            y: segmentRect.minY,
            width: 2,
            height: segmentRect.height
        )
        return localRect
    }

    package func selectionRects(for range: UITextRange) -> [UITextSelectionRect] {
        let range = clampedTextRange(nsRange(from: range))
        guard range.length > 0,
              let textRange = textLayout.textRange(for: range)
        else {
            return []
        }

        var rects: [UITextSelectionRect] = []
        let manager = textLayout.layoutManager
        manager.enumerateTextSegments(in: textRange, type: .standard, options: []) { segment, rect, _, _ in
            guard let segment else { return true }
            let starts = segment.location.compare(textRange.location) == .orderedSame
            let ends = segment.endLocation.compare(textRange.endLocation) == .orderedSame
            var direction: NSWritingDirection = .natural
            // Segments and caret edges arrive in visual order. The leftmost edge of an RTL run trails its character.
            unsafe manager.enumerateCaretOffsetsInLineFragment(at: segment.location) { _, location, leading, stop in
                guard location.compare(segment.location) != .orderedAscending,
                      location.compare(segment.endLocation) == .orderedAscending else { return }
                direction = leading ? .leftToRight : .rightToLeft
                unsafe stop.pointee = true
            }
            rects.append(ViewportTextSelectionRect(
                rect: rect, segment: segment, direction: direction, containsStart: starts, containsEnd: ends
            ))
            return true
        }
        return rects
    }

    package func closestPosition(to point: CGPoint) -> UITextPosition? {
        ViewportTextPosition(offset: textOffset(at: point))
    }

    package func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? {
        let range = clampedTextRange(nsRange(from: range))
        return ViewportTextPosition(offset: min(max(textOffset(at: point), range.location), NSMaxRange(range)))
    }

    package func characterRange(at point: CGPoint) -> UITextRange? {
        let origin = textLayout.contentStorage.documentRange.location
        let navigation = textLayout.layoutManager.textSelectionNavigation
        guard let range = navigation.textSelection(
            for: .character, enclosing: point, inContainerAt: origin
        )?.textRanges.first else { return nil }
        return composedCharacter(at: textLayout.contentStorage.offset(from: origin, to: range.location))
    }

    var documentTextUTF16Length: Int {
        selectableLength?() ?? textLayout.textStorage.length
    }

    private func setSelectedTextRange(_ range: UITextRange?) {
        let nextRange = range.map { clampedTextRange(nsRange(from: $0)) } ?? NSRange(location: 0, length: 0)
        guard selectedTextNSRange != nextRange else {
            return
        }
        inputDelegate?.selectionWillChange(self)
        selectedTextNSRange = nextRange
        inputDelegate?.selectionDidChange(self)
    }

    package func clearTextSelection() {
        setSelectedTextRange(ViewportTextRange(range: NSRange(location: 0, length: 0)))
    }

    package func clampTextSelectionAfterTextChange() {
        selectedTextNSRange = clampedTextRange(selectedTextNSRange)
        if let markedTextNSRange {
            self.markedTextNSRange = clampedTextRange(markedTextNSRange)
        }
    }

    private func nsRange(from range: UITextRange) -> NSRange {
        guard let range = range as? ViewportTextRange else {
            return NSRange(location: 0, length: 0)
        }
        return range.range
    }

    private func offset(from position: UITextPosition) -> Int {
        guard let position = position as? ViewportTextPosition else {
            return 0
        }
        return clampedTextOffset(position.offset)
    }

    private func clampedTextOffset(_ offset: Int) -> Int {
        min(max(0, offset), documentTextUTF16Length)
    }

    private func textOffset(at point: CGPoint) -> Int {
        let origin = textLayout.contentStorage.documentRange.location
        let navigation = textLayout.layoutManager.textSelectionNavigation
        let selections = navigation.textSelections(
            interactingAt: point, inContainerAt: origin, anchors: [], modifiers: [],
            selecting: false, bounds: bounds
        )
        guard let location = selections.first?.textRanges.first?.location else {
            return point.y < 0 ? 0 : documentTextUTF16Length
        }
        return clampedTextOffset(textLayout.contentStorage.offset(from: origin, to: location))
    }
}

private final class ViewportTextPosition: UITextPosition {
    let offset: Int

    init(offset: Int) {
        self.offset = offset
        super.init()
    }
}

private final class ViewportTextRange: UITextRange {
    let range: NSRange

    init(range: NSRange) {
        self.range = range
        super.init()
    }

    override var start: UITextPosition {
        ViewportTextPosition(offset: range.location)
    }

    override var end: UITextPosition {
        ViewportTextPosition(offset: NSMaxRange(range))
    }

    override var isEmpty: Bool {
        range.length == 0
    }
}

private final class ViewportTextSelectionRect: UITextSelectionRect {
    let segment: NSTextRange
    private let storageRect: CGRect
    private let containsSelectionStart: Bool
    private let containsSelectionEnd: Bool
    private let direction: NSWritingDirection

    init(rect: CGRect, segment: NSTextRange, direction: NSWritingDirection, containsStart: Bool, containsEnd: Bool) {
        self.segment = segment
        self.direction = direction
        self.storageRect = rect
        self.containsSelectionStart = containsStart
        self.containsSelectionEnd = containsEnd
        super.init()
    }

    override var rect: CGRect {
        storageRect
    }

    override var writingDirection: NSWritingDirection {
        direction
    }

    override var containsStart: Bool {
        containsSelectionStart
    }

    override var containsEnd: Bool {
        containsSelectionEnd
    }

    override var isVertical: Bool {
        false
    }
}

#endif // canImport(UIKit)
