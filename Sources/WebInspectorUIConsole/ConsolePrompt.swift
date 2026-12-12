#if canImport(UIKit)
import UIKit
import WebInspectorUIBase

@MainActor
final class ConsolePrompt: UIView, UITextViewDelegate {
    let editor = UITextView(usingTextLayoutManager: true)
    private let field = UIVisualEffectView()
    private let placeholder = UILabel()
    private let submit = UIButton(type: .system)
    private let history = UIButton(type: .system)
    private var commands: [String] = []
    private lazy var fieldHeight = field.heightAnchor.constraint(equalToConstant: 40)
    private var lastWidth: CGFloat = 0

    var onSubmit: ((String) -> Void)?
    var evaluating = false {
        didSet { updateControls() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        var historyStyle: UIButton.Configuration
        if #available(iOS 26.0, *) {
            field.effect = UIGlassEffect(style: .regular)
            field.cornerConfiguration = .uniformCorners(radius: .fixed(20))
            historyStyle = .glass()
        } else {
            field.backgroundColor = .secondarySystemBackground
            field.layer.cornerRadius = 20
            field.layer.cornerCurve = .continuous
            historyStyle = .gray()
        }
        historyStyle.image = UIImage(systemName: "clock.arrow.circlepath")
        historyStyle.cornerStyle = .capsule
        historyStyle.contentInsets = .zero
        historyStyle.baseForegroundColor = .label
        history.configuration = historyStyle
        history.accessibilityLabel = String(localized: "console.history", table: "Console", bundle: WebInspectorUILocalization.bundle)
        history.showsMenuAsPrimaryAction = true
        history.menu = UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self else { return completion([]) }
                completion(commands.reversed().map { command in
                    UIAction(title: command) { [weak self] _ in
                        self?.recall(command)
                    }
                })
            }
        ])

        editor.delegate = self
        editor.backgroundColor = .clear
        editor.font = .preferredFont(forTextStyle: .body)
        editor.adjustsFontForContentSizeCategory = true
        editor.textContainerInset = UIEdgeInsets(top: 10, left: 0, bottom: 10, right: 0)
        editor.autocorrectionType = .no
        editor.autocapitalizationType = .none
        editor.smartDashesType = .no
        editor.smartQuotesType = .no
        editor.smartInsertDeleteType = .no
        editor.spellCheckingType = .no
        editor.accessibilityIdentifier = "WebInspector.Console.Input"
        editor.accessibilityLabel = "JavaScript"
        placeholder.text = "JavaScript"
        placeholder.font = editor.font
        placeholder.adjustsFontForContentSizeCategory = true
        placeholder.textColor = .placeholderText
        placeholder.isAccessibilityElement = false

        var action = UIButton.Configuration.filled()
        action.cornerStyle = .capsule
        action.contentInsets = .zero
        action.baseBackgroundColor = .systemBlue
        action.image = UIImage(systemName: "arrow.up")
        action.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 17, weight: .bold)
        submit.configuration = action
        submit.accessibilityIdentifier = "WebInspector.Console.Run"
        submit.accessibilityLabel = String(localized: "console.run", table: "Console", bundle: WebInspectorUILocalization.bundle)
        submit.addTarget(self, action: #selector(runCommand), for: .touchUpInside)

        for view in [history, field, editor, placeholder, submit] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        addSubview(history)
        addSubview(field)
        field.contentView.addSubview(editor)
        field.contentView.addSubview(placeholder)
        field.contentView.addSubview(submit)
        fieldHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            history.leadingAnchor.constraint(equalTo: leadingAnchor),
            history.bottomAnchor.constraint(equalTo: bottomAnchor),
            history.widthAnchor.constraint(equalToConstant: 40),
            history.heightAnchor.constraint(equalToConstant: 40),
            field.leadingAnchor.constraint(equalTo: history.trailingAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: trailingAnchor),
            field.topAnchor.constraint(equalTo: topAnchor),
            field.bottomAnchor.constraint(equalTo: bottomAnchor),
            fieldHeight,
            editor.leadingAnchor.constraint(equalTo: field.contentView.leadingAnchor, constant: 11),
            editor.trailingAnchor.constraint(equalTo: submit.leadingAnchor, constant: -5),
            editor.topAnchor.constraint(equalTo: field.contentView.topAnchor),
            editor.bottomAnchor.constraint(equalTo: field.contentView.bottomAnchor),
            placeholder.leadingAnchor.constraint(equalTo: editor.leadingAnchor, constant: 5),
            placeholder.centerYAnchor.constraint(equalTo: editor.centerYAnchor),
            placeholder.trailingAnchor.constraint(lessThanOrEqualTo: editor.trailingAnchor),
            submit.trailingAnchor.constraint(equalTo: field.contentView.trailingAnchor, constant: -6),
            submit.bottomAnchor.constraint(equalTo: field.contentView.bottomAnchor, constant: -6),
            submit.widthAnchor.constraint(equalToConstant: 38),
            submit.heightAnchor.constraint(equalToConstant: 28)
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: ConsolePrompt, _) in
            view.updateHeight()
        }
        updateControls()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if lastWidth != editor.bounds.width {
            lastWidth = editor.bounds.width
            updateHeight()
        }
    }

    private func updateHeight() {
        let width = editor.bounds.width
        guard width > 0 else { return }
        let height = ceil(editor.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        let limit = ceil((editor.font?.lineHeight ?? 20) * 5) + 20
        fieldHeight.constant = min(max(height, 40), limit)
    }

    func textViewDidChange(_ textView: UITextView) {
        updateControls()
        updateHeight()
    }

    private func updateControls() {
        let empty = editor.text.isEmpty
        placeholder.isHidden = !empty
        history.isEnabled = !commands.isEmpty
        submit.isHidden = empty && !evaluating
        submit.isEnabled = !evaluating && !editor.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        submit.configuration?.showsActivityIndicator = evaluating
    }

    private func recall(_ command: String) {
        editor.becomeFirstResponder()
        editor.selectAll(nil)
        editor.insertText(command)
        textViewDidChange(editor)
    }

    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(input: "\r", modifierFlags: .command, action: #selector(runCommand))]
    }

    @objc func runCommand() {
        guard !evaluating, editor.markedTextRange == nil, let command = editor.text,
              !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if commands.last?.utf8.elementsEqual(command.utf8) != true { commands.append(command) }
        editor.text = ""
        textViewDidChange(editor)
        onSubmit?(command)
    }
}
#endif
