import Foundation

/// Types and commands for the Web Inspector DOM domain.
public enum DOM {
    /// A DOM element attribute.
    public struct Attribute: Hashable, Sendable {
        /// The attribute name.
        public let name: String

        /// The attribute value.
        public let value: String

        /// Creates an attribute value.
        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }
    }

    /// The attributes of a node in the order reported by WebKit.
    public struct Attributes: RandomAccessCollection, ExpressibleByDictionaryLiteral, Hashable, Sendable {
        private var elements: [Attribute]

        /// Creates a collection in the given order.
        public init(_ attributes: [Attribute]) {
            elements = attributes
        }

        /// Creates attributes in the order they appear in the literal.
        public init(dictionaryLiteral elements: (String, String)...) {
            self.elements = elements.map { Attribute(name: $0.0, value: $0.1) }
        }

        public var startIndex: Int { elements.startIndex }
        public var endIndex: Int { elements.endIndex }

        /// The attribute at the given position.
        public subscript(position: Int) -> Attribute { elements[position] }

        /// The first value with this name, or nil if the name is absent.
        /// Assigning a value updates the first match or appends a new attribute.
        /// Assigning `nil` removes all matches. Lookup and mutation take linear time.
        public subscript(name: String) -> String? {
            get { elements.first { $0.name == name }?.value }
            set {
                guard let newValue else {
                    elements.removeAll { $0.name == name }
                    return
                }
                let attribute = Attribute(name: name, value: newValue)
                if let index = elements.firstIndex(where: { $0.name == name }) {
                    elements[index] = attribute
                } else {
                    elements.append(attribute)
                }
            }
        }
    }

    /// A target-scoped client for DOM commands and events.
    public struct Client: Sendable {
        package let context: DomainClientContext

        package init(context: DomainClientContext) {
            self.context = context
        }

        /// Returns the root document node for the target.
        public func getDocument() async throws -> Node {
            try await context.dispatch(GetDocumentPayload())
        }

        package func getDocumentWithReplyBoundary() async throws -> WebInspectorProxyCommandReply<Node> {
            try await context.dispatchWithReplyBoundary(GetDocumentPayload())
        }

        /// Requests child-node events for a node up to the supplied depth.
        public func requestChildNodes(_ id: Node.ID, depth: Int = 1) async throws {
            try await context.dispatch(RequestChildNodesPayload(id: id, depth: depth))
        }

    /// Resolves a runtime object into a DOM node identity through its owning target.
        public func requestNode(forRemoteObject objectID: Runtime.RemoteObject.ID) async throws -> Node.ID {
            try await context.dispatch(RequestNodePayload(objectID: objectID))
        }

        /// Returns serialized outer HTML for a node.
        public func outerHTML(of id: Node.ID) async throws -> String {
            try await context.dispatch(GetOuterHTMLPayload(id: id))
        }

        /// Returns the current attributes for a node.
        public func attributes(of id: Node.ID) async throws -> Attributes {
            try await context.dispatch(GetAttributesPayload(id: id))
        }

        /// Sets a single attribute value on a node.
        public func setAttributeValue(_ id: Node.ID, name: String, value: String) async throws {
            try await context.dispatch(SetAttributeValuePayload(id: id, name: name, value: value))
        }

        /// Replaces attributes on a node using raw attribute text.
        public func setAttributesAsText(_ id: Node.ID, text: String, name: String? = nil) async throws {
            try await context.dispatch(SetAttributesAsTextPayload(id: id, text: text, name: name))
        }

        /// Removes an attribute from a node.
        public func removeAttribute(_ id: Node.ID, name: String) async throws {
            try await context.dispatch(RemoveAttributePayload(id: id, name: name))
        }

        /// Replaces a node with the supplied outer HTML.
        public func setOuterHTML(_ id: Node.ID, html: String) async throws {
            try await context.dispatch(SetOuterHTMLPayload(id: id, html: html))
        }

        /// Removes a node from the document.
        public func removeNode(_ id: Node.ID) async throws {
            try await context.dispatch(RemoveNodePayload(id: id))
        }

        /// Marks the current DOM state as an undoable editing checkpoint.
        public func markUndoableState() async throws {
            try await context.dispatch(MarkUndoableStatePayload())
        }

        /// Highlights a DOM node in the inspected page.
        public func highlightNode(_ id: Node.ID) async throws {
            // WebKit cannot highlight frame-owned DOM nodes from frame targets
            // yet; its frontend intentionally no-ops these nodes instead of
            // routing a scoped id to the wrong page node.
            guard id.targetScopeRawValue == nil else {
                return
            }
            try await context.dispatch(HighlightNodePayload(id: id))
        }

        /// Clears the current DOM highlight.
        public func hideHighlight() async throws {
            try await context.dispatch(HideHighlightPayload())
        }

        /// Enables or disables WebKit's element picker.
        public func setInspectMode(enabled: Bool) async throws {
            try await context.dispatch(SetInspectModeEnabledPayload(enabled: enabled))
        }

        /// Undoes the most recent DOM edit recorded by WebKit.
        public func undo() async throws {
            try await context.dispatch(UndoPayload())
        }

        /// Redoes the most recent DOM edit recorded by WebKit.
        public func redo() async throws {
            try await context.dispatch(RedoPayload())
        }

        /// DOM domain events emitted by this target.
        public var events: EventStream {
            EventStream {
                context.domEvents()
            }
        }
    }

    package struct GetDocumentPayload: Sendable {
        package init() {}
    }

    package struct RequestChildNodesPayload: Sendable {
        package let id: Node.ID
        package let depth: Int

        package init(id: Node.ID, depth: Int) {
            self.id = id
            self.depth = depth
        }
    }

    package struct RequestNodePayload: Sendable {
        package let objectID: Runtime.RemoteObject.ID

        package init(objectID: Runtime.RemoteObject.ID) {
            self.objectID = objectID
        }
    }

    package struct GetOuterHTMLPayload: Sendable {
        package let id: Node.ID

        package init(id: Node.ID) {
            self.id = id
        }
    }

    package struct GetAttributesPayload: Sendable {
        package let id: Node.ID

        package init(id: Node.ID) {
            self.id = id
        }
    }

    package struct SetAttributeValuePayload: Sendable {
        package let id: Node.ID
        package let name: String
        package let value: String

        package init(id: Node.ID, name: String, value: String) {
            self.id = id
            self.name = name
            self.value = value
        }
    }

    package struct SetAttributesAsTextPayload: Sendable {
        package let id: Node.ID
        package let text: String
        package let name: String?

        package init(id: Node.ID, text: String, name: String?) {
            self.id = id
            self.text = text
            self.name = name
        }
    }

    package struct RemoveAttributePayload: Sendable {
        package let id: Node.ID
        package let name: String

        package init(id: Node.ID, name: String) {
            self.id = id
            self.name = name
        }
    }

    package struct SetOuterHTMLPayload: Sendable {
        package let id: Node.ID
        package let html: String

        package init(id: Node.ID, html: String) {
            self.id = id
            self.html = html
        }
    }

    package struct RemoveNodePayload: Sendable {
        package let id: Node.ID

        package init(id: Node.ID) {
            self.id = id
        }
    }

    package struct MarkUndoableStatePayload: Sendable {
        package init() {}
    }

    package struct HighlightNodePayload: Sendable {
        package let id: Node.ID

        package init(id: Node.ID) {
            self.id = id
        }
    }

    package struct HideHighlightPayload: Sendable {
        package init() {}
    }

    package struct SetInspectModeEnabledPayload: Sendable {
        package let enabled: Bool

        package init(enabled: Bool) {
            self.enabled = enabled
        }
    }

    package struct UndoPayload: Sendable {
        package init() {}
    }

    package struct RedoPayload: Sendable {
        package init() {}
    }

    /// A DOM node payload returned by the inspector protocol.
    public struct Node: Identifiable, Sendable {
        /// Stable identity for a DOM node within one target.
        public struct ID: Hashable, Sendable {
            package let unscopedRawValue: String
            package let targetScopeRawValue: String?

            package init(_ rawValue: String, scopedToTargetRawValue target: String? = nil) {
                unscopedRawValue = rawValue
                targetScopeRawValue = target
            }
        }

        /// The backend identity for the node.
        public let id: ID

        /// The numeric DOM node type.
        public let nodeType: Int

        /// The protocol node name.
        public let nodeName: String

        /// The local element name, if available.
        public let localName: String

        /// The node value for text-like nodes.
        public let nodeValue: String

        /// The frame that owns the node, if WebKit reported one.
        public let frameID: FrameID?

        /// The document URL associated with the node.
        public let documentURL: String?

        /// The base URL associated with the node.
        public let baseURL: String?

        /// Attributes in protocol order, also accessible by name.
        public var attributes: Attributes

        /// The number of regular children reported by WebKit.
        public var childNodeCount: Int

        /// Regular child nodes when they have been loaded.
        public var children: [Node]?

        /// The content document for frame-like elements.
        public var contentDocument: Node? { recursiveFields.contentDocument }

        /// Shadow roots attached to the node.
        public var shadowRoots: [Node]

        /// Template content associated with the node.
        public var templateContent: Node? { recursiveFields.templateContent }

        /// The `::before` pseudo element, if present.
        public var beforePseudoElement: Node? { recursiveFields.beforePseudoElement }

        /// Additional pseudo elements reported by WebKit.
        public var otherPseudoElements: [Node] { recursiveFields.otherPseudoElements }

        /// The `::after` pseudo element, if present.
        public var afterPseudoElement: Node? { recursiveFields.afterPseudoElement }

        /// The node's pseudo-element kind.
        public var pseudoType: PseudoType?

        /// The node's shadow-root kind.
        public var shadowRootType: ShadowRootType?

        // Keeps recursive Node references out of direct value-type storage.
        private let recursiveFields: RecursiveFields

        /// Creates a DOM node payload.
        public init(
            id: ID,
            nodeType: Int,
            nodeName: String,
            localName: String = "",
            nodeValue: String = "",
            frameID: FrameID? = nil,
            documentURL: String? = nil,
            baseURL: String? = nil,
            attributes: Attributes = [:],
            childNodeCount: Int = 0,
            children: [Node]? = nil,
            contentDocument: Node? = nil,
            shadowRoots: [Node] = [],
            templateContent: Node? = nil,
            beforePseudoElement: Node? = nil,
            otherPseudoElements: [Node] = [],
            afterPseudoElement: Node? = nil,
            pseudoType: PseudoType? = nil,
            shadowRootType: ShadowRootType? = nil
        ) {
            self.id = id
            self.nodeType = nodeType
            self.nodeName = nodeName
            self.localName = localName
            self.nodeValue = nodeValue
            self.frameID = frameID
            self.documentURL = documentURL
            self.baseURL = baseURL
            self.attributes = attributes
            self.childNodeCount = childNodeCount
            self.children = children
            self.shadowRoots = shadowRoots
            self.pseudoType = pseudoType
            self.shadowRootType = shadowRootType
            recursiveFields = RecursiveFields(
                contentDocument: contentDocument,
                templateContent: templateContent,
                beforePseudoElement: beforePseudoElement,
                otherPseudoElements: otherPseudoElements,
                afterPseudoElement: afterPseudoElement
            )
        }

        private final class RecursiveFields: Sendable {
            let contentDocument: Node?
            let templateContent: Node?
            let beforePseudoElement: Node?
            let otherPseudoElements: [Node]
            let afterPseudoElement: Node?

            init(
                contentDocument: Node?,
                templateContent: Node?,
                beforePseudoElement: Node?,
                otherPseudoElements: [Node],
                afterPseudoElement: Node?
            ) {
                self.contentDocument = contentDocument
                self.templateContent = templateContent
                self.beforePseudoElement = beforePseudoElement
                self.otherPseudoElements = otherPseudoElements
                self.afterPseudoElement = afterPseudoElement
            }
        }
    }

    /// Pseudo-element type reported for a DOM node.
    public enum PseudoType: Hashable, Sendable {
        /// The `::before` pseudo element.
        case before

        /// The `::after` pseudo element.
        case after

        /// A pseudo-element type that is not modeled by this package.
        case other(String)
    }

    /// Shadow-root type reported for a DOM node.
    public enum ShadowRootType: Hashable, Sendable {
        /// An open author shadow root.
        case open

        /// A closed author shadow root.
        case closed

        /// A user-agent shadow root.
        case userAgent

        /// A shadow-root type that is not modeled by this package.
        case other(String)
    }

    /// Events emitted by the DOM domain.
    public enum Event: Sendable {
        /// The document was replaced or invalidated.
        case documentUpdated

        /// Child nodes were supplied for a parent.
        case setChildNodes(parent: Node.ID, nodes: [Node])

        /// A detached root was reported by WebKit.
        case detachedRoot(Node)

        /// A child node was inserted under a parent.
        case childNodeInserted(parent: Node.ID, previous: Node.ID?, node: Node)

        /// A child node was removed from a parent.
        case childNodeRemoved(parent: Node.ID, node: Node.ID)

        /// The child count for a node changed.
        case childNodeCountUpdated(Node.ID, count: Int)

        /// An attribute was added or changed.
        case attributeModified(Node.ID, name: String, value: String)

        /// An attribute was removed.
        case attributeRemoved(Node.ID, name: String)

        /// Inline style state was invalidated for nodes.
        case inlineStyleInvalidated([Node.ID])

        /// Text-like node data changed.
        case characterDataModified(Node.ID, value: String)

        /// A shadow root was attached to a host node.
        case shadowRootPushed(host: Node.ID, root: Node)

        /// A shadow root was removed from a host node.
        case shadowRootPopped(host: Node.ID, root: Node.ID)

        /// A pseudo element was added to a parent node.
        case pseudoElementAdded(parent: Node.ID, element: Node)

        /// A pseudo element was removed from a parent node.
        case pseudoElementRemoved(parent: Node.ID, element: Node.ID)

        /// WebKit announced that a DOM node will be destroyed.
        case willDestroyDOMNode(Node.ID)

        /// WebKit requested that the frontend inspect a node.
        case inspect(Node.ID)

        /// An event that is not modeled by this package.
        case unknown(RawEvent)
    }

    /// An asynchronous stream of DOM domain events.
    public struct EventStream: AsyncSequence, Sendable {
        /// The event yielded by the stream.
        public typealias Element = Event

        /// The iterator type used by the stream.
        public typealias AsyncIterator = AsyncStream<Event>.Iterator

        private let makeStream: @Sendable () -> AsyncStream<Event>

        package init(
            _ makeStream: @escaping @Sendable () -> AsyncStream<Event> = {
                finishedStream(of: Event.self)
            }
        ) {
            self.makeStream = makeStream
        }

        /// Creates an iterator over DOM events.
        public func makeAsyncIterator() -> AsyncIterator {
            makeStream().makeAsyncIterator()
        }
    }
}
