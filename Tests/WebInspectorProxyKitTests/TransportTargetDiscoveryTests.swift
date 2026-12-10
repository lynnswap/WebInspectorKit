import Foundation
import Testing
import WebInspectorTestSupport
@testable import WebInspectorProxyKit

@Test
func targetCreatedAcceptsTheFourFieldWebKitShape() async throws {
    let session = TransportSession(
        backend: FakeTransportBackend()
    )

    await session.receiveRootMessage(#"{"method":"Target.targetCreated","params":{"targetInfo":{"targetId":"page-main","type":"page","isProvisional":false,"isPaused":true}}}"#)

    let record = try #require(await session.snapshot().targetsByID[ProtocolTarget.ID("page-main")])
    #expect(record.kind == .page)
    #expect(record.frameID == nil)
    #expect(record.parentFrameID == nil)
    #expect(record.isProvisional == false)
    #expect(record.isPaused)
}

@Test
func frameNotificationWithoutProcessIdentityKeepsPageCommandsOnThePageTarget() async throws {
    let backend = FakeTransportBackend()
    let session = TransportSession(backend: backend)
    let pageTargetID = ProtocolTarget.ID("page-main")
    let frameTargetID = ProtocolTarget.ID("frame-42")
    await session.receiveRootMessage(
        #"{"method":"Target.targetCreated","params":{"targetInfo":{"targetId":"page-main","type":"page","isProvisional":false,"isPaused":false}}}"#
    )
    await session.receiveRootMessage(
        #"{"method":"Target.targetCreated","params":{"targetInfo":{"targetId":"frame-42","type":"frame","isProvisional":false,"isPaused":false}}}"#
    )

    let frameRecord = try #require(
        await session.snapshot().targetsByID[frameTargetID]
    )
    #expect(frameRecord.kind == .frame)
    #expect(frameRecord.frameID == nil)

    let commands: [(ProtocolDomain, String)] = [
        (.dom, "DOM.getDocument"),
        (.css, "CSS.enable"),
        (.runtime, "Runtime.enable"),
        (.console, "Console.enable"),
        (.network, "Network.enable"),
    ]
    for (domain, method) in commands {
        let sendTask = Task {
            try await session.send(ProtocolCommand(
                domain: domain,
                method: method,
                routing: .octopus(pageTarget: nil)
            ))
        }
        let sent = try await backend.waitForTargetMessage(method: method)
        #expect(sent.targetIdentifier == pageTargetID)
        try await receiveTargetReply(
            session,
            targetID: pageTargetID,
            messageID: testMessageID(sent.message)
        )
        #expect(try await sendTask.value.targetID == pageTargetID)
    }
}

@Test
func processQualifiedFrameTargetSuppliesItsFrameIdentity() async throws {
    let session = TransportSession(
        backend: FakeTransportBackend()
    )

    await session.receiveRootMessage(#"{"method":"Target.targetCreated","params":{"targetInfo":{"targetId":"frame-42-7","type":"frame","frameId":"fake-frame","parentFrameId":"fake-parent","domains":["Network"],"isProvisional":false}}}"#)

    let snapshot = await session.snapshot()
    let record = try #require(snapshot.targetsByID[ProtocolTarget.ID("frame-42-7")])
    #expect(record.kind == .frame)
    #expect(record.frameID == ProtocolFrame.ID("frame-7.42"))
    #expect(record.parentFrameID == nil)
    #expect(snapshot.frameTargetIDsByFrameID[ProtocolFrame.ID("frame-7.42")] == ProtocolTarget.ID("frame-42-7"))
}

@Test
func frameWithOpaqueIdentifierRemainsAddressable() async throws {
    let backend = FakeTransportBackend()
    let session = TransportSession(backend: backend)

    await session.receiveRootMessage(#"{"method":"Target.targetCreated","params":{"targetInfo":{"targetId":"frame-unknown","type":"frame","isProvisional":false,"isPaused":false}}}"#)

    let targetID = ProtocolTarget.ID("frame-unknown")
    let command = Task {
        try await session.send(ProtocolCommand(domain: .dom, method: "DOM.getDocument", routing: .target(targetID)))
    }
    let sent = try await backend.waitForTargetMessage(method: "DOM.getDocument")
    #expect(sent.targetIdentifier == targetID)
    try await receiveTargetReply(session, targetID: targetID, messageID: testMessageID(sent.message))
    #expect(try await command.value.targetID == targetID)
}

private func testMessageID(_ message: String) throws -> UInt64 {
    let object = try JSONSerialization.jsonObject(with: Data(message.utf8))
    let dictionary = try #require(object as? [String: Any])
    return try #require((dictionary["id"] as? NSNumber)?.uint64Value)
}

private func receiveTargetReply(
    _ session: TransportSession,
    targetID: ProtocolTarget.ID,
    messageID: UInt64
) async throws {
    let innerMessage = #"{"id":\#(messageID),"result":{}}"#
    let data = try JSONSerialization.data(withJSONObject: [
        "method": "Target.dispatchMessageFromTarget",
        "params": [
            "targetId": targetID.rawValue,
            "message": innerMessage,
        ],
    ])
    await session.receiveRootMessage(
        try #require(String(data: data, encoding: .utf8))
    )
}
