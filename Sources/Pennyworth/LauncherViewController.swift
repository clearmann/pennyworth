import AppKit
import Carbon

/// AppKit presentation; search and execution state live in LauncherModel.
@MainActor final class LauncherViewController: NSViewController {
    static let panelSize = NSSize(width: 680, height: 420)
    private let model: LauncherModel
    private let searchField = PanelSearchTextField()
    private lazy var headerView = SearchHeaderView(
        symbolName: "magnifyingglass",
        searchField: searchField,
        showsSettingsButton: true
    )
    private let tableView = LauncherResultsTableView()
    private let status = PanelSecondaryLabel(text: "")
    private lazy var footerView = StatusFooterView(statusLabel: status, showsSettingsHint: true)
    private let scrollView = NSScrollView()
    private var scrollTopConstraint: NSLayoutConstraint?
    private var scrollBottomConstraint: NSLayoutConstraint?
    private let iconCache = NSCache<NSURL, NSImage>()
    private var rendering = false
    var onDismiss: (() -> Void)?
    var onSettings: (() -> Void)?
    var onHeightChanged: ((CGFloat) -> Void)?

    init(model: LauncherModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
        model.onChange = { [weak self] in self?.render() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let effect = FloatingPanelRootView(frame: NSRect(origin: .zero, size: Self.panelSize))
        view = effect
        configureSearch()
        configureTable()
        status.setAccessibilityIdentifier("launcher.status")
        headerView.settingsButton.onTap = { [weak self] in self?.onSettings?() }
        footerView.onSettingsTap = { [weak self] in self?.onSettings?() }
        footerView.onDismissTap = { [weak self] in self?.onDismiss?() }
        [headerView, scrollView, footerView].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            effect.addSubview($0)
        }
        let topConstraint = scrollView.topAnchor.constraint(equalTo: headerView.bottomAnchor)
        let bottomConstraint = scrollView.bottomAnchor.constraint(equalTo: footerView.topAnchor)
        scrollTopConstraint = topConstraint
        scrollBottomConstraint = bottomConstraint
        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: effect.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            topConstraint,
            scrollView.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            bottomConstraint,
            footerView.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            footerView.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            footerView.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        render()
    }

    private func configureSearch() {
        searchField.placeholderString = L10n.tr("launcher.search_placeholder")
        searchField.delegate = self
        searchField.setAccessibilityLabel(L10n.tr("launcher.search_accessibility"))
        searchField.setAccessibilityIdentifier("launcher.query")
    }

    private func configureTable() {
        FloatingPanelChrome.configureResultsTable(
            tableView,
            in: scrollView,
            columnIdentifier: "result",
            width: Self.panelSize.width,
            accessibilityLabel: L10n.tr("launcher.results_accessibility")
        )
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(execute)
    }

    func prepareForPresentation(reset: Bool = true) {
        _ = view
        if reset {
            searchField.stringValue = ""
            model.beginSession()
        } else {
            render()
        }
    }

    func focusSearchField(reset: Bool = true) {
        prepareForPresentation(reset: reset)
        view.window?.makeFirstResponder(searchField)
    }

    private func render() {
        guard isViewLoaded else { return }
        rendering = true
        defer { rendering = false }

        searchField.isEditable = !model.isExecuting
        status.stringValue = model.isExecuting ? L10n.tr("launcher.executing") : model.snapshot.message
        updateHeaderBadge()
        tableView.reloadData()

        let results = model.snapshot.results
        let hasResults = !results.isEmpty
        let hasStatusMessage = model.isExecuting
            || !model.query.isEmpty
            || (!model.snapshot.message.isEmpty && model.snapshot.message != SearchSnapshot.empty.message)
        let showsFooter = hasResults || hasStatusMessage

        scrollView.isHidden = !hasResults
        scrollTopConstraint?.constant = hasResults ? PennyworthTheme.listVerticalPadding / 2 : 0
        scrollBottomConstraint?.constant = hasResults ? -PennyworthTheme.listVerticalPadding / 2 : 0
        headerView.showsBottomDivider = hasResults
        footerView.showsTopDivider = showsFooter
        footerView.setCollapsed(!showsFooter)

        if let index = results.firstIndex(where: { $0.id == model.selectedID }) {
            tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            tableView.scrollRowToVisible(index)
        } else {
            tableView.deselectAll(nil)
        }

        let targetHeight: CGFloat
        if hasResults {
            targetHeight = PennyworthTheme.expandedChromeHeight
                + CGFloat(min(results.count, 7)) * PennyworthTheme.rowHeight
        } else if showsFooter {
            targetHeight = PennyworthTheme.statusOnlyPanelHeight
        } else {
            targetHeight = PennyworthTheme.collapsedPanelHeight
        }
        onHeightChanged?(targetHeight)
    }

    @objc private func execute() { model.executeSelected() }

    private func updateHeaderBadge() {
        guard !model.query.isEmpty,
              let active = model.snapshot.results.first(where: { $0.id == model.selectedID }) ?? model.snapshot.results.first else {
            headerView.badge.update(text: "", style: .accent)
            headerView.settingsButton.isHidden = false
            return
        }
        let badgeText: String
        switch active.action {
        case .copyText: badgeText = L10n.tr("launcher.badge.calculator")
        case .openFile, .revealFile: badgeText = L10n.tr("launcher.badge.files")
        case .openURL:
            badgeText = active.id.hasPrefix("bookmark:")
                ? L10n.tr("launcher.badge.bookmarks")
                : L10n.tr("launcher.badge.web")
        case .startScreenshot, .pinClipboardImage: badgeText = L10n.tr("launcher.badge.screenshot")
        case .openApplication:
            headerView.badge.update(text: "", style: .accent)
            headerView.settingsButton.isHidden = false
            return
        }
        headerView.badge.update(text: badgeText, style: .accent)
        headerView.settingsButton.isHidden = true
    }
}

extension LauncherViewController: NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        if let editor = searchField.currentEditor() as? NSTextView, editor.hasMarkedText() { return }
        model.updateQuery(searchField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch selector {
        case #selector(NSResponder.moveDown(_:)): model.moveSelection(by: 1)
        case #selector(NSResponder.moveUp(_:)): model.moveSelection(by: -1)
        case #selector(NSResponder.insertNewline(_:)): execute()
        case #selector(NSResponder.cancelOperation(_:)): onDismiss?()
        default: return false
        }
        return true
    }
}

extension LauncherViewController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { model.snapshot.results.count }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !rendering, model.snapshot.results.indices.contains(tableView.selectedRow) else { return }
        model.select(model.snapshot.results[tableView.selectedRow].id)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let result = model.snapshot.results[row]
        let identifier = NSUserInterfaceItemIdentifier("ResultCell")
        let cell = (tableView.makeView(withIdentifier: identifier, owner: nil) as? ResultCellView)
            ?? ResultCellView(identifier: identifier)
        var icon = NSImage(systemSymbolName: result.symbol, accessibilityDescription: nil)
        if let url = result.fileURL {
            icon = iconCache.object(forKey: url as NSURL) ?? NSWorkspace.shared.icon(forFile: url.path)
            if let icon { iconCache.setObject(icon, forKey: url as NSURL) }
        }
        cell.configure(
            result,
            icon: icon,
            selected: result.id == model.selectedID,
            usesSymbolBackground: result.fileURL == nil
        )
        return cell
    }
}

private final class LauncherResultsTableView: NSTableView {
    override func keyDown(with event: NSEvent) {
        guard event.keyCode == UInt16(kVK_Return) || event.keyCode == UInt16(kVK_ANSI_KeypadEnter) else {
            super.keyDown(with: event)
            return
        }
        if let doubleAction { sendAction(doubleAction, to: target) }
    }
}
