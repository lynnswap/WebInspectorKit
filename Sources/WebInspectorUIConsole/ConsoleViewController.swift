#if canImport(UIKit)
import UIKit
import WebInspectorDataKit
import WebInspectorUIBase

@MainActor
package final class ConsoleViewController: UIViewController, UISearchResultsUpdating {
    private let console: ConsoleInspector
    private var messageTask: Task<Void, Never>?
    let output = ConsoleOutputView()
#if DEBUG
    var didApplyChangeForTesting: (() -> Void)?
#endif
    private let search = UISearchController(searchResultsController: nil)

    package init(context: WebInspectorContext) {
        console = context.console
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    isolated deinit {
        messageTask?.cancel()
    }

    package override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = webInspectorBackgroundPolicy.backgroundColor
        if #available(iOS 26.0, *) {
            webInspectorRegisterForBackgroundTraitChanges { controller in
                controller.view.backgroundColor = controller.webInspectorBackgroundPolicy.backgroundColor
            }
        }

        definesPresentationContext = true
        search.obscuresBackgroundDuringPresentation = false
        search.searchResultsUpdater = self
        search.searchBar.placeholder = String(
            localized: "console.filter",
            table: "Console",
            bundle: WebInspectorUILocalization.bundle
        )
        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = false

        output.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(output)
        NSLayoutConstraint.activate([
            output.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            output.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            output.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            output.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)
        ])

        let changes = console.messageChanges
        output.apply(.inserted(console.messages))
        messageTask = Task { [weak self] in
            for await change in changes {
                guard let self, !Task.isCancelled else { return }
                output.apply(change)
#if DEBUG
                didApplyChangeForTesting?()
#endif
            }
        }
    }

    package func updateSearchResults(for searchController: UISearchController) {
        output.filter = searchController.searchBar.text ?? ""
    }
}
#endif
