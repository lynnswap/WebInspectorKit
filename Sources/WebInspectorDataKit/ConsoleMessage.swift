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
        let arguments = message.parameters
        if arguments.isEmpty {
            textWithArguments = message.text
        } else if message.type?.rawValue == "timing" {
            // Timers carry the elapsed time separately from the arguments passed to timeLog.
            textWithArguments = ([message.text] + arguments.map(\.consoleText)).joined(separator: " ")
        } else if arguments.first?.kind == .string, arguments.count > 1 {
            textWithArguments = Self.format(arguments)
        } else {
            textWithArguments = arguments.map(\.consoleText).joined(separator: " ")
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

    private static func format(_ arguments: [Runtime.RemoteObject]) -> String {
        let format = arguments[0].consoleText
        var remaining = arguments.dropFirst()
        var result = ""
        var index = format.startIndex
        while index < format.endIndex {
            let character = format[index]
            format.formIndex(after: &index)
            guard character == "%", index < format.endIndex else {
                result.append(character)
                continue
            }
            let token = format[index]
            if token == "%" {
                result.append("%")
            } else if let argument = remaining.first {
                switch token {
                case "s", "o", "O":
                    result += argument.consoleText
                case "d", "i":
                    result += argument.numericText(integer: true)
                case "f":
                    result += argument.numericText(integer: false)
                case "c":
                    // CSS is consumed but does not style native inspector output.
                    break
                default:
                    result.append("%")
                    continue
                }
                remaining = remaining.dropFirst()
            } else {
                result.append("%")
                continue
            }
            format.formIndex(after: &index)
        }
        if !remaining.isEmpty {
            result += " " + remaining.map(\.consoleText).joined(separator: " ")
        }
        return result
    }

    func updateRepeatCount(_ count: Int, timestamp: Double?) {
        repeatCount = count
        self.timestamp = timestamp
    }
}

private extension Runtime.RemoteObject {
    func numericText(integer: Bool) -> String {
        if case let .number(number) = value {
            // JavaScript uses fixed notation in this range even when Swift prints an exponent.
            if number == 0 { return "0" }
            if !integer { return Runtime.JSONValue.numberText(number) }
            if abs(number) >= 1e-6 && abs(number) < 1e21 {
                let truncated = number.rounded(.towardZero)
                return truncated == 0 ? "0" : Runtime.JSONValue.numberText(truncated)
            }
        }
        var input = consoleText.drop(while: { $0.isWhitespace || $0 == "\u{feff}" })
        let negative = input.first == "-"
        if negative || input.first == "+" { input = input.dropFirst() }
        let value: Double?
        if integer {
            if input.hasPrefix("0x") || input.hasPrefix("0X") {
                let digits = input.dropFirst(2).prefix(while: \.isHexDigit)
                value = digits.isEmpty ? nil : Double("0x" + digits + "p0")
            } else {
                value = Double(input.prefix { $0.isASCII && $0.isNumber })
            }
        } else if input.hasPrefix("Infinity") {
            value = .infinity
        } else {
            let scanner = Scanner(string: String(input))
            scanner.charactersToBeSkipped = nil
            value = scanner.scanDouble()
        }
        guard let value else { return "NaN" }
        if value == 0 { return "0" }
        return Runtime.JSONValue.numberText(negative ? -value : value)
    }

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
        if number.isInfinite { return number.sign == .minus ? "-Infinity" : "Infinity" }
        if number.isNaN { return "NaN" }
        let value = String(number)
        if value.contains("e"), abs(number) >= 1e-6, abs(number) < 1e21,
           let decimal = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")) {
            return decimal.description
        }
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
