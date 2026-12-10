package enum ProtocolTarget {}
package enum ProtocolFrame {}
package enum RuntimeContext {}

package extension ProtocolTarget {
    struct ID: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible {
        package let rawValue: String

        package init(_ rawValue: String) {
            self.rawValue = rawValue
        }

        package init(rawValue: String) {
            self.rawValue = rawValue
        }

        /// The frame and process identifiers carried by a process-qualified frame target.
        package var processQualifiedFrameID: ProtocolFrame.ID? {
            let prefix = "frame-"
            guard rawValue.hasPrefix(prefix) else {
                return nil
            }
            let components = rawValue
                .dropFirst(prefix.count)
                .split(separator: "-", omittingEmptySubsequences: false)
                .map(String.init)
            guard components.count == 2,
                  let frameValue = UInt64(components[0]),
                  String(frameValue) == components[0],
                  let processValue = UInt64(components[1]),
                  String(processValue) == components[1]
            else {
                return nil
            }
            return ProtocolFrame.ID("frame-\(processValue).\(frameValue)")
        }

        package var description: String {
            rawValue
        }
    }
}

package extension ProtocolFrame {
    struct ID: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible {
        package let rawValue: String

        package init(_ rawValue: String) {
            self.rawValue = rawValue
        }

        package init(rawValue: String) {
            self.rawValue = rawValue
        }

        package var description: String {
            rawValue
        }
    }
}

extension RuntimeContext {
    package struct ID: RawRepresentable, Hashable, Codable, Sendable {
        package let rawValue: Int

        package init(_ rawValue: Int) {
            self.rawValue = rawValue
        }

        package init(rawValue: Int) {
            self.rawValue = rawValue
        }
    }
}

package extension ProtocolTarget {
    enum Kind: Equatable, Sendable {
        case page
        case frame
        case worker
        case serviceWorker
        case other(String)

        package init(protocolType: String) {
            switch protocolType {
            case "page", "web-page":
                self = .page
            case "frame":
                self = .frame
            case "worker":
                self = .worker
            case "service-worker":
                self = .serviceWorker
            default:
                self = .other(protocolType)
            }
        }
    }
}

package extension ProtocolTarget {
    struct Record: Equatable, Sendable {
        package var id: ID
        package var kind: Kind
        package var frameID: ProtocolFrame.ID?
        package var parentFrameID: ProtocolFrame.ID?
        package var isProvisional: Bool
        package var isPaused: Bool

        package init(
            id: ID,
            kind: Kind,
            frameID: ProtocolFrame.ID? = nil,
            parentFrameID: ProtocolFrame.ID? = nil,
            isProvisional: Bool = false,
            isPaused: Bool = false
        ) {
            self.id = id
            self.kind = kind
            self.frameID = frameID
            self.parentFrameID = parentFrameID
            self.isProvisional = isProvisional
            self.isPaused = isPaused
        }
    }
}
