import Testing
import WebInspectorDataKit
import WebInspectorProxyKit
import WebInspectorProxyKitTesting

@MainActor
@Test
func fakeBackendDrivesDataKitDOMNetworkAndRuntimeContracts() async throws {
    let runtime = try await WebInspectorProxyTestRuntime.start()
    let owner = ContractDataKitActor(runtime: runtime)
    do {
        try await owner.assertFakeBackendDrivesDOMNetworkAndRuntimeContracts()
    } catch {
        await owner.close()
        throw error
    }
    await owner.close()
}

@MainActor
@Test
func pageEnableFailureIsReportedWhileDOMRemainsAvailable() async throws {
    let runtime = try await WebInspectorProxyTestRuntime.start()
    let owner = ContractDataKitActor(runtime: runtime)
    let failure = WebInspectorProxyError.commandFailed(
        domain: "Page",
        method: "enable",
        message: "Page domain unavailable"
    )

    do {
        try await owner.start(pageEnableFailure: failure)
        #expect(owner.inspector.initializationErrors == ["Page": failure])
        #expect(owner.inspector.dom.rootNode?.nodeName == "#document")
    } catch {
        await owner.close()
        throw error
    }
    await owner.close()
}
