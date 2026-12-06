import AppKit
import Carbon

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private let shake = ShakeDetector()
    private var hotKey: HotKey?
    private let settings = SettingsWindowController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        TempStore.cleanAll()
        LoginItem.enableOnce()
        setupStatusItem()

        shake.isEnabled = Settings.shakeEnabled
        shake.sensitivity = Settings.sensitivity
        shake.onShake = { point in ShelfManager.shared.shelfForShake(at: point) }
        shake.onDragEndedAfterShake = { ShelfManager.shared.dragEndedAfterShake() }
        shake.start()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) {
            [weak self] _ in
            self?.shake.isEnabled = Settings.shakeEnabled
            self?.shake.sensitivity = Settings.sensitivity
        }

        hotKey = HotKey(keyCode: kVK_ANSI_D, modifiers: controlKey | optionKey) {
            ShelfManager.shared.newShelf()
        }

        // Debug helper: `open DropShelf.app --args --demo file1 file2 …`
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--demo") {
            let urls = args[(i + 1)...].prefix { !$0.hasPrefix("--") }.map { URL(fileURLWithPath: $0) }
            let shelf = ShelfManager.shared.newShelf(items: urls.map { ShelfItem(url: $0) })
            if args.contains("--list") { shelf.toggleList() }
            if args.contains("--check-drop-targets") {
                // Only the root view may be a drop target; anything else swallows drops.
                func walk(_ v: NSView) -> [NSView] { v.subviews.flatMap { [$0] + walk($0) } }
                let offenders = walk(shelf.rootView).filter { !$0.registeredDraggedTypes.isEmpty }
                print(offenders.isEmpty ? "OK: no subview intercepts drops"
                                        : "FAIL: \(offenders.map { String(describing: type(of: $0)) })")
                exit(offenders.isEmpty ? 0 : 1)
            }
            if let s = args.firstIndex(of: "--snapshot"), s + 1 < args.count {
                let out = URL(fileURLWithPath: args[s + 1])
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    let view = shelf.rootView
                    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: out)
                }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settings.show()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        TempStore.cleanAll()
    }

    // MARK: - Status item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = statusItem.button else { return }
        let image = NSImage(systemSymbolName: "tray.and.arrow.down.fill", accessibilityDescription: "DropShelf")
        image?.isTemplate = true
        button.image = image
        button.toolTip = "DropShelf — перетащите файлы на иконку"

        let dropView = StatusDropView(frame: button.bounds)
        dropView.autoresizingMask = [.width, .height]
        dropView.onClick = { [weak self] in self?.showMenu() }
        dropView.onDrop = { pasteboard in
            let point = NSPoint(x: button.window?.frame.midX ?? NSEvent.mouseLocation.x,
                                y: button.window?.frame.minY ?? NSEvent.mouseLocation.y)
            let shelf = ShelfManager.shared.newShelf(centeredAt: point)
            let ok = shelf.accept(pasteboard)
            if !ok { shelf.closeShelf() }
            return ok
        }
        button.addSubview(dropView)

        menu.delegate = self
    }

    private func showMenu() {
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let newShelf = MenuAction("Новая полка") { ShelfManager.shared.newShelf() }
        newShelf.keyEquivalent = "d"
        newShelf.keyEquivalentModifierMask = [.control, .option]
        menu.addItem(newShelf)

        let count = ShelfManager.shared.shelves.count
        let showAll = MenuAction("Показать все полки" + (count > 0 ? " (\(count))" : "")) { ShelfManager.shared.showAll() }
        showAll.isEnabled = count > 0
        menu.addItem(showAll)
        let closeAll = MenuAction("Закрыть все полки") { ShelfManager.shared.closeAll() }
        closeAll.isEnabled = count > 0
        menu.addItem(closeAll)

        menu.addItem(.separator())

        menu.addItem(MenuAction("Настройки…", key: ",") { [weak self] in self?.settings.show() })
        menu.addItem(.separator())
        menu.addItem(MenuAction("Выйти из DropShelf", key: "q") { NSApp.terminate(nil) })
    }
}
