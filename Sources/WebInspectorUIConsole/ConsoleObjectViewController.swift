#if canImport(UIKit)
import Observation
import UIKit
import WebInspectorDataKit
import WebInspectorUIBase

@MainActor
final class ConsoleObjectViewController: UITableViewController {
    private struct Row {
        let name: String
        let value: String?
        let object: RuntimeObject?
    }

    private let context: WebInspectorContext
    private let runtime: RuntimeInspector
    private let objects: [RuntimeObject]
    private var rows: [Row] = []
    private var nextOffset: Int?
    private var pageError: String?
    private var isLimitedPreview = false
    private(set) var loadTask: Task<Void, Never>?

    init(objects: [RuntimeObject], context: WebInspectorContext) {
        self.objects = objects
        self.context = context
        runtime = RuntimeInspector(consoleContext: context)
        super.init(style: .insetGrouped)
        title = objects.count == 1 ? objects.first?.consoleDescription
            : String(localized: "console.objects", table: "Console", bundle: WebInspectorUILocalization.bundle)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "property")
        guard objects.count == 1, let object = objects.first else {
            updateObjectPicker()
            return
        }
        // WebKit skips own-property enumeration for these objects and reports only internal slots.
        if object.subtype?.rawValue == "proxy" || object.subtype?.rawValue == "weakref" {
            showUnavailable()
            return
        }
        guard observeHandle(object) else { return }
        contentUnavailableConfiguration = UIContentUnavailableConfiguration.loading()
        loadPage(of: object, from: 0)
    }

    private func updateObjectPicker() {
        rows = withObservationTracking {
            objects.enumerated().map { index, object in
                let available = object.canRequestProperties
                return Row(
                    name: "[\(index)]", value: available ? object.consoleDescription : nil,
                    object: available ? object : nil
                )
            }
        } onChange: { [weak self] in
            Task { @MainActor in self?.updateObjectPicker() }
        }
        if rows.contains(where: { $0.object != nil }) {
            tableView.reloadData()
        } else {
            showUnavailable()
        }
    }

    private func loadPage(of object: RuntimeObject, from offset: Int) {
        guard loadTask == nil else { return }
        let range = offset..<(offset + 100)
        pageError = nil
        loadTask = Task { [weak self, runtime] in
            defer { self?.loadTask = nil }
            do {
                let page = try await Self.loadRows(for: object, runtime: runtime, range: range)
                guard let self, object.canRequestProperties else { return }
                // The prototype comes with the first response. Keep it after all own properties.
                let insertionIndex = rows.last?.name == "__proto__" ? rows.count - 1 : rows.count
                rows.insert(contentsOf: page.rows, at: insertionIndex)
                isLimitedPreview = page.limited
                nextOffset = page.hasMore ? range.upperBound : nil
                tableView.reloadData()
                if rows.isEmpty {
                    var configuration = UIContentUnavailableConfiguration.empty()
                    configuration.text = String(
                        localized: "console.object.empty", table: "Console", bundle: WebInspectorUILocalization.bundle
                    )
                    contentUnavailableConfiguration = configuration
                } else {
                    contentUnavailableConfiguration = nil
                }
            } catch {
                guard let self else { return }
                if rows.isEmpty || !object.canRequestProperties {
                    showUnavailable(error: object.canRequestProperties ? error : nil)
                } else {
                    pageError = String(describing: error)
                    tableView.reloadData()
                }
            }
        }
    }

    @discardableResult
    private func observeHandle(_ object: RuntimeObject) -> Bool {
        let available = withObservationTracking {
            object.canRequestProperties
        } onChange: { [weak self, weak object] in
            Task { @MainActor in
                guard let object else { return }
                self?.observeHandle(object)
            }
        }
        if !available {
            runtime.discardConsoleResults()
            showUnavailable()
        }
        return available
    }

    private func showUnavailable(error: Error? = nil) {
        rows = []
        nextOffset = nil
        isLimitedPreview = false
        tableView.reloadData()
        var configuration = UIContentUnavailableConfiguration.empty()
        configuration.text = String(
            localized: "console.object.unavailable", table: "Console", bundle: WebInspectorUILocalization.bundle
        )
        configuration.secondaryText = error.map { String(describing: $0) }
        contentUnavailableConfiguration = configuration
    }

    private static func loadRows(
        for object: RuntimeObject, runtime: RuntimeInspector, range: Range<Int>
    ) async throws -> (rows: [Row], hasMore: Bool, limited: Bool) {
        switch object.subtype?.rawValue {
        case "map", "weakmap", "set", "weakset":
            let entries = try await runtime.collectionEntries(of: object, range: range)
            var rows: [Row] = []
            for (offset, entry) in entries.enumerated() {
                let index = range.lowerBound + offset
                let name: String
                if let key = entry.key, key.isInspectable {
                    rows.append(Row(name: "[\(index)].key", value: key.consoleDescription, object: key))
                    name = "[\(index)].value"
                } else {
                    name = entry.key?.consoleDescription ?? "[\(index)]"
                }
                let value = entry.value
                rows.append(Row(
                    name: name,
                    value: value?.consoleDescription,
                    object: value?.isInspectable == true ? value : nil
                ))
            }
            // WebKit ignores fetchStart for weak collections.
            let weakCollection = object.subtype?.rawValue == "weakmap" || object.subtype?.rawValue == "weakset"
            let full = entries.count == range.count
            return (rows, full && !weakCollection, full && weakCollection)
        default:
            let properties = try await runtime.properties(of: object, range: range)
            let rows = properties.map { property in
                Row(
                    name: property.name, value: property.value,
                    object: property.object?.isInspectable == true ? property.object : nil
                )
            }
            let propertyCount = properties.count - (properties.last?.name == "__proto__" ? 1 : 0)
            return (rows, propertyCount >= range.count, false)
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows.count + (nextOffset == nil ? 0 : 1)
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard isLimitedPreview else { return nil }
        return String(localized: "console.objects.preview", table: "Console", bundle: WebInspectorUILocalization.bundle)
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.row == rows.count {
            let cell = UITableViewCell()
            var content = UIListContentConfiguration.subtitleCell()
            content.text = String(localized: "console.objects.more", table: "Console", bundle: WebInspectorUILocalization.bundle)
            content.textProperties.color = .tintColor
            content.secondaryText = pageError
            cell.accessibilityTraits.insert(.button)
            cell.contentConfiguration = content
            return cell
        }
        let row = rows[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "property", for: indexPath)
        var content = UIListContentConfiguration.subtitleCell()
        content.text = row.name
        content.secondaryText = row.value ?? String(
            localized: "console.value.unavailable", table: "Console", bundle: WebInspectorUILocalization.bundle
        )
        cell.contentConfiguration = content
        cell.accessoryType = row.object == nil ? .none : .disclosureIndicator
        cell.selectionStyle = row.object == nil ? .none : .default
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.row == rows.count, let nextOffset, let object = objects.first {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            tableView.cellForRow(at: indexPath)?.accessoryView = spinner
            loadPage(of: object, from: nextOffset)
            return
        }
        guard rows.indices.contains(indexPath.row), let object = rows[indexPath.row].object else { return }
        let detail = ConsoleObjectViewController(objects: [object], context: context)
        navigationController?.pushViewController(detail, animated: true)
    }
}
#endif
