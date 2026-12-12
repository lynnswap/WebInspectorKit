#if canImport(UIKit)
import UIKit
import WebInspectorUIBase
import WebInspectorUIConsole

@MainActor
struct ConsoleTabController: WebInspectorTab.BuiltInController {
    let tabID = WebInspectorTab.console.id
    let descriptor = WebInspectorTab.DisplayDescriptor(
        title: WebInspectorTab.console.title,
        image: WebInspectorTab.console.image
    )

    func makeViewController(
        for displayItem: WebInspectorTab.DisplayItem,
        session: WebInspectorSession,
        contentStore: PresentationContentStore,
        layout: WebInspectorTab.HostLayout
    ) -> UIViewController {
        let controller = contentStore.viewController(
            for: .init(tabID: tabID, contentID: "root"),
            contextEpoch: session.interface.contextBoundContentRevision
        ) {
            ConsoleViewController(context: session.context)
        }
        switch layout {
        case .compact:
            controller.navigationItem.centerItemGroups = []
            controller.title = descriptor.title
            return RegularSplitColumnNavigationController(rootViewController: controller, hidesNavigationBar: false)
        case .regular:
            controller.webInspectorDetachFromContainerForReuse()
            controller.title = nil
            return controller
        }
    }
}
#endif
