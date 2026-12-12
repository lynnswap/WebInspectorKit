import Foundation
import Observation
import WebInspectorProxyKit

/// Observable model for one console message.
@Observable
@MainActor
public final class ConsoleMessage: WebInspectorModel {
    /// Stable identity for a console message within a context.
    public struct ID: Comparable, Hashable, Sendable {
        let ordinal: Int

        init(_ ordinal: Int) {
            self.ordinal = ordinal
        }

        /// Orders console messages by insertion ordinal.
        public static func < (lhs: ID, rhs: ID) -> Bool {
            lhs.ordinal < rhs.ordinal
        }
    }

    /// The stable message identity.
    public nonisolated let id: ID

    /// The source that produced the message.
    public private(set) var source: Console.Source

    /// The severity level of the message.
    public private(set) var level: Console.Level

    /// The message kind, if WebKit reported one.
    public private(set) var kind: Console.Kind?

    /// The message text.
    public private(set) var text: String

    // Runtime handles are shared across events. Preserve what WebKit supplied for this message
    // even if another event updates the same handle before the console is opened.
    package let textWithArguments: String

    /// The source URL associated with the message.
    public private(set) var url: String?

    /// The source line associated with the message.
    public private(set) var line: Int?

    /// The source column associated with the message.
    public private(set) var column: Int?

    /// The number of repeated occurrences represented by the message.
    public private(set) var repeatCount: Int

    /// Runtime parameters attached to the message.
    public private(set) var parameters: [RuntimeObject]

    /// The JavaScript stack trace associated with the message.
    public private(set) var stackTrace: Console.StackTrace?

    /// The network request associated with the message.
    public private(set) var networkRequestID: NetworkRequest.ID?

    /// The protocol timestamp for the message.
    public private(set) var timestamp: Double?
    let targetID: WebInspectorTarget.ID?


    init(
        id: ID,
        message: Console.Message,
        parameters: [RuntimeObject],
        targetID: WebInspectorTarget.ID?
    ) {
        self.id = id
        source = message.source
        level = message.level
        kind = message.type
        text = message.text
        let arguments = message.parameters.map(\.consoleText)
        if arguments.isEmpty {
            textWithArguments = message.text
        } else if message.type?.rawValue == "timing" {
            // Timers carry the elapsed time separately from the arguments passed to timeLog.
            textWithArguments = ([message.text] + arguments).joined(separator: " ")
        } else {
            textWithArguments = arguments.joined(separator: " ")
        }
        url = message.url
        line = message.line
        column = message.column
        repeatCount = message.repeatCount
        self.parameters = parameters
        stackTrace = message.stackTrace
        networkRequestID = message.networkRequestID.map(NetworkRequest.ID.init)
        timestamp = message.timestamp
        self.targetID = targetID
    }

    func updateRepeatCount(_ count: Int, timestamp: Double?) {
        repeatCount = count
        self.timestamp = timestamp
    }
}

private extension Runtime.RemoteObject {
    var consoleText: String {
        if case let .string(text) = value { return text }
        if let description { return description }
        if let value { return value.consoleText }
        if let previewText = preview?.description { return previewText }
        if let className { return className }
        switch kind {
        case .other(let name): return name
        default: return String(describing: kind)
        }
    }
}

private extension Runtime.JSONValue {
    static func numberText(_ number: Double) -> String {
        let value = String(number)
        return value.hasSuffix(".0") ? String(value.dropLast(2)) : value
    }

    var consoleText: String {
        switch self {
        case .string(let string): String(reflecting: string)
        case .number(let number):
            Self.numberText(number)
        case .bool(let flag): String(flag)
        case .null: "null"
        case .array(let items): "[" + items.map(\.consoleText).joined(separator: ", ") + "]"
        case .object(let fields):
            "{" + fields.sorted { $0.key < $1.key }.map {
                "\(String(reflecting: $0.key)): \($0.value.consoleText)"
            }.joined(separator: ", ") + "}"
        }
    }
}
