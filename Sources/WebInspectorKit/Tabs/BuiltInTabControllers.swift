#if canImport(UIKit)
import UIKit
import WebInspectorUIBase

extension WebInspectorTab {
    @MainActor
    protocol BuiltInController {
        var tabID: WebInspectorTab.ID { get }
        var descriptor: WebInspectorTab.DisplayDescriptor { get }

        func displayItems(for layout: WebInspectorTab.HostLayout) -> [WebInspectorTab.DisplayItem]
        func descriptor(for displayItem: WebInspectorTab.DisplayItem) -> WebInspectorTab.DisplayDescriptor?
        func contentKeys(
            for layout: WebInspectorTab.HostLayout,
            displayItem: WebInspectorTab.DisplayItem
        ) -> [WebInspectorTab.ContentKey]
        func makeViewController(
            for displayItem: WebInspectorTab.DisplayItem,
            session: WebInspectorSession,
            contentStore: PresentationContentStore,
            layout: WebInspectorTab.HostLayout
        ) -> UIViewController
    }
}

extension WebInspectorTab.BuiltInController {
    func displayItems(for layout: WebInspectorTab.HostLayout) -> [WebInspectorTab.DisplayItem] {
        [.tab(tabID)]
    }

    func descriptor(for displayItem: WebInspectorTab.DisplayItem) -> WebInspectorTab.DisplayDescriptor? {
        guard displayItem == .tab(tabID) else {
            return nil
        }
        return descriptor
    }

    func contentKeys(
        for layout: WebInspectorTab.HostLayout,
        displayItem: WebInspectorTab.DisplayItem
    ) -> [WebInspectorTab.ContentKey] {
        [WebInspectorTab.ContentKey(tabID: tabID, contentID: "root")]
    }
}

extension WebInspectorTab {
    @MainActor
    struct BuiltInCatalog {
        private let domController = DOMTabController()
        private let consoleController = ConsoleTabController()
        private let networkController = NetworkTabController()

        init() {}

        func controller(for tab: WebInspectorTab) -> (any WebInspectorTab.BuiltInController)? {
            guard let builtIn = tab.builtIn else {
                return nil
            }
            return controller(for: builtIn)
        }

        func controller(for builtIn: WebInspectorTab.BuiltIn) -> any WebInspectorTab.BuiltInController {
            switch builtIn {
            case .dom:
                domController
            case .network:
                networkController
            case .console:
                consoleController
            }
        }
    }
}

extension WebInspectorTab {
    @MainActor
    enum ContentFactory {
        private static let catalog = WebInspectorTab.BuiltInCatalog()

        static func makeViewController(
            for tab: WebInspectorTab,
            session: WebInspectorSession,
            contentStore: PresentationContentStore,
            hostLayout: WebInspectorTab.HostLayout
        ) -> UIViewController {
            makeViewController(
                for: .tab(tab.id),
                session: session,
                contentStore: contentStore,
                hostLayout: hostLayout,
                tabs: session.interface.tabs
            )
        }

        static func makeViewController(
            for displayItem: WebInspectorTab.DisplayItem,
            session: WebInspectorSession,
            contentStore: PresentationContentStore,
            hostLayout: WebInspectorTab.HostLayout
        ) -> UIViewController {
            makeViewController(
                for: displayItem,
                session: session,
                contentStore: contentStore,
                hostLayout: hostLayout,
                tabs: session.interface.tabs
            )
        }

        static func makeViewController(
            for displayItem: WebInspectorTab.DisplayItem,
            session: WebInspectorSession,
            contentStore: PresentationContentStore,
            hostLayout: WebInspectorTab.HostLayout,
            tabs: [WebInspectorTab]
        ) -> UIViewController {
            if case .domElement = displayItem {
                return catalog.controller(for: WebInspectorTab.BuiltIn.dom).makeViewController(
                    for: displayItem,
                    session: session,
                    contentStore: contentStore,
                    layout: hostLayout
                )
            }

            let tabID: WebInspectorTab.ID
            switch displayItem {
            case let .tab(id), let .customTab(id):
                tabID = id
            case .domElement:
                return UIViewController()
            }

            guard let tab = tabs.first(where: { $0.id == tabID }) else {
                return UIViewController()
            }

            if case let .custom(content) = tab.content {
                let viewController = contentStore.viewController(
                    for: customContentKey(for: tab),
                    contextEpoch: session.interface.contextBoundContentRevision
                ) {
                    guard let inspector = session.inspector else {
                        return UIViewController()
                    }
                    return content.makeViewController(inspector)
                }
                switch hostLayout {
                case .compact:
                    viewController.webInspectorDetachFromContainerForReuse()
                    return viewController
                case .regular:
                    return RegularSplitRootViewController(contentViewController: viewController)
                }
            }

            guard let controller = catalog.controller(for: tab) else {
                return UIViewController()
            }

            return controller.makeViewController(
                for: displayItem,
                session: session,
                contentStore: contentStore,
                layout: hostLayout
            )
        }

        static func contentKeys(
            for hostLayout: WebInspectorTab.HostLayout,
            displayItem: WebInspectorTab.DisplayItem,
            tabs: [WebInspectorTab]
        ) -> [WebInspectorTab.ContentKey] {
            if case .domElement = displayItem {
                return catalog.controller(for: WebInspectorTab.BuiltIn.dom).contentKeys(
                    for: hostLayout,
                    displayItem: displayItem
                )
            }

            let tabID: WebInspectorTab.ID
            switch displayItem {
            case let .tab(id), let .customTab(id):
                tabID = id
            case .domElement:
                return []
            }

            guard let tab = tabs.first(where: { $0.id == tabID }) else {
                return []
            }

            guard let controller = catalog.controller(for: tab) else {
                return [customContentKey(for: tab)]
            }

            return controller.contentKeys(
                for: hostLayout,
                displayItem: displayItem
            )
        }

        private static func customContentKey(for tab: WebInspectorTab) -> WebInspectorTab.ContentKey {
            WebInspectorTab.ContentKey(tabID: tab.id, contentID: "root")
        }
    }
}
#endif
