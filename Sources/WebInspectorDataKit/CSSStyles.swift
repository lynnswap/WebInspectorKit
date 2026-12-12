import Foundation
import Observation
import WebInspectorProxyKit

/// Pre-edit snapshot of a property row, recorded the first time the
/// inspector rewrites its declaration. A property is "modified by
/// inspector" while its current state differs from this baseline.
private struct CSSPropertyInspectorBaseline: Equatable {
    var styleID: CSS.Style.ID
    var name: String
    var value: String
    var priority: String?
    var text: String?
    var status: CSS.Status

    init(styleID: CSS.Style.ID, property: CSS.Property) {
        self.styleID = styleID
        name = property.name
        value = property.value
        priority = property.priority
        text = property.text
        status = property.status
    }
}

private struct CSSInspectorBaselineName: Hashable {
    var styleID: CSS.Style.ID
    var propertyName: String
}

private struct CSSDeclarationOwnerKey: Equatable {
    var kind: CSSStyleSection.Kind
    var selectorText: String?
    var sourceURL: String?
    var origin: String?
    var groupings: [String]
    var isImplicitlyNested: Bool?

    init(_ section: CSSStyleSection) {
        kind = section.kind
        selectorText = section.rule?.selectorList.text
        sourceURL = section.rule?.sourceURL
        origin = section.rule?.origin.rawValue
        groupings = section.rule?.groupings.map(\.text) ?? []
        isImplicitlyNested = section.rule?.isImplicitlyNested
    }
}

/// Value identity captured before a queued mutation suspends. WebKit's raw
/// property IDs are positional, so they prove continuity only while the
/// declaration-name topology remains unchanged.
struct CSSDeclarationIdentity {
    let styleID: CSS.Style.ID
    let propertyNames: [String]
    let propertyNameIsUnique: Bool
    fileprivate let ownerKey: CSSDeclarationOwnerKey
    let ownerKeyCount: Int
    let snapshot: CSS.Property
}

/// Context-owned edit history for backend style declarations. Stylesheet
/// rules are shared by every DOM node they match, so a node-owned `CSSStyles`
/// resource cannot own this state. `CSS.Style.ID` carries ProxyKit's target
/// scope; current-page entries are retired by the document lifecycle owner.
@MainActor
final class CSSInspectorBaselineStore {
    private var baselines: [CSS.Property.ID: CSSPropertyInspectorBaseline] = [:]

    func reset() {
        baselines.removeAll()
    }

    func reset(targetID: WebInspectorTarget.ID) {
        baselines = baselines.filter { _, baseline in
            baseline.styleID.targetScopeRawValue != targetID.rawValue
        }
    }

    func recordIfNeeded(
        propertyID: CSS.Property.ID,
        styleID: CSS.Style.ID,
        property: CSS.Property
    ) {
        guard baselines[propertyID] == nil else {
            return
        }
        baselines[propertyID] = CSSPropertyInspectorBaseline(
            styleID: styleID,
            property: property
        )
    }

    /// Backend property IDs are positional. An authoritative mutation result
    /// may change declaration topology, so preserve a baseline only when its
    /// name identifies exactly one old baseline and one incoming declaration.
    func reconcile(
        styleIDs: Set<CSS.Style.ID>,
        incomingSections: [CSSStyleSection]
    ) {
        guard styleIDs.isEmpty == false else {
            return
        }

        let incomingPropertiesByStyleID = cssPropertiesByStyleID(in: incomingSections)
        let baselineNameCounts = Dictionary(
            grouping: baselines.values,
            by: { baseline in
                CSSInspectorBaselineName(
                    styleID: baseline.styleID,
                    propertyName: baseline.name
                )
            }
        ).mapValues(\.count)
        var reconciled: [CSS.Property.ID: CSSPropertyInspectorBaseline] = [:]

        for (propertyID, baseline) in baselines {
            guard styleIDs.contains(baseline.styleID) else {
                reconciled[propertyID] = baseline
                continue
            }
            let name = CSSInspectorBaselineName(
                styleID: baseline.styleID,
                propertyName: baseline.name
            )
            guard baselineNameCounts[name] == 1,
                  let incomingProperties = incomingPropertiesByStyleID[baseline.styleID] else {
                continue
            }
            let matchingProperties = incomingProperties.filter { $0.name == baseline.name }
            guard matchingProperties.count == 1,
                  let incomingProperty = matchingProperties.first else {
                continue
            }
            reconciled[incomingProperty.id] = baseline
        }
        baselines = reconciled
    }

    func applyingBaselines(
        to style: CSS.Style,
        clearsRestoredBaselines: Bool = false
    ) -> CSS.Style {
        guard baselines.isEmpty == false else {
            return style
        }
        var style = style
        style.properties = style.properties.map { property in
            let propertyID = property.id
            guard let baseline = baselines[propertyID],
                  baseline.styleID == style.id,
                  baseline.name == property.name else {
                return property
            }
            let isModified = CSSPropertyInspectorBaseline(
                styleID: style.id,
                property: property
            ) != baseline
            if isModified == false, clearsRestoredBaselines {
                baselines[propertyID] = nil
            }
            var property = property
            property.isModifiedByInspector = isModified
            return property
        }
        return style
    }
}

private func cssPropertiesByStyleID(
    in sections: [CSSStyleSection]
) -> [CSS.Style.ID: [CSS.Property]] {
    var result: [CSS.Style.ID: [CSS.Property]] = [:]
    for section in sections where result[section.style.id] == nil {
        result[section.style.id] = section.style.properties
    }
    return result
}

/// Observable CSS state for one DOM element.
@Observable
@MainActor
public final class CSSStyles: WebInspectorModel {
    /// Stable identity for an element's CSS style model.
    public struct ID: Hashable, Sendable {
        let nodeID: DOMNode.ID

        init(nodeID: DOMNode.ID) {
            self.nodeID = nodeID
        }
    }

    /// Loading phase for element style data.
    public enum Phase: Equatable, Sendable {
        /// CSS information is currently being requested.
        case loading

        /// CSS information has been loaded.
        case loaded

        /// CSS information is stale and should be refreshed.
        case needsRefresh

        /// CSS information is unavailable for the element.
        case unavailable

        /// CSS information failed to load.
        case failed(WebInspectorProxyError)
    }

    struct SetStyleTextIntent {
        let styleID: CSS.Style.ID
        let text: String
    }

    /// The stable style model identity.
    public nonisolated let id: ID

    /// The current loading phase.
    public private(set) var phase: Phase

    /// Style sections displayed for the element.
    public private(set) var sections: [CSSStyleSection]

    /// Computed properties for the element.
    public private(set) var computedProperties: [CSS.ComputedProperty]

    @ObservationIgnored private let inspectorBaselineStore: CSSInspectorBaselineStore
    @ObservationIgnored private var activeLoadGeneration: Int?
    @ObservationIgnored private var hasCompletedLoad: Bool

    init(nodeID: DOMNode.ID, inspectorBaselineStore: CSSInspectorBaselineStore) {
        id = ID(nodeID: nodeID)
        phase = .loading
        sections = []
        computedProperties = []
        self.inspectorBaselineStore = inspectorBaselineStore
        activeLoadGeneration = nil
        hasCompletedLoad = false
    }

    func markLoading() {
        activeLoadGeneration = nil
        phase = .loading
    }

    func markLoading(generation: Int) {
        activeLoadGeneration = generation
        phase = .loading
    }

    func load(
        matchedStyles: CSS.MatchedStyles,
        inlineStyles: CSS.InlineStyles,
        computedProperties: [CSS.ComputedProperty],
        generation: Int? = nil
    ) {
        if let generation {
            guard activeLoadGeneration == generation else {
                return
            }
        }
        sections = CSSStyleSectionBuilder.makeSections(matched: matchedStyles, inline: inlineStyles)
            .map {
                $0.replacingStyle(with: inspectorBaselineStore.applyingBaselines(to: $0.style))
            }
        self.computedProperties = computedProperties
        activeLoadGeneration = nil
        hasCompletedLoad = true
        phase = .loaded
    }

    func markNeedsRefresh() {
        activeLoadGeneration = nil
        phase = .needsRefresh
    }

    func markUnavailable() {
        sections = []
        computedProperties = []
        activeLoadGeneration = nil
        hasCompletedLoad = false
        phase = .unavailable
    }

    func markUnavailable(generation: Int) {
        guard activeLoadGeneration == generation else {
            return
        }
        markUnavailable()
    }

    func fail(_ error: WebInspectorProxyError) {
        sections = []
        computedProperties = []
        activeLoadGeneration = nil
        hasCompletedLoad = false
        phase = .failed(error)
    }

    func fail(_ error: WebInspectorProxyError, generation: Int) {
        guard activeLoadGeneration == generation else {
            return
        }
        fail(error)
    }

    func cancelLoading(generation: Int) {
        guard activeLoadGeneration == generation else {
            return
        }
        activeLoadGeneration = nil
        phase = hasCompletedLoad ? .needsRefresh : .unavailable
    }

    /// Synchronous validation for a property toggle: returns the backend
    /// command inputs when the property is currently editable, or nil to
    /// refuse the toggle (stale phase, non-editable section/style/property,
    /// no-op toggle, or unrewritable style text).
    func setStyleTextIntent(
        for identity: CSSDeclarationIdentity,
        enabled: Bool
    ) -> SetStyleTextIntent? {
        guard phase == .loaded,
              let (sectionIndex, propertyIndex) = locateProperty(identity) else {
            return nil
        }
        let section = sections[sectionIndex]
        let style = section.style
        guard style.isEditable else {
            return nil
        }
        let property = style.properties[propertyIndex]
        guard property.isEditable,
              property.isEnabled != enabled,
              let text = CSSStyleTextRewriter.rewrittenStyleText(
                  style: style,
                  propertyIndex: propertyIndex,
                  enabled: enabled
              ) else {
            return nil
        }
        return SetStyleTextIntent(styleID: style.id, text: text)
    }

    /// Validates a submission against the last materialized declaration. A
    /// queued operation rebuilds its command intent after any in-flight or
    /// stale refresh completes, so `.loading` is not itself a rejection.
    func canSubmitSetStyleText(
        for propertyID: CSS.Property.ID,
        enabled: Bool
    ) -> CSSDeclarationIdentity? {
        guard let (sectionIndex, propertyIndex) = locateProperty(propertyID) else {
            return nil
        }
        let section = sections[sectionIndex]
        let style = section.style
        let property = style.properties[propertyIndex]
        guard style.isEditable,
              property.isEditable,
              property.isEnabled != enabled,
              CSSStyleTextRewriter.rewrittenStyleText(
                  style: style,
                  propertyIndex: propertyIndex,
                  enabled: enabled
              ) != nil else {
            return nil
        }
        return declarationIdentity(
            section: section,
            propertyIndex: propertyIndex
        )
    }

    func canSubmitSetDeclarationText(
        for propertyID: CSS.Property.ID,
        text replacementText: String
    ) -> CSSDeclarationIdentity? {
        guard let (sectionIndex, propertyIndex) = locateProperty(propertyID) else {
            return nil
        }
        let section = sections[sectionIndex]
        let style = section.style
        let property = style.properties[propertyIndex]
        guard style.isEditable,
              property.isEditable,
              CSSStyleTextRewriter.rewrittenStyleText(
                  style: style,
                  propertyIndex: propertyIndex,
                  replacementText: replacementText
              ) != nil else {
            return nil
        }
        return declarationIdentity(
            section: section,
            propertyIndex: propertyIndex
        )
    }

    func setDeclarationTextIntent(
        for identity: CSSDeclarationIdentity,
        text replacementText: String
    ) -> SetStyleTextIntent? {
        guard phase == .loaded,
              let (sectionIndex, propertyIndex) = locateProperty(identity) else {
            return nil
        }
        let section = sections[sectionIndex]
        let style = section.style
        guard style.isEditable else {
            return nil
        }
        let property = style.properties[propertyIndex]
        guard property.isEditable,
              let text = CSSStyleTextRewriter.rewrittenStyleText(
                  style: style,
                  propertyIndex: propertyIndex,
                  replacementText: replacementText
              ) else {
            return nil
        }
        return SetStyleTextIntent(styleID: style.id, text: text)
    }

    /// Applies a `CSS.setStyleText` result: records the toggled property's
    /// pre-edit baseline, rewrites every section sharing the returned
    /// style's ID (keeping section identity), recomputes
    /// `isModifiedByInspector` against recorded baselines, and marks the
    /// styles stale for the follow-up refresh.
    func applySetStyleText(result: CSS.Style, for propertyID: CSS.Property.ID) {
        var updatedSections = sections
        var didRewriteSection = false
        for index in sections.indices where sections[index].style.id == result.id {
            let section = sections[index]
            if let property = section.style.properties.first(where: { $0.id == propertyID }) {
                inspectorBaselineStore.recordIfNeeded(
                    propertyID: propertyID,
                    styleID: section.style.id,
                    property: property
                )
            }
            let normalized = CSSStyleSectionBuilder.normalizedStyle(
                result,
                isEditable: section.isEditable,
                ruleOrigin: section.rule?.origin
            )
            updatedSections[index] = section.replacingStyle(with: normalized)
            didRewriteSection = true
        }
        if didRewriteSection {
            inspectorBaselineStore.reconcile(
                styleIDs: styleIDsWithChangedPropertyTopology(in: updatedSections),
                incomingSections: updatedSections
            )
            sections = updatedSections.map {
                $0.replacingStyle(
                    with: inspectorBaselineStore.applyingBaselines(
                        to: $0.style,
                        clearsRestoredBaselines: true
                    )
                )
            }
            phase = .needsRefresh
        }
    }

    private func locateProperty(_ propertyID: CSS.Property.ID) -> (sectionIndex: Int, propertyIndex: Int)? {
        for sectionIndex in sections.indices {
            guard let propertyIndex = sections[sectionIndex].style.properties.firstIndex(
                where: { $0.id == propertyID }
            ) else {
                continue
            }
            return (sectionIndex, propertyIndex)
        }
        return nil
    }

    private func locateProperty(
        _ identity: CSSDeclarationIdentity
    ) -> (sectionIndex: Int, propertyIndex: Int)? {
        guard let location = locateProperty(identity.snapshot.id) else {
            return nil
        }
        let style = sections[location.sectionIndex].style
        let property = style.properties[location.propertyIndex]
        let ownerKey = CSSDeclarationOwnerKey(sections[location.sectionIndex])
        guard style.id == identity.styleID,
              style.properties.map(\.name) == identity.propertyNames,
              property.name == identity.snapshot.name,
              ownerKey == identity.ownerKey,
              sections.lazy.map(CSSDeclarationOwnerKey.init).filter({ $0 == ownerKey }).count
                  == identity.ownerKeyCount else {
            return nil
        }
        guard (identity.propertyNameIsUnique && identity.ownerKeyCount == 1)
                || property == identity.snapshot else {
            return nil
        }
        return location
    }

    private func declarationIdentity(
        section: CSSStyleSection,
        propertyIndex: Int
    ) -> CSSDeclarationIdentity {
        let style = section.style
        let property = style.properties[propertyIndex]
        let propertyNames = style.properties.map(\.name)
        let ownerKey = CSSDeclarationOwnerKey(section)
        return CSSDeclarationIdentity(
            styleID: style.id,
            propertyNames: propertyNames,
            propertyNameIsUnique: propertyNames.filter { $0 == property.name }.count == 1,
            ownerKey: ownerKey,
            ownerKeyCount: sections.lazy.map(CSSDeclarationOwnerKey.init).filter {
                $0 == ownerKey
            }.count,
            snapshot: property
        )
    }

    private func styleIDsWithChangedPropertyTopology(
        in incomingSections: [CSSStyleSection]
    ) -> Set<CSS.Style.ID> {
        let existingPropertiesByStyleID = cssPropertiesByStyleID(in: sections)
        let incomingPropertiesByStyleID = cssPropertiesByStyleID(in: incomingSections)
        let allStyleIDs = Set(existingPropertiesByStyleID.keys)
            .union(incomingPropertiesByStyleID.keys)
        return Set(allStyleIDs.filter { styleID in
            existingPropertiesByStyleID[styleID]?.map(\.name)
                != incomingPropertiesByStyleID[styleID]?.map(\.name)
        })
    }
}
