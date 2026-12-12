#if canImport(UIKit)
import Testing
import UIKit
@testable import WebInspectorUIBase

@MainActor
struct DOMTreeFindDecorationStateTests {
    @Test
    func duplicateDecorateKeepsSingleRangeAndSkipsInvalidation() {
        let state = WebInspectorFindDecorations()
        let range = NSRange(location: 4, length: 2)

        #expect(state.decorate(range, style: .found))
        #expect(!state.decorate(range, style: .found))
        #expect(state.intersections(in: range).found == [range])
        #expect(state.decorate(range, style: .highlighted))
        #expect(!state.decorate(range, style: .highlighted))
        let matches = state.intersections(in: range)
        #expect(matches.found.isEmpty)
        #expect(matches.highlighted == [range])
    }

    @Test
    func highlightTransitionKeepsBothMatchesInDocumentOrder() {
        let state = WebInspectorFindDecorations()
        let first = NSRange(location: 1, length: 1)
        let second = NSRange(location: 6, length: 3)

        _ = state.decorate(first, style: .found)
        _ = state.decorate(second, style: .found)
        _ = state.decorate(first, style: .highlighted)
        #expect(state.decorate(first, style: .found))
        let matches = state.intersections(in: NSUnionRange(first, second))
        #expect(matches.found == [first, second])
        #expect(matches.highlighted.isEmpty)
    }

    @Test
    func normalDecorationRemovesExistingRangeOnly() {
        let state = WebInspectorFindDecorations()
        let found = NSRange(location: 2, length: 2)
        let highlighted = NSRange(location: 10, length: 4)
        let missing = NSRange(location: 20, length: 1)

        _ = state.decorate(found, style: .found)
        _ = state.decorate(highlighted, style: .highlighted)
        #expect(!state.decorate(missing, style: .normal))
        #expect(state.decorate(highlighted, style: .normal))
        let matches = state.intersections(in: NSUnionRange(found, highlighted))
        #expect(matches.found == [found])
        #expect(matches.highlighted.isEmpty)
        #expect(state.decorate(found, style: .normal))
        #expect(state.isEmpty)
    }

    @Test
    func fragmentIntersectionsClipOverlappingMatchesAndTrackStyleChanges() {
        let state = WebInspectorFindDecorations()
        let spanning = NSRange(location: 2, length: 14)
        let nested = NSRange(location: 4, length: 2)
        let later = NSRange(location: 12, length: 7)
        let fragment = NSRange(location: 10, length: 5)

        _ = state.decorate(later, style: .found)
        _ = state.decorate(spanning, style: .highlighted)
        _ = state.decorate(nested, style: .found)
        let matches = state.intersections(in: fragment)
        #expect(matches.highlighted == [fragment])
        #expect(matches.found == [NSRange(location: 12, length: 3)])

        _ = state.decorate(later, style: .highlighted)
        _ = state.decorate(spanning, style: .normal)
        let updated = state.intersections(in: fragment)
        #expect(updated.highlighted == [NSRange(location: 12, length: 3)])
        #expect(updated.found.isEmpty)
    }

    @Test
    func clearingBothStylesRequestsOneRedraw() {
        let state = WebInspectorFindDecorations()
        _ = state.decorate(NSRange(location: 0, length: 1), style: .found)
        _ = state.decorate(NSRange(location: 12, length: 3), style: .highlighted)

        #expect(state.clear())
        #expect(state.isEmpty)
        #expect(!state.clear())
    }

    @Test
    func batchInvalidationDefersDrawingUntilOuterBatchEnds() {
        let state = WebInspectorFindDecorations()
        let range = NSRange(location: 3, length: 1)

        state.beginBatch()
        state.beginBatch()
        #expect(!state.decorate(range, style: .found))
        #expect(!state.endBatch())
        #expect(!state.decorate(range, style: .highlighted))
        #expect(state.endBatch())
        #expect(!state.endBatch())
        #expect(state.intersections(in: range).highlighted == [range])
    }
}
#endif
