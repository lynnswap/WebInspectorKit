#if canImport(UIKit)
import UIKit
import WebInspectorDataKit
import WebInspectorUIBase

/// A tab shown by the built-in WebInspectorKit UI.
///
/// Use the built-in ``dom``, ``network``, and ``console`` tabs, or create a custom tab backed
/// by a UIKit view controller factory.
///
/// Example:
///
/// ```swift
/// let customTab = WebInspectorTab(
///     id: "app_log",
///     title: "App Log",
///     systemImage: "terminal"
/// ) { inspector in
///     AppLogViewController(inspector: inspector)
/// }
///
/// let inspector = WebInspectorViewController(
///     tabs: [.dom, .network, .console, customTab]
/// )
/// ```
@MainActor
public struct WebInspectorTab: Equatable, Hashable, Identifiable {
    /// Stable identity type for an inspector tab.
    public typealias ID = String

    /// Stable tab identity.
    public let id: ID

    /// Display title used by tab UI.
    public let title: String

    /// Optional tab image.
    public let image: UIImage?
    let content: Content

    enum BuiltIn: Hashable {
        case dom
        case network
        case console
    }

    @MainActor
    struct CustomContent {
        let makeViewController: @MainActor (WebInspector) -> UIViewController
    }

    enum Content {
        case builtIn(BuiltIn)
        case custom(CustomContent)
    }

    var builtIn: BuiltIn? {
        guard case let .builtIn(builtIn) = content else {
            return nil
        }
        return builtIn
    }

    /// Compares tabs by their stable identity.
    public static nonisolated func == (lhs: WebInspectorTab, rhs: WebInspectorTab) -> Bool {
        lhs.id == rhs.id
    }

    /// Hashes the tab identity.
    public nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    private init(
        id: ID,
        title: String,
        image: UIImage?,
        builtIn: BuiltIn
    ) {
        self.id = id
        self.title = title
        self.image = image
        self.content = .builtIn(builtIn)
    }

    /// Creates an app-provided inspector tab backed by a UIKit view controller.
    ///
    /// The factory receives the inspector that the view controller presents,
    /// so the tab can read its domains. It is called the first time the tab
    /// content is needed by a view controller. WebInspectorKit caches the
    /// returned controller for the tab ID and reuses it across compact and
    /// regular presentations.
    public init(
        id: ID,
        title: String,
        image: UIImage? = nil,
        makeViewController: @escaping @MainActor (_ inspector: WebInspector) -> UIViewController
    ) {
        self.id = id
        self.title = title
        self.image = image
        self.content = .custom(CustomContent(makeViewController: makeViewController))
    }

    /// Creates an app-provided inspector tab using an SF Symbols image name.
    public init(
        id: ID,
        title: String,
        systemImage: String,
        makeViewController: @escaping @MainActor (_ inspector: WebInspector) -> UIViewController
    ) {
        self.init(
            id: id,
            title: title,
            image: UIImage(systemName: systemImage),
            makeViewController: makeViewController
        )
    }

    /// Built-in DOM inspector tab.
    public static let dom = WebInspectorTab(
        id: "webinspector_dom",
        title: String(
            localized: "inspector.tab.dom",
            defaultValue: "DOM",
            bundle: WebInspectorUILocalization.bundle
        ),
        image: UIImage(systemName: "chevron.left.forwardslash.chevron.right"),
        builtIn: .dom
    )

    /// Built-in Network inspector tab.
    public static let network = WebInspectorTab(
        id: "webinspector_network",
        title: String(
            localized: "inspector.tab.network",
            defaultValue: "Network",
            bundle: WebInspectorUILocalization.bundle
        ),
        image: UIImage(systemName: "waveform.path.ecg.rectangle"),
        builtIn: .network
    )

    /// Built-in JavaScript console for the inspected page.
    public static let console = WebInspectorTab(
        id: "webinspector_console",
        title: String(
            localized: "inspector.tab.console",
            table: "Console",
            bundle: WebInspectorUILocalization.bundle
        ),
        image: UIImage(systemName: "terminal"),
        builtIn: .console
    )
}
#endif
