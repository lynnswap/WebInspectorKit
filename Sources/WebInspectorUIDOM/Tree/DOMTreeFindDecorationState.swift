#if canImport(UIKit)
import WebInspectorUIBase
import Foundation
import UIKit

extension DOMTreeTextView {
    @MainActor
    final class FindDecorationState {
        private struct Match {
            let range: NSRange
            let maximumEnd: Int
        }

        private var foundRangeIndex = OrderedRangeIndex()
        private var highlightedRangeIndex = OrderedRangeIndex()
        // Keep document order separate from UIKit's publication order. Changing style preserves the index.
        private var matches: [Match] = []
        private var batchDepth = 0
        private var pendingInvalidationRanges: [NSRange] = []

        var foundRanges: [NSRange] {
            foundRangeIndex.ranges
        }

        var highlightedRanges: [NSRange] {
            highlightedRangeIndex.ranges
        }

        var isEmpty: Bool {
            foundRangeIndex.isEmpty && highlightedRangeIndex.isEmpty
        }

        func intersections(in fragment: NSRange) -> (found: [NSRange], highlighted: [NSRange]) {
            guard fragment.length > 0, !isEmpty else {
                return ([], [])
            }
            if matches.isEmpty {
                let ranges = (foundRanges + highlightedRanges).sorted { $0.location < $1.location }
                matches.reserveCapacity(ranges.count)
                for range in ranges {
                    appendMatch(range)
                }
            }

            // A match may start in an earlier paragraph and extend past a shorter match.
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
                if highlightedRangeIndex.contains(match.range) {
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

        func decorate(_ clampedRange: NSRange, style: UITextSearchFoundTextStyle) -> [NSRange] {
            guard clampedRange.length > 0 else {
                return []
            }

            let wasFound = foundRangeIndex.contains(clampedRange)
            let wasHighlighted = highlightedRangeIndex.contains(clampedRange)
            if style == .normal {
                guard wasFound || wasHighlighted else { return [] }
                matches.removeAll(keepingCapacity: true)
            } else {
                let highlight = style == .highlighted
                guard !(highlight ? wasHighlighted : wasFound) else { return [] }
                if !wasFound && !wasHighlighted {
                    let canAppend = matches.last.map { $0.range.location <= clampedRange.location } ?? isEmpty
                    if canAppend {
                        appendMatch(clampedRange)
                    } else {
                        matches.removeAll(keepingCapacity: true)
                    }
                }
                if highlight {
                    highlightedRangeIndex.append(clampedRange)
                } else {
                    foundRangeIndex.append(clampedRange)
                }
            }
            if wasFound {
                foundRangeIndex.remove(clampedRange)
            }
            if wasHighlighted {
                highlightedRangeIndex.remove(clampedRange)
            }
            return invalidatedRanges([clampedRange])
        }

        func clear() -> [NSRange] {
            let previousRanges = foundRanges + highlightedRanges
            guard !previousRanges.isEmpty else {
                return []
            }
            matches.removeAll()
            foundRangeIndex.removeAll()
            highlightedRangeIndex.removeAll()
            return invalidatedRanges(previousRanges)
        }

        func beginBatch() {
            batchDepth += 1
        }

        func endBatch() -> [NSRange] {
            guard batchDepth > 0 else {
                return []
            }
            batchDepth -= 1
            guard batchDepth == 0 else {
                return []
            }

            let ranges = pendingInvalidationRanges
            pendingInvalidationRanges.removeAll(keepingCapacity: true)
            return ranges
        }

        private func invalidatedRanges(_ ranges: [NSRange]) -> [NSRange] {
            guard !ranges.isEmpty else {
                return []
            }
            if batchDepth > 0 {
                pendingInvalidationRanges.append(contentsOf: ranges)
                return []
            }
            return ranges
        }

        private struct OrderedRangeIndex {
            private var slots: [NSRange?] = []
            private var positionsByRange: [NSRange: Int] = [:]

            var ranges: [NSRange] {
                slots.compactMap(\.self)
            }

            var isEmpty: Bool {
                positionsByRange.isEmpty
            }

            func contains(_ range: NSRange) -> Bool {
                positionsByRange[range] != nil
            }

            mutating func append(_ range: NSRange) {
                guard positionsByRange[range] == nil else {
                    return
                }
                positionsByRange[range] = slots.count
                slots.append(range)
            }

            mutating func remove(_ range: NSRange) {
                if let position = positionsByRange.removeValue(forKey: range) {
                    slots[position] = nil
                    compactIfNeeded()
                }
            }

            mutating func removeAll() {
                slots.removeAll()
                positionsByRange.removeAll()
            }

            private mutating func compactIfNeeded() {
                let liveCount = positionsByRange.count
                guard slots.count > 64, liveCount * 2 < slots.count else {
                    return
                }

                var compactedSlots: [NSRange?] = []
                compactedSlots.reserveCapacity(liveCount)
                var compactedPositions: [NSRange: Int] = [:]
                compactedPositions.reserveCapacity(liveCount)

                for range in slots.compactMap(\.self) {
                    compactedPositions[range] = compactedSlots.count
                    compactedSlots.append(range)
                }

                slots = compactedSlots
                positionsByRange = compactedPositions
            }
        }
    }
}
#endif
