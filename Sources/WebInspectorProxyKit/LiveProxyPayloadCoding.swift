import Foundation

/// WebKit sends some identifiers as either a string or an integer.
struct ProtocolIdentifier: Decodable {
    let stringValue: String

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let string = try? container.decode(String.self) {
            stringValue = string
        } else {
            stringValue = String(try container.decode(Int.self))
        }
    }
}

struct DOMNodeIDPayload: Decodable {
    let nodeId: ProtocolIdentifier
}

func liveProxyDecode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
    try JSONDecoder().decode(type, from: data)
}
