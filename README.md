# WebInspectorKit

![WebInspectorKit preview](Resources/preview.webp)

UIKit Web Inspector for `WKWebView`.

> [!WARNING]
> This package relies on undocumented APIs and runtime behavior, so extra care is needed before using it in App Store-bound projects.

## Features

- DOM tree browsing
- Network request logging
- JavaScript console with live output and command history

## Requirements

- Swift 6.3+
- iOS 18.4+
- macOS 15.4+ on Apple silicon for the non-UI products

## Platform Notes

- The current implementation targets UIKit on iOS.
- AppKit support is planned to be rebuilt separately.
- While an inspector is attached, `WKWebView.navigationDelegate` returns a WebInspectorKit object that forwards the callbacks to your delegate. Set the delegate as usual, and keep your own reference to it instead of reading it back from the web view. Private delegate callbacks are forwarded too, except those that take a completion handler.

## Products

| Product | Use when |
| --- | --- |
| `WebKitRuntime` | You implement native WebKit features and need shared symbol discovery and scoped page access. |
| `WebInspectorKit` | You want the built-in UIKit inspector UI. |
| `WebInspectorDataKit` | You want observable DOM, Network, Console, Runtime, and CSS models for a custom UI. |
| `WebInspectorDataKitTesting` | You want to attach a `WebInspector` to a test proxy and wait for startup in tests. |
| `WebInspectorProxyKit` | You want typed Web Inspector protocol commands and events directly over an inspected `WKWebView`. |
| `WebInspectorProxyKitTesting` | You want a controllable proxy backend and protocol fixtures without the native WebKit bridge. |

## Quick Start

### UIKit

```swift
import UIKit
import WebKit
import WebInspectorKit

final class BrowserViewController: UIViewController {
    private let pageWebView = WKWebView(frame: .zero)

    @objc private func presentInspector() {
        let controller = WebInspectorViewController()
        controller.modalPresentationStyle = .pageSheet
        if let sheet = controller.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.selectedDetentIdentifier = .medium
        }
        controller.inspector.attach(to: pageWebView)
        present(controller, animated: true)
    }
}
```

`attach(to:)` returns immediately, and the inspector fills in as the page's state
arrives. To inspect another web view, call it again; the inspector ends the
current attachment first. Calling it with the web view that is already
inspected does nothing. Dismissing the view controller detaches the inspector
unless `automaticallyDetachesOnDismiss` is `false`.

To keep inspecting while the UI is off screen, keep the `WebInspector` yourself
and create the view controller from it:

```swift
let inspector = WebInspector()
inspector.attach(to: pageWebView)

let controller = WebInspectorViewController(inspector: inspector)
controller.automaticallyDetachesOnDismiss = false
```

Attaching to a loaded page populates Network with the page and frame resources
that WebKit still retains, then continues recording live requests. Restored
resources may have no HTTP status, headers, or timing information. This matches
Web Inspector's resource-tree snapshot; it does not recover every past request.
If the snapshot fails, `inspector.network.resourceTreeError` reports
the failure while live Network recording continues.

## Tabs

By default, the inspector shows DOM, Network, and Console. Pass an explicit list
to choose the panels and their order. Compact layouts also show the Element
tab when you include DOM.

```swift
let controller = WebInspectorViewController(tabs: [.console, .network])
```

In Console, the line along each message shows its level. Errors are red,
warnings are orange, informational messages are blue, debug messages are
purple, and normal logs are gray. Enable Differentiate Without Color in
Accessibility settings to show level names too.

Tap Search to filter by message text, level, or source URL. Touch
and hold text, then drag the selection handles to copy part of a message
or several lines. Scroll up to read earlier output and return to the bottom
to follow new messages.

Tap a line marked ▸ to inspect its objects. Console requests properties or
collection entries when you open an object. Values can change after the
message was logged, and navigation can make an object unavailable. Tap
Load More to fetch another 100 items. WeakMap and WeakSet previews show
up to 100 entries because WebKit can't skip ahead in these collections.

Enter JavaScript at the bottom of Console. Return inserts a new line. Tap the
arrow or press Command-Return to run the expression in the selected Runtime
context. Tap the history button to edit a previous command before running it
again.

You can also add a custom `WebInspectorTab`. Its view controller factory
receives the same inspector as the built-in tabs.

## Custom interfaces

`WebInspector` is usable without the built-in UI. Its domains are observable
objects that hold the models and the commands of the inspected page:

```swift
import WebInspectorDataKit

let inspector = WebInspector()
inspector.attach(to: webView)

inspector.dom.rootNode
inspector.network.requests
inspector.console.messages
try await inspector.runtime.evaluate("document.title")
```

## Native runtime foundation

`WebKitRuntime` is a separate product for native WebKit integrations. It provides
asynchronous C++/linker symbol lookup, image and section validation, shared
successful lookup caching, and scoped access to a `WKWebView`'s native page.
Symbol resolution, typed C++ and Objective-C++ invocation, bounded memory reads, and pointer discovery use [ABIBridge](https://github.com/lynnswap/ABIBridge). WebKit-specific layouts, page-wrapper access, and Inspector protocol adapters remain in WebInspectorKit. It has no Inspector session or UI dependency. Objective-C++ consumers use `WebKitRuntimeObjC.h` from the same product for native page access.

```swift
import WebKitRuntime

let symbol = RuntimeSymbol(
    .cxx("WebKit::WebPageProxy::legacyMainFrameProcessPtrForSwift() const"),
    in: .webKit,
    kind: .function
)
let resolved = try await WebKitRuntime.resolve([symbol])
```

This example resolves an optional private entry point; it does not call it or
guarantee its availability. Consumers own native calling conventions, object
layouts, and IPC schemas. Handle lookup failures for the feature that needs
them. See the `WebKitRuntime` DocC documentation for page lifetime and memory
read contracts.

## Documentation

The DocC workflow publishes [package documentation](https://lynnswap.github.io/WebInspectorKit/documentation/)
to GitHub Pages.

| Document | Purpose |
| --- | --- |
| [Migration Guide](Docs/MIGRATION.md) | Source changes since the last release, for app code. |
| [WebInspectorKit UIKit implementation](Sources/WebInspectorKit/README.md) | UIKit inspector implementation notes and UI/DataKit ownership boundaries. |
| [WebKit Version Mapping](Docs/WebKitVersionMapping.md) | Local notes for mapping iOS WebKit framework versions to public WebKit source refs. |
| [Inspector Integration Fixture](Tools/InspectorFixture/README.md) | Manual verification with Monocly and fixture regression tests. |

## Project Structure

```text
Sources/
  WebInspectorKit/             Public built-in inspector product.
  WebInspectorDataKit/         Observable inspector model product.
  WebInspectorDataKitTesting/  Deterministic DataKit consumer test helpers.
  WebInspectorProxyKit/        Typed protocol proxy product.
  WebInspectorProxyKitTesting/ Controllable proxy test runtime and fixtures.
  WebInspectorUI*/             Shared UIKit resources and DOM, Network, and Console panels.
  WebInspectorNativeBridge*/   Internal Swift/Objective-C++ bridge targets.
  WebKitRuntime*/              Shared native runtime product targets.
Tests/
  WebInspectorNativeBridgeTests/   Native bridge and runtime tests.
  WebInspectorNativeSymbolFixtures/ Native symbol fixtures.
Docs/
  MIGRATION.md                 Source changes since the last release.
  WebKitVersionMapping.md      WebKit runtime/source mapping notes.
```

## License

See [LICENSE](LICENSE).
