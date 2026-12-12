import Foundation

/// Types and commands for the Web Inspector Runtime domain.
public enum Runtime {
    /// A target-scoped client for Runtime commands and events.
    public struct Client: Sendable {
        package let context: DomainClientContext

        package init(context: DomainClientContext) {
            self.context = context
        }

        /// Enables Runtime domain events and commands for the target.
        public func enable() async throws {
            try await context.dispatch(EnablePayload())
        }

        /// Disables Runtime domain events for the target.
        public func disable() async throws {
            try await context.dispatch(DisablePayload())
        }

        /// Evaluates a JavaScript expression in an execution context.
        public func evaluate(
            _ expression: String,
            in context: ExecutionContext.ID? = nil
        ) async throws -> EvaluationResult {
            try await self.context.dispatch(EvaluatePayload(expression: expression, context: context))
        }

        package func evaluateWithReplyBoundary(
            _ expression: String,
            in context: ExecutionContext.ID?
        ) async throws -> WebInspectorProxyCommandReply<EvaluationResult> {
            try await self.context.dispatchWithReplyBoundary(EvaluatePayload(expression: expression, context: context))
        }

        /// Returns property descriptors for a remote object.
        public func properties(
            of object: RemoteObject.ID,
            ownProperties: Bool = true
        ) async throws -> [PropertyDescriptor] {
            try await propertyDescriptors(of: object, ownProperties: ownProperties, range: nil).filter { !$0.isInternal }
        }

        // DataKit also needs internal descriptors to release their remote handles.
        package func propertyDescriptors(
            of object: RemoteObject.ID,
            ownProperties: Bool = true,
            range: Range<Int>?
        ) async throws -> [PropertyDescriptor] {
            try await context.dispatch(GetPropertiesPayload(object: object, ownProperties: ownProperties, range: range))
        }

        /// Returns a compact preview for a remote object.
        public func preview(of object: RemoteObject.ID) async throws -> ObjectPreview {
            try await context.dispatch(GetPreviewPayload(object: object))
        }

        /// Returns entries for an array-like, map-like, or set-like remote object.
        public func collectionEntries(of object: RemoteObject.ID) async throws -> [CollectionEntry] {
            try await collectionEntries(of: object, range: nil)
        }

        package func collectionEntries(of object: RemoteObject.ID, range: Range<Int>?) async throws -> [CollectionEntry] {
            try await context.dispatch(GetCollectionEntriesPayload(object: object, range: range))
        }

        /// Releases one remote object handle.
        public func releaseObject(_ id: RemoteObject.ID) async throws {
            try await context.dispatch(ReleaseObjectPayload(id: id))
        }

        /// Releases all remote object handles in an object group.
        public func releaseObjectGroup(_ group: ObjectGroup) async throws {
            try await context.dispatch(ReleaseObjectGroupPayload(group: group))
        }

        /// Runtime domain events emitted by this target.
        public var events: EventStream {
            EventStream {
                context.runtimeEvents()
            }
        }
    }

    package struct EnablePayload: Sendable {
        package init() {}
    }

    package struct DisablePayload: Sendable {
        package init() {}
    }

    package struct EvaluatePayload: Sendable {
        package let expression: String
        package let context: ExecutionContext.ID?

        package init(expression: String, context: ExecutionContext.ID?) {
            self.expression = expression
            self.context = context
        }
    }

    package struct GetPropertiesPayload: Sendable {
        package let object: RemoteObject.ID
        package let ownProperties: Bool
        package let range: Range<Int>?

        package init(object: RemoteObject.ID, ownProperties: Bool, range: Range<Int>?) {
            self.object = object
            self.ownProperties = ownProperties
            self.range = range
        }
    }

    package struct GetPreviewPayload: Sendable {
        package let object: RemoteObject.ID

        package init(object: RemoteObject.ID) {
            self.object = object
        }
    }

    package struct GetCollectionEntriesPayload: Sendable {
        package let object: RemoteObject.ID
        package let range: Range<Int>?

        package init(object: RemoteObject.ID, range: Range<Int>?) {
            self.object = object
            self.range = range
        }
    }

    package struct ReleaseObjectPayload: Sendable {
        package let id: RemoteObject.ID

        package init(id: RemoteObject.ID) {
            self.id = id
        }
    }

    package struct ReleaseObjectGroupPayload: Sendable {
        package let group: ObjectGroup

        package init(group: ObjectGroup) {
            self.group = group
        }
    }

    /// A JavaScript value or object handle owned by WebKit.
    public struct RemoteObject: Sendable {
        /// Stable identity for a remote object handle.
        public struct ID: Hashable, Sendable {
            package let unscopedRawValue: String
            package let targetScopeRawValue: String?

            package init(_ rawValue: String, scopedToTargetRawValue target: String? = nil) {
                unscopedRawValue = rawValue
                targetScopeRawValue = target
            }
        }

        /// The backend handle for object values, if the value can be retained.
        public let id: ID?
        package var classPrototypeID: ID?

        /// The primary JavaScript value kind.
        public let kind: Kind

        /// WebKit's more specific object subtype, if any.
        public let subtype: Subtype?

        /// The JavaScript class name, if known.
        public let className: String?

        /// A display description supplied by WebKit.
        public let description: String?

        /// The inline JSON value for primitive values.
        public let value: JSONValue?

        /// The collection size reported by WebKit.
        public let size: Int?

        /// A compact preview for the value, if included in the payload.
        public let preview: ObjectPreview?

        /// Creates a remote object payload.
        public init(
            id: ID?,
            kind: Kind,
            subtype: Subtype? = nil,
            className: String? = nil,
            description: String? = nil,
            value: JSONValue? = nil,
            size: Int? = nil,
            preview: ObjectPreview? = nil
        ) {
            self.id = id
            self.kind = kind
            self.subtype = subtype
            self.className = className
            self.description = description
            self.value = value
            self.size = size
            self.preview = preview
        }
    }

    /// Primary Runtime value kind.
    public enum Kind: Hashable, Sendable {
        /// A JavaScript object.
        case object

        /// A JavaScript function.
        case function

        /// A string primitive.
        case string

        /// A number primitive.
        case number

        /// A Boolean primitive.
        case boolean

        /// A symbol primitive.
        case symbol

        /// A bigint primitive.
        case bigint

        /// The JavaScript `undefined` value.
        case undefined

        /// The JavaScript `null` value.
        case null

        /// An array object.
        case array

        /// An error object.
        case error

        /// A value kind that is not modeled by this package.
        case other(String)
    }

    /// WebKit's object subtype value.
    public struct Subtype: RawRepresentable, Hashable, Sendable {
        /// The raw protocol subtype.
        public let rawValue: String

        /// Creates a subtype from its raw protocol value.
        public init(rawValue: String) {
            self.rawValue = rawValue
        }
    }

    /// A JSON value carried inline by Runtime payloads.
    public enum JSONValue: Decodable, Equatable, Sendable {
        /// A string value.
        case string(String)

        /// A number value.
        case number(Double)

        /// A Boolean value.
        case bool(Bool)

        /// A null value.
        case null

        /// An array value.
        case array([JSONValue])

        /// An object value.
        case object([String: JSONValue])

        /// Decodes a JSON value, including nested arrays and objects.
        public init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() {
                self = .null
            } else if let value = try? container.decode(Bool.self) {
                self = .bool(value)
            } else if let value = try? container.decode(Double.self) {
                self = .number(value)
            } else if let value = try? container.decode(String.self) {
                self = .string(value)
            } else if let value = try? container.decode([JSONValue].self) {
                self = .array(value)
            } else {
                self = .object(try container.decode([String: JSONValue].self))
            }
        }
    }

    /// Result of evaluating a JavaScript expression.
    public struct EvaluationResult: Sendable {
        /// The evaluated value.
        public let object: RemoteObject

        /// A Boolean value indicating whether evaluation threw an exception.
        public let wasThrown: Bool

        /// WebKit's saved result index, if one was assigned.
        public let savedResultIndex: Int?

        /// Creates an evaluation result.
        public init(object: RemoteObject, wasThrown: Bool = false, savedResultIndex: Int? = nil) {
            self.object = object
            self.wasThrown = wasThrown
            self.savedResultIndex = savedResultIndex
        }
    }

    /// A JavaScript execution context for a frame or worker.
    public struct ExecutionContext: Identifiable, Sendable {
        /// Stable identity for an execution context.
        public struct ID: Hashable, Sendable {
            package let unscopedRawValue: String
            package let targetScopeRawValue: String?

            package init(_ rawValue: String, scopedToTargetRawValue target: String? = nil) {
                unscopedRawValue = rawValue
                targetScopeRawValue = target
            }
        }

        /// The backend identity for the context.
        public let id: ID

        /// The display name for the context.
        public let name: String

        /// The frame associated with the context, if any.
        public let frameID: FrameID?

        /// The context kind reported by WebKit.
        public let kind: ContextKind

        /// Creates an execution context payload.
        public init(id: ID, name: String, frameID: FrameID? = nil, kind: ContextKind) {
            self.id = id
            self.name = name
            self.frameID = frameID
            self.kind = kind
        }
    }

    /// Kind of Runtime execution context.
    public enum ContextKind: Hashable, Sendable {
        /// A normal page execution context.
        case normal

        /// A user-created context.
        case user

        /// An internal WebKit context.
        case internalContext

        /// A context kind that is not modeled by this package.
        case other(String)
    }

    /// Runtime object group used for retaining and releasing remote objects.
    public enum ObjectGroup: Hashable, Sendable {
        /// The console object group.
        case console

        /// A custom object group.
        case other(String)
    }

    /// A property descriptor for a remote object.
    public struct PropertyDescriptor: Sendable {
        package var isInternal = false

        /// The property name.
        public let name: String

        /// The property value, if present.
        public let value: RemoteObject?

        /// A Boolean value indicating whether the property is writable.
        public let writable: Bool?

        /// The getter function object, if present.
        public let get: RemoteObject?

        /// The setter function object, if present.
        public let set: RemoteObject?

        /// A Boolean value indicating whether reading the property threw.
        public let wasThrown: Bool?

        /// A Boolean value indicating whether the property is configurable.
        public let configurable: Bool?

        /// A Boolean value indicating whether the property is enumerable.
        public let enumerable: Bool?

        /// A Boolean value indicating whether the property belongs directly to the object.
        public let isOwn: Bool?

        /// The symbol that names the property, if this is a symbol property.
        public let symbol: RemoteObject?

        /// A Boolean value indicating whether the property is private.
        public let isPrivate: Bool?

        /// A Boolean value indicating whether the property is backed by a native getter.
        public let nativeGetter: Bool?

        /// Creates a property descriptor.
        public init(
            name: String,
            value: RemoteObject? = nil,
            writable: Bool? = nil,
            get: RemoteObject? = nil,
            set: RemoteObject? = nil,
            wasThrown: Bool? = nil,
            configurable: Bool? = nil,
            enumerable: Bool? = nil,
            isOwn: Bool? = nil,
            symbol: RemoteObject? = nil,
            isPrivate: Bool? = nil,
            nativeGetter: Bool? = nil
        ) {
            self.name = name
            self.value = value
            self.writable = writable
            self.get = get
            self.set = set
            self.wasThrown = wasThrown
            self.configurable = configurable
            self.enumerable = enumerable
            self.isOwn = isOwn
            self.symbol = symbol
            self.isPrivate = isPrivate
            self.nativeGetter = nativeGetter
        }
    }

    /// A compact, display-oriented preview of a remote object.
    public struct ObjectPreview: Sendable {
        /// The value kind represented by the preview.
        public let kind: Kind?

        /// The object subtype represented by the preview.
        public let subtype: Subtype?

        /// A display description supplied by WebKit.
        public let description: String?

        /// A Boolean value indicating whether the preview is complete.
        public let lossless: Bool

        /// A Boolean value indicating whether WebKit omitted some preview entries.
        public let overflow: Bool

        /// Property previews included in the object preview.
        public let properties: [PropertyPreview]

        /// Collection entry previews included in the object preview.
        public let entries: [EntryPreview]

        /// The collection size represented by the preview.
        public let size: Int?

        /// Creates an object preview.
        public init(
            kind: Kind? = nil,
            subtype: Subtype? = nil,
            description: String? = nil,
            lossless: Bool = false,
            overflow: Bool = false,
            properties: [PropertyPreview] = [],
            entries: [EntryPreview] = [],
            size: Int? = nil
        ) {
            self.kind = kind
            self.subtype = subtype
            self.description = description
            self.lossless = lossless
            self.overflow = overflow
            self.properties = properties
            self.entries = entries
            self.size = size
        }
    }

    /// A compact preview for one object property.
    public struct PropertyPreview: Sendable {
        /// The property name.
        public let name: String

        /// The property value text.
        public let value: String?

        /// Creates a property preview.
        public init(name: String, value: String? = nil) {
            self.name = name
            self.value = value
        }
    }

    /// A compact preview for one collection entry.
    public struct EntryPreview: Sendable {
        /// The entry key text.
        public let key: String?

        /// The entry value text.
        public let value: String?

        /// Creates an entry preview.
        public init(key: String? = nil, value: String? = nil) {
            self.key = key
            self.value = value
        }
    }

    /// A collection entry returned for a remote collection object.
    public struct CollectionEntry: Sendable {
        /// The entry key object, if the collection has keys.
        public let key: RemoteObject?

        /// The entry value object.
        public let value: RemoteObject

        /// Creates a collection entry.
        public init(key: RemoteObject? = nil, value: RemoteObject) {
            self.key = key
            self.value = value
        }
    }

    /// Events emitted by the Runtime domain.
    public enum Event: Sendable {
        /// A new execution context was created.
        case executionContextCreated(ExecutionContext)

        /// An execution context was destroyed.
        case executionContextDestroyed(ExecutionContext.ID)

        /// Execution contexts were cleared for a target.
        case executionContextsCleared(target: WebInspectorTarget.ID)

        /// An event that is not modeled by this package.
        case unknown(RawEvent)
    }

    /// An asynchronous stream of Runtime domain events.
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

        /// Creates an iterator over Runtime events.
        public func makeAsyncIterator() -> AsyncIterator {
            makeStream().makeAsyncIterator()
        }
    }
}
