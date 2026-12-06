import AppKit
import Quartz

final class ShelfWindowController: NSWindowController, NSDraggingSource, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let width: CGFloat = 280
    private static let maxVisibleRows = 6

    private(set) var items: [ShelfItem] = []
    private var selection = Set<ObjectIdentifier>()
    private var selectionAnchor: ShelfItem?
    private var listExpanded = false
    private var draggedItems: [ShelfItem] = []
    private var quickLookItems: [ShelfItem] = []
    private var pendingImports = 0

    /// Set for shelves summoned by a shake; cleared as soon as anything lands on it.
    var createdByShake = false
    var onClose: ((ShelfWindowController) -> Void)?

    let rootView = ShelfRootView(frame: NSRect(x: 0, y: 0, width: ShelfWindowController.width, height: 180))
    private lazy var closeButton = IconButton(symbol: "xmark", label: "Закрыть полку", target: self, action: #selector(closeShelf))
    private lazy var menuButton = IconButton(symbol: "ellipsis.circle", label: "Действия", target: self, action: #selector(showActionsMenu(_:)))
    private lazy var chevronButton = IconButton(symbol: "chevron.down", label: "Показать список", target: self, action: #selector(toggleList))
    private let titleLabel = NSTextField(labelWithString: "")
    private let placeholder = NSView()
    private let stackView = StackPreviewView()
    private let captionLabel = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private let listSeparator = ShelfWindowController.separator()
    private let footerSeparator = ShelfWindowController.separator()
    private let listView = FlippedView()
    private var rowViews: [ItemRowView] = []

    var isEmpty: Bool { items.isEmpty }
    var hasPendingImports: Bool { pendingImports > 0 }

    init() {
        let panel = ShelfPanel(contentRect: rootView.frame)
        super.init(window: panel)
        panel.contentView = rootView
        rootView.controller = self
        stackView.controller = self
        buildViews()
        reload()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Building

    private func buildViews() {
        let W = Self.width
        // Header like VolumeMixer: bold title on the left, icon buttons on the right.
        menuButton.frame = NSRect(x: W - 66, y: 8, width: IconButton.size, height: IconButton.size)
        closeButton.frame = NSRect(x: W - 36, y: 8, width: IconButton.size, height: IconButton.size)

        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .left
        titleLabel.frame = NSRect(x: 14, y: 12, width: W - 90, height: 18)

        // Empty state.
        placeholder.wantsLayer = true
        let dash = CAShapeLayer()
        dash.strokeColor = NSColor.secondaryLabelColor.withAlphaComponent(0.4).cgColor
        dash.fillColor = nil
        dash.lineDashPattern = [6, 4]
        dash.lineWidth = 1.5
        placeholder.layer?.addSublayer(dash)
        let icon = PassiveImageView(frame: .zero)
        icon.image = NSImage(systemSymbolName: "tray.and.arrow.down", accessibilityDescription: nil)!
            .withSymbolConfiguration(.init(pointSize: 30, weight: .light))!
        icon.contentTintColor = .secondaryLabelColor
        icon.frame = NSRect(x: 0, y: 26, width: W - 24, height: 40)
        let hint = NSTextField(labelWithString: "Перетащите сюда")
        hint.font = .systemFont(ofSize: 12, weight: .medium)
        hint.textColor = .secondaryLabelColor
        hint.alignment = .center
        hint.frame = NSRect(x: 0, y: 74, width: W - 24, height: 18)
        placeholder.addSubview(icon)
        placeholder.addSubview(hint)
        placeholder.frame = NSRect(x: 12, y: 42, width: W - 24, height: 112)
        dash.path = CGPath(roundedRect: placeholder.bounds.insetBy(dx: 1, dy: 1), cornerWidth: 10, cornerHeight: 10, transform: nil)
        // Placeholder isn't flipped: put the icon above the hint.
        icon.frame.origin.y = 50
        hint.frame.origin.y = 22

        captionLabel.font = .systemFont(ofSize: 11)
        captionLabel.textColor = .secondaryLabelColor
        captionLabel.alignment = .left
        captionLabel.lineBreakMode = .byTruncatingMiddle

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.documentView = listView

        [closeButton, titleLabel, menuButton, placeholder, stackView, listSeparator, scrollView, footerSeparator,
         captionLabel, chevronButton]
            .forEach(rootView.addSubview)
    }

    private static func separator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        return box
    }

    // MARK: - Showing

    func show(centeredAt point: NSPoint) {
        guard let window else { return }
        let size = window.frame.size
        var origin = NSPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
            origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        }
        window.setFrameOrigin(origin)
        window.orderFrontRegardless()
    }

    @objc func closeShelf() {
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible,
           QLPreviewPanel.shared().dataSource === self {
            QLPreviewPanel.shared().orderOut(nil)
        }
        window?.orderOut(nil)
        items.forEach(TempStore.remove)
        items.removeAll()
        onClose?(self)
    }

    // MARK: - Model

    func add(_ newItems: [ShelfItem]) {
        let existing = Set(items.map(\.url.standardizedFileURL))
        let fresh = newItems.filter { !existing.contains($0.url.standardizedFileURL) }
        guard !fresh.isEmpty else { return }
        createdByShake = false
        for item in fresh {
            item.onThumbnail = { [weak self, weak item] in
                guard let self, let item else { return }
                self.stackView.images = self.items.prefix(3).map(\.image)
                self.rowViews.first { $0.item === item }?.refreshImage()
            }
        }
        items.append(contentsOf: fresh)
        reload()
    }

    func remove(_ removed: [ShelfItem], deleteTemp: Bool = true) {
        let ids = Set(removed.map(ObjectIdentifier.init))
        items.removeAll { ids.contains(ObjectIdentifier($0)) }
        selection.subtract(ids)
        if deleteTemp { removed.forEach(TempStore.remove) }
        reload()
    }

    /// Drops items whose files were moved or deleted behind our back.
    func pruneMissing() {
        let missing = items.filter { !$0.exists }
        if !missing.isEmpty { remove(missing, deleteTemp: false) }
    }

    var selectedItems: [ShelfItem] { items.filter { selection.contains(ObjectIdentifier($0)) } }
    private var targetItems: [ShelfItem] { selectedItems.isEmpty ? items : selectedItems }

    // MARK: - Layout

    func reload() {
        let W = Self.width
        let n = items.count
        titleLabel.stringValue = n == 0 ? "Полка" : "\(n) " + plural(n, "объект", "объекта", "объектов")
        placeholder.isHidden = n > 0
        stackView.isHidden = n == 0
        chevronButton.isHidden = n == 0
        if n == 0 { listExpanded = false }
        scrollView.isHidden = !listExpanded
        listSeparator.isHidden = !listExpanded
        menuButton.isHidden = n == 0

        var y: CGFloat = 42
        if n == 0 {
            y = placeholder.frame.maxY + 12
        } else {
            stackView.images = items.prefix(3).map(\.image)
            stackView.frame = NSRect(x: 0, y: y, width: W, height: 104)
            y += 108
            if listExpanded {
                listSeparator.frame = NSRect(x: 14, y: y, width: W - 28, height: 1)
                y += 5
                rebuildRows()
                let visible = CGFloat(min(n, Self.maxVisibleRows))
                scrollView.frame = NSRect(x: 6, y: y, width: W - 12, height: visible * ItemRowView.height)
                y += scrollView.frame.height + 4
            }
        }

        // Footer like VolumeMixer: quiet caption on the left, icon button on the right.
        footerSeparator.frame = NSRect(x: 0, y: y, width: W, height: 1)
        y += 1
        captionLabel.stringValue = n == 0 ? "⌘V — вставить из буфера  ·  ⌃⌥D — новая полка" : caption()
        captionLabel.textColor = n == 0 ? .tertiaryLabelColor : .secondaryLabelColor
        captionLabel.frame = NSRect(x: 14, y: y + 10, width: W - 56, height: 15)
        chevronButton.frame = NSRect(x: W - 36, y: y + 4, width: IconButton.size, height: IconButton.size)
        chevronButton.setSymbol(listExpanded ? "chevron.up" : "chevron.down")
        chevronButton.toolTip = listExpanded ? "Скрыть список" : "Показать список"
        y += 34

        guard let window else { return }
        var frame = window.frame
        frame.origin.y += frame.height - y
        frame.size = NSSize(width: W, height: y)
        window.setFrame(frame, display: true)
        window.invalidateShadow()
    }

    private func rebuildRows() {
        rowViews.forEach { $0.removeFromSuperview() }
        let width = Self.width - 12
        rowViews = items.enumerated().map { index, item in
            let row = ItemRowView(item: item, width: width)
            row.controller = self
            row.frame.origin.y = CGFloat(index) * ItemRowView.height
            row.isSelected = selection.contains(ObjectIdentifier(item))
            listView.addSubview(row)
            return row
        }
        listView.frame = NSRect(x: 0, y: 0, width: width, height: CGFloat(items.count) * ItemRowView.height)
    }

    private func refreshSelection() {
        rowViews.forEach { $0.isSelected = selection.contains(ObjectIdentifier($0.item)) }
    }

    private func caption() -> String {
        if items.count == 1 { return items[0].displayName }
        let total = items.compactMap(\.fileSize).reduce(0, +)
        let names = items.prefix(2).map(\.displayName).joined(separator: ", ")
        let more = items.count > 2 ? " и ещё \(items.count - 2)" : ""
        return total > 0 ? "\(names)\(more) · \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))"
                         : names + more
    }

    private func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let m10 = n % 10, m100 = n % 100
        if m10 == 1 && m100 != 11 { return one }
        if (2...4).contains(m10) && !(12...14).contains(m100) { return few }
        return many
    }

    @objc func toggleList() {
        listExpanded.toggle()
        reload()
    }

    // MARK: - Selection

    func clearSelection() {
        selection.removeAll()
        refreshSelection()
    }

    func rowMouseDown(_ item: ShelfItem, event: NSEvent) {
        let id = ObjectIdentifier(item)
        if event.modifierFlags.contains(.command) {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
            selectionAnchor = item
        } else if event.modifierFlags.contains(.shift), let anchor = selectionAnchor,
                  let a = items.firstIndex(of: anchor), let b = items.firstIndex(of: item) {
            selection = Set(items[min(a, b)...max(a, b)].map(ObjectIdentifier.init))
        } else if !selection.contains(id) {
            selection = [id]
            selectionAnchor = item
        }
        refreshSelection()
    }

    func rowMouseUp(_ item: ShelfItem, event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .shift]).isEmpty else { return }
        selection = [ObjectIdentifier(item)]
        selectionAnchor = item
        refreshSelection()
    }

    func selectAll() {
        selection = Set(items.map(ObjectIdentifier.init))
        refreshSelection()
    }

    func itemsToDrag(startingAt item: ShelfItem) -> [ShelfItem] {
        selection.contains(ObjectIdentifier(item)) ? selectedItems : [item]
    }

    // MARK: - Dropping in

    func canAccept(_ info: NSDraggingInfo) -> Bool {
        if let source = info.draggingSource as? NSView, source.window === window { return false }
        return PasteboardImporter.canImport(info.draggingPasteboard)
    }

    @discardableResult
    func accept(_ pasteboard: NSPasteboard) -> Bool {
        pendingImports += 1
        let ok = PasteboardImporter.importItems(from: pasteboard) { [weak self] in self?.add($0) }
        // File promises arrive asynchronously; give them a moment before auto-close logic may run.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.pendingImports -= 1 }
        if ok { createdByShake = false }
        return ok
    }

    // MARK: - Dragging out

    func beginDrag(items dragItems: [ShelfItem], event: NSEvent, from view: NSView) {
        let available = dragItems.filter(\.exists)
        guard !available.isEmpty else { pruneMissing(); return }
        draggedItems = available
        let origin = view.convert(event.locationInWindow, from: nil)
        let draggingItems = available.enumerated().map { index, item -> NSDraggingItem in
            let di = NSDraggingItem(pasteboardWriter: item.pasteboardWriter())
            let offset = CGFloat(min(index, 4)) * 4
            di.setDraggingFrame(NSRect(x: origin.x - 28 + offset, y: origin.y - 28 - offset, width: 56, height: 56),
                                contents: item.image)
            return di
        }
        let session = view.beginDraggingSession(with: draggingItems, event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .stack
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Same semantics as dragging from Finder: move on the same volume, ⌥ to copy.
        // No .delete, so dropping on the Trash can't delete the original by accident.
        context == .outsideApplication ? [.copy, .move, .link, .generic] : [.copy, .generic]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let dragged = draggedItems
        draggedItems = []
        guard !operation.isEmpty else { return }
        // Wait a beat: the receiver performs the move after the session ends.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            let gone = dragged.filter { !$0.exists }
            guard !gone.isEmpty else { return }
            self.remove(gone)
            if self.items.isEmpty && Settings.closeWhenEmptied { self.closeShelf() }
        }
    }

    // MARK: - Actions

    func open(_ targets: [ShelfItem]) {
        targets.forEach { NSWorkspace.shared.open($0.webURL ?? $0.url) }
    }

    func reveal(_ targets: [ShelfItem]) {
        NSWorkspace.shared.activateFileViewerSelecting(targets.filter { !$0.isTemporary }.map(\.url))
    }

    func copyToPasteboard(_ targets: [ShelfItem]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(targets.map { $0.pasteboardWriter() })
    }

    func pasteFromPasteboard() {
        accept(NSPasteboard.general)
    }

    func share(_ targets: [ShelfItem], from view: NSView) {
        let picker = NSSharingServicePicker(items: targets.map(\.url))
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    func copyToFolder(_ targets: [ShelfItem]) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Скопировать сюда"
        NSApp.activate()
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        for item in targets {
            var dest = folder.appendingPathComponent(item.url.lastPathComponent)
            var n = 2
            while FileManager.default.fileExists(atPath: dest.path) {
                let base = item.url.deletingPathExtension().lastPathComponent
                let ext = item.url.pathExtension
                dest = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
                n += 1
            }
            try? FileManager.default.copyItem(at: item.url, to: dest)
        }
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    // MARK: - Menus

    @objc private func showActionsMenu(_ sender: NSButton) {
        actionsMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    func actionsMenu() -> NSMenu {
        let targets = targetItems
        let scope = selectedItems.isEmpty ? "все" : "выбранные"
        let menu = NSMenu()
        menu.addItem(MenuAction("Быстрый просмотр", key: " ") { [weak self] in self?.toggleQuickLook() })
        menu.addItem(MenuAction("Открыть \(scope)") { [weak self] in self?.open(targets) })
        menu.addItem(MenuAction("Показать в Finder") { [weak self] in self?.reveal(targets) })
        menu.addItem(.separator())
        menu.addItem(MenuAction("Скопировать \(scope)", key: "c") { [weak self] in self?.copyToPasteboard(targets) })
        menu.addItem(MenuAction("Вставить", key: "v") { [weak self] in self?.pasteFromPasteboard() })
        menu.addItem(MenuAction("Скопировать в папку…") { [weak self] in self?.copyToFolder(targets) })
        menu.addItem(MenuAction("Поделиться / AirDrop…") { [weak self] in
            guard let self else { return }
            self.share(targets, from: self.menuButton)
        })
        menu.addItem(.separator())
        if !selectedItems.isEmpty {
            menu.addItem(MenuAction("Убрать выбранные с полки", key: "\u{8}", modifiers: []) { [weak self] in
                guard let self else { return }
                self.remove(self.selectedItems)
            })
        }
        menu.addItem(MenuAction("Очистить полку") { [weak self] in self?.remove(self?.items ?? []) })
        menu.addItem(MenuAction("Закрыть полку", key: "w") { [weak self] in self?.closeShelf() })
        return menu
    }

    func contextMenu(for item: ShelfItem) -> NSMenu {
        if !selection.contains(ObjectIdentifier(item)) {
            selection = [ObjectIdentifier(item)]
            refreshSelection()
        }
        return actionsMenu()
    }

    // MARK: - Keyboard

    func handleKeyDown(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 49: toggleQuickLook(); return true                   // space
        case 51, 117:                                               // delete, forward delete
            if !selectedItems.isEmpty { remove(selectedItems) }
            return true
        case 53: clearSelection(); return true                     // escape
        default: return false
        }
    }

    func handleKeyEquivalent(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
              let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        switch key {
        case "c": copyToPasteboard(targetItems); return true
        case "v": pasteFromPasteboard(); return true
        case "a": selectAll(); return true
        case "w": closeShelf(); return true
        case "o": open(targetItems); return true
        default: return false
        }
    }

    // MARK: - Quick Look

    func toggleQuickLook() {
        guard !items.isEmpty else { return }
        let panel = QLPreviewPanel.shared()!
        if QLPreviewPanel.sharedPreviewPanelExists() && panel.isVisible {
            panel.orderOut(nil)
            return
        }
        NSApp.activate()
        window?.makeKey()
        window?.makeFirstResponder(rootView)
        panel.makeKeyAndOrderFront(nil)
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        quickLookItems = targetItems
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
        quickLookItems = []
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { quickLookItems.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        quickLookItems[index]
    }

    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        if event.type == .keyDown && event.keyCode == 49 {
            panel.orderOut(nil)
            return true
        }
        return false
    }
}

/// NSMenuItem that runs a closure.
final class MenuAction: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = .command, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        keyEquivalentModifierMask = key == " " ? [] : modifiers
        target = self
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func run() { handler() }
}
