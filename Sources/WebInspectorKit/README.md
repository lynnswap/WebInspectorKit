# WebInspectorKit

WebInspectorKit declares the public UIKit inspector API and owns the root
controllers, the presentation state of an inspector, and custom tabs. App code imports
`WebInspectorKit`; custom inspector UIs can use `WebInspectorDataKit` or
`WebInspectorProxyKit` directly.

This README is target orientation only. Generate DocC documentation from the
package for symbol-level details.

## Main Areas

- `WebInspectorViewController`: Public built-in inspector root controller. It
  presents a DataKit `WebInspector`.
- `WebInspectorSession`: Internal presentation state that an inspector keeps
  for the built-in UI: tabs and selection, the inferred page style, and the
  root presentations that decide when the inspector is detached.
- `PresentationContentStore`: Root-controller-owned cache for tab controllers
  and the Network panel model. It is never shared through a session.
- `Containers`: Host and wrapper view controllers for compact tab and regular
  split presentation.
- `Tabs`: Public tab API, layout-specific display item projection, content
  cache, and content factory.
- `WebInspectorUIConsole`: Live console output, filtering, command history, and JavaScript evaluation.
- `WebInspectorUIDOM`: Built-in DOM content and DOM-specific navigation items.
- `WebInspectorUINetwork`: Built-in Network containers, request list, detail UI,
  and body previews, including syntax rendering.
- `WebInspectorUIBase`: Shared UIKit support and localization resources.

The visible UI is native UIKit/TextKit2. Compact width uses tab navigation;
regular width uses split presentation.

## Data Flow

The app attaches and detaches the `WebInspector`. Its `WebInspectorSession`
follows the inspector from one attachment to the next and evicts tab content
that was built for the previous one. DOM, Network, and Console controllers observe
DataKit models and submit DataKit commands. Each `WebInspectorViewController`
owns its presentation content so two roots presenting one inspector cannot
reparent or retire each other's view controllers.

The UI must not own native bridge objects, protocol envelopes,
`TransportSession`, or `TransportBackend` directly. Protocol implementation is
ProxyKit-owned. Semantic inspector state is DataKit-owned. Presentation state is
UI-owned.

## UI-Owned State

UIKit controllers may keep only local presentation state:

- selected tab and split layout state
- scroll position
- TextKit2 fragment/view cache
- active find text and transient find UI state
- list selection presentation
- DOM row expansion/collapse state
- keyboard command registration and first-responder routing

Do not add UI mirrors for copied DOM nodes, copied network requests, protocol
target registries, or transport lifecycle.

## Testing

UI tests should verify UIKit behavior at the UI/DataKit boundary:

- root controller presentation lifecycle and when it detaches the inspector
- compact and regular controller containment
- DOM row expansion, selection reveal, hover/click highlight affordances, and
  keyboard commands
- Network request list topology, selection, detail presentation, and lazy body
  loading
- custom tab construction and lifecycle
