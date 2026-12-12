#if canImport(UIKit)
import UIKit

package final class WebInspectorTextLayout {
    package let contentStorage = NSTextContentStorage()
    package let layoutManager = NSTextLayoutManager()
    package let textContainer = NSTextContainer()
    package let textStorage = NSTextStorage()

    package init() {
        contentStorage.textStorage = textStorage
        textContainer.lineFragmentPadding = 0
        layoutManager.textContainer = textContainer
        contentStorage.addTextLayoutManager(layoutManager)
        contentStorage.primaryTextLayoutManager = layoutManager
    }

    package func replaceCharacters(in range: NSRange, with text: NSAttributedString) {
        contentStorage.performEditingTransaction {
            textStorage.replaceCharacters(in: range, with: text)
        }
    }

    package func textRange(for range: NSRange) -> NSTextRange? {
        let location = min(max(0, range.location), textStorage.length)
        let length = min(max(0, range.length), textStorage.length - location)
        guard let start = contentStorage.location(contentStorage.documentRange.location, offsetBy: location),
              let end = contentStorage.location(start, offsetBy: length) else {
            return nil
        }
        return NSTextRange(location: start, end: end)
    }

    package func nsRange(for fragment: NSTextLayoutFragment) -> NSRange {
        let origin = contentStorage.documentRange.location
        let start = contentStorage.offset(from: origin, to: fragment.rangeInElement.location)
        let end = contentStorage.offset(from: origin, to: fragment.rangeInElement.endLocation)
        guard start != NSNotFound, end != NSNotFound else {
            return NSRange(location: 0, length: 0)
        }
        return NSRange(location: start, length: max(0, end - start))
    }
}
#endif
