import Foundation
import WebKit
import WebInspectorNativeBridgeObjC

package typealias NativeInspectorBridgeError = WebInspectorNativeBridgeObjC.WebInspectorNativeBridgeError

@MainActor
package final class NativeInspectorBridge {
    package var messageHandler: ((String) -> Void)? {
        get { objcBridge.messageHandler }
        set { objcBridge.messageHandler = newValue }
    }

    package var fatalFailureHandler: ((String) -> Void)? {
        get { objcBridge.fatalFailureHandler }
        set { objcBridge.fatalFailureHandler = newValue }
    }

    package var webContentProcessTerminationHandler: (() -> Void)? {
        get { objcBridge.webContentProcessTerminationHandler }
        set { objcBridge.webContentProcessTerminationHandler = newValue }
    }

    private let objcBridge: WebInspectorNativeBridgeObjC.WebInspectorNativeBridge

    package init(webView: WKWebView) {
        objcBridge = WebInspectorNativeBridgeObjC.WebInspectorNativeBridge(webView: webView)
    }

    package func attach(with resolvedSymbols: NativeInspectorResolvedSymbols) throws {
        try unsafe resolvedSymbols.withObjCSymbols { symbols in
            try unsafe objcBridge.attach(with: symbols)
        }
    }

    package func sendJSONString(_ message: String) throws {
        try objcBridge.sendJSONString(message)
    }

    package func detach() {
        objcBridge.detach()
    }

    func handleFrontendMessageForTesting(_ message: String) {
        WebInspectorNativeDeliverFrontendMessageForTesting(objcBridge, message)
    }
}
