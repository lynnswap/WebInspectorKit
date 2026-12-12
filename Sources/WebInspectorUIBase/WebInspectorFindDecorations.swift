#if canImport(UIKit)
import UIKit

@MainActor
final class WebInspectorFindDecorations {
    private struct Match {
        let range: NSRange
        let maximumEnd: Int
    }

    private var styles: [NSRange: UITextSearchFoundTextStyle] = [:]
    private var matches: [Match] = []
    private var batchDepth = 0
    private var needsDisplay = false

    var isEmpty: Bool { styles.isEmpty }

    func intersections(in fragment: NSRange) -> (found: [NSRange], highlighted: [NSRange]) {
        guard fragment.length > 0, !isEmpty else {
            return ([], [])
        }
        if matches.isEmpty {
            matches.reserveCapacity(styles.count)
            for range in styles.keys.sorted(by: { $0.location < $1.location }) {
                appendMatch(range)
            }
        }

        // A match can start in an earlier paragraph and extend past a shorter match.
        var lower = 0
        var upper = matches.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if matches[middle].maximumEnd <= fragment.location {
                lower = middle + 1
            } else {
                upper = middle
            }
        }

        var found: [NSRange] = []
        var highlighted: [NSRange] = []
        for match in matches[lower...] {
            guard match.range.location < NSMaxRange(fragment) else { break }
            let intersection = NSIntersectionRange(match.range, fragment)
            guard intersection.length > 0 else { continue }
            if styles[match.range] == .highlighted {
                highlighted.append(intersection)
            } else {
                found.append(intersection)
            }
        }
        return (found, highlighted)
    }

    private func appendMatch(_ range: NSRange) {
        let maximumEnd = max(matches.last?.maximumEnd ?? 0, NSMaxRange(range))
        matches.append(Match(range: range, maximumEnd: maximumEnd))
    }

    func decorate(_ range: NSRange, style: UITextSearchFoundTextStyle) -> Bool {
        guard range.length > 0 else { return false }
        if style == .normal {
            guard styles.removeValue(forKey: range) != nil else { return false }
            matches.removeAll(keepingCapacity: true)
        } else {
            let previous = styles.updateValue(style, forKey: range)
            guard previous != style else { return false }
            // In-order results extend the index. Switching the active result preserves it.
            if previous == nil {
                let canAppend = matches.last.map { $0.range.location <= range.location } ?? (styles.count == 1)
                if canAppend {
                    appendMatch(range)
                } else {
                    matches.removeAll(keepingCapacity: true)
                }
            }
        }
        return invalidate()
    }

    func clear() -> Bool {
        guard !isEmpty else { return false }
        styles.removeAll()
        matches.removeAll()
        return invalidate()
    }

    func beginBatch() {
        batchDepth += 1
    }

    func endBatch() -> Bool {
        guard batchDepth > 0 else { return false }
        batchDepth -= 1
        guard batchDepth == 0 else { return false }
        defer { needsDisplay = false }
        return needsDisplay
    }

    private func invalidate() -> Bool {
        if batchDepth > 0 {
            needsDisplay = true
            return false
        }
        return true
    }
}
#endif
