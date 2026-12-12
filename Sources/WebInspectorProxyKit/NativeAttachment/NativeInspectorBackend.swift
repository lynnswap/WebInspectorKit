import Foundation
import WebKit
import WebInspectorNativeBridge

@MainActor
package final class NativeInspectorBackend: TransportBackend {
    // The native bridge holds only a weak reference to its web view.
    private let webView: WKWebView
    private var bridge: NativeInspectorBridge?

    init(webView: WKWebView) {
        self.webView = webView
    }

    func attach(
        with symbols: NativeInspectorResolvedSymbols,
        receiver: TransportReceiver,
        fatalFailureHandler: @escaping @Sendable (String) -> Void
    ) throws {
        let bridge = NativeInspectorBridge(webView: webView)
        bridge.messageHandler = receiver.receive
        bridge.fatalFailureHandler = fatalFailureHandler
        bridge.webContentProcessTerminationHandler = receiver.currentPageProcessDidTerminate
        try bridge.attach(with: symbols)
        self.bridge = bridge
    }

    package func sendJSONString(_ message: String) async throws {
        guard let bridge else {
            throw TransportSession.Error.transportClosed
        }
        do {
            try bridge.sendJSONString(message)
        } catch let error as NativeInspectorBridgeError where error.code == .attachmentInvalidated {
            throw TransportSession.Error.nativeAttachmentInvalidated(error.localizedDescription)
        }
    }

    package func detach() async {
        bridge?.detach()
        bridge = nil
    }
}
