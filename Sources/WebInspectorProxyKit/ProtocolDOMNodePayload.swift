import Foundation

struct ProtocolDOMAttributes: Decodable {
    let value: DOM.Attributes

    init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var attributes: [DOM.Attribute] = []
        attributes.reserveCapacity((container.count ?? 0) / 2)
        while !container.isAtEnd {
            let name = try container.decode(String.self)
            let value = try container.decode(String.self)
            attributes.append(DOM.Attribute(name: name, value: value))
        }
        value = DOM.Attributes(attributes)
    }
}

final class ProtocolDOMNodePayload: Decodable {
    let nodeId: ProtocolIdentifier
    let nodeType: Int
    let nodeName: String
    let localName: String
    let nodeValue: String
    let frameId: String?
    let childNodeCount: Int?
    let children: [ProtocolDOMNodePayload]?
    let attributes: ProtocolDOMAttributes?
    let documentURL: String?
    let baseURL: String?
    let pseudoType: String?
    let shadowRootType: String?
    let contentDocument: ProtocolDOMNodePayload?
    let shadowRoots: [ProtocolDOMNodePayload]?
    let templateContent: ProtocolDOMNodePayload?
    let pseudoElements: [ProtocolDOMNodePayload]?

    func proxyNode(targetScope: String? = nil) -> DOM.Node {
        let pseudoElements = (pseudoElements ?? []).map { $0.proxyNode(targetScope: targetScope) }
        return DOM.Node(
            id: DOM.Node.ID(nodeId.stringValue, scopedToTargetRawValue: targetScope),
            nodeType: nodeType,
            nodeName: nodeName,
            localName: localName,
            nodeValue: nodeValue,
            frameID: frameId.map(FrameID.init),
            documentURL: documentURL,
            baseURL: baseURL,
            attributes: attributes?.value ?? [:],
            childNodeCount: childNodeCount ?? 0,
            children: children?.map { $0.proxyNode(targetScope: targetScope) },
            contentDocument: contentDocument?.proxyNode(targetScope: targetScope),
            shadowRoots: (shadowRoots ?? []).map { $0.proxyNode(targetScope: targetScope) },
            templateContent: templateContent?.proxyNode(targetScope: targetScope),
            beforePseudoElement: pseudoElements.first { $0.pseudoType == .before },
            otherPseudoElements: pseudoElements.filter { $0.pseudoType != .before && $0.pseudoType != .after },
            afterPseudoElement: pseudoElements.first { $0.pseudoType == .after },
            pseudoType: Self.pseudoType(pseudoType),
            shadowRootType: Self.shadowRootType(shadowRootType)
        )
    }

    private static func pseudoType(_ value: String?) -> DOM.PseudoType? {
        switch value {
        case nil:
            nil
        case "before":
            .before
        case "after":
            .after
        case let .some(value):
            .other(value)
        }
    }

    private static func shadowRootType(_ value: String?) -> DOM.ShadowRootType? {
        switch value {
        case nil:
            nil
        case "open":
            .open
        case "closed":
            .closed
        case "user-agent":
            .userAgent
        case let .some(value):
            .other(value)
        }
    }
}
