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
    var nodeId: String
    var nodeType: Int
    var nodeName: String
    var localName: String
    var nodeValue: String
    var frameId: String?
    var childNodeCount: Int?
    var children: [ProtocolDOMNodePayload]?
    var attributes: DOM.Attributes
    var documentURL: String?
    var baseURL: String?
    var pseudoType: String?
    var shadowRootType: String?
    var contentDocument: ProtocolDOMNodePayload?
    var shadowRoots: [ProtocolDOMNodePayload]?
    var templateContent: ProtocolDOMNodePayload?
    var pseudoElements: [ProtocolDOMNodePayload]?

    private enum CodingKeys: String, CodingKey {
        case nodeId
        case nodeType
        case nodeName
        case localName
        case nodeValue
        case frameId
        case childNodeCount
        case children
        case attributes
        case documentURL
        case baseURL
        case pseudoType
        case shadowRootType
        case contentDocument
        case shadowRoots
        case templateContent
        case pseudoElements
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        nodeId = try container.decodeStringOrInteger(forKey: .nodeId)
        nodeType = try container.decode(Int.self, forKey: .nodeType)
        nodeName = try container.decode(String.self, forKey: .nodeName)
        localName = try container.decode(String.self, forKey: .localName)
        nodeValue = try container.decode(String.self, forKey: .nodeValue)
        frameId = try container.decodeIfPresent(String.self, forKey: .frameId)
        childNodeCount = try container.decodeIfPresent(Int.self, forKey: .childNodeCount)
        children = try container.decodeIfPresent([ProtocolDOMNodePayload].self, forKey: .children)
        attributes = try container.decodeIfPresent(ProtocolDOMAttributes.self, forKey: .attributes)?.value ?? [:]
        documentURL = try container.decodeIfPresent(String.self, forKey: .documentURL)
        baseURL = try container.decodeIfPresent(String.self, forKey: .baseURL)
        pseudoType = try container.decodeIfPresent(String.self, forKey: .pseudoType)
        shadowRootType = try container.decodeIfPresent(String.self, forKey: .shadowRootType)
        contentDocument = try container.decodeIfPresent(ProtocolDOMNodePayload.self, forKey: .contentDocument)
        shadowRoots = try container.decodeIfPresent([ProtocolDOMNodePayload].self, forKey: .shadowRoots)
        templateContent = try container.decodeIfPresent(ProtocolDOMNodePayload.self, forKey: .templateContent)
        pseudoElements = try container.decodeIfPresent([ProtocolDOMNodePayload].self, forKey: .pseudoElements)
    }

    func proxyNode(targetScope: String? = nil) -> DOM.Node {
        let pseudoElements = (pseudoElements ?? []).map { $0.proxyNode(targetScope: targetScope) }
        return DOM.Node(
            id: DOM.Node.ID(nodeId, scopedToTargetRawValue: targetScope),
            nodeType: nodeType,
            nodeName: nodeName,
            localName: localName,
            nodeValue: nodeValue,
            frameID: frameId.map(FrameID.init),
            documentURL: documentURL,
            baseURL: baseURL,
            attributes: attributes,
            childNodeCount: childNodeCount ?? 0,
            children: children?.map { $0.proxyNode(targetScope: targetScope) },
            contentDocument: contentDocument?.proxyNode(targetScope: targetScope),
            shadowRoots: (shadowRoots ?? []).map { $0.proxyNode(targetScope: targetScope) },
            templateContent: templateContent?.proxyNode(targetScope: targetScope),
            beforePseudoElement: pseudoElements.first { $0.pseudoType?.isBefore == true },
            otherPseudoElements: pseudoElements.filter { $0.pseudoType?.isBefore != true && $0.pseudoType?.isAfter != true },
            afterPseudoElement: pseudoElements.first { $0.pseudoType?.isAfter == true },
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

extension DOM.PseudoType {
    var isBefore: Bool {
        if case .before = self {
            return true
        }
        return false
    }

    var isAfter: Bool {
        if case .after = self {
            return true
        }
        return false
    }
}
