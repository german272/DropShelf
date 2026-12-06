import AppKit

/// Borderless floating panel that never steals focus from the app you're dragging from.
final class ShelfPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// NSImageView registers itself as a drop target even when not editable, which
/// swallows drops meant for the shelf. This one never accepts drags.
final class PassiveImageView: NSImageView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        unregisterDraggedTypes()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func registerForDraggedTypes(_ newTypes: [NSPasteboard.PasteboardType]) {}
}

/// Root of the shelf: blurred background, drop target and keyboard handling.
final class ShelfRootView: NSVisualEffectView {
    weak var controller: ShelfWindowController?

    var isDropTarget = false { didSet { updateBorder() } }

    // Same chrome as VolumeMixer: popover glass, 14pt continuous corners, hairline border.
    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        updateBorder()
        registerForDraggedTypes(PasteboardImporter.acceptedTypes)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorder()
    }

    private func updateBorder() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderWidth = isDropTarget ? 2 : 0.5
            layer?.borderColor = (isDropTarget ? NSColor.controlAccentColor
                                               : NSColor.labelColor.withAlphaComponent(0.12)).cgColor
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        controller?.clearSelection()
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    // MARK: Dropping in
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let controller, controller.canAccept(sender) else { return [] }
        isDropTarget = true
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let controller, controller.canAccept(sender) else { return [] }
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { isDropTarget = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { isDropTarget = false }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDropTarget = false
        return controller?.accept(sender.draggingPasteboard) ?? false
    }

    // MARK: Keyboard
    override func keyDown(with event: NSEvent) {
        if controller?.handleKeyDown(event) != true { super.keyDown(with: event) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if controller?.handleKeyEquivalent(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// The fanned "stack" of item previews. Dragging it drags every item on the shelf.
final class StackPreviewView: NSView {
    weak var controller: ShelfWindowController?
    var images: [NSImage] = [] { didSet { needsDisplay = true } }
    private var mouseDownEvent: NSEvent?
    private var isHovered = false { didSet { needsDisplay = true } }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func draw(_ dirtyRect: NSRect) {
        let count = min(images.count, 3)
        guard count > 0 else { return }
        let side: CGFloat = min(bounds.height - 16, 84) * (isHovered ? 1.05 : 1)
        let angles: [CGFloat] = count == 1 ? [0] : count == 2 ? [0, -7] : [0, -8, 8]
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)

        for i in (0..<count).reversed() {
            let image = images[i]
            NSGraphicsContext.saveGraphicsState()
            let t = NSAffineTransform()
            t.translateX(by: bounds.midX, yBy: bounds.midY)
            t.rotate(byDegrees: angles[i])
            t.concat()
            shadow.set()
            let size = image.size
            let scale = min(side / max(size.width, 1), side / max(size.height, 1))
            let w = size.width * scale, h = size.height * scale
            image.draw(in: NSRect(x: -w / 2, y: -h / 2, width: w, height: h), from: .zero,
                       operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    override func mouseDown(with event: NSEvent) { mouseDownEvent = event }

    override func mouseDragged(with event: NSEvent) {
        guard let down = mouseDownEvent, let controller else { return }
        let dx = event.locationInWindow.x - down.locationInWindow.x
        let dy = event.locationInWindow.y - down.locationInWindow.y
        guard hypot(dx, dy) > 3 else { return }
        mouseDownEvent = nil
        controller.beginDrag(items: controller.items, event: down, from: self)
    }

    override func mouseUp(with event: NSEvent) {
        defer { mouseDownEvent = nil }
        guard mouseDownEvent != nil else { return }
        if event.clickCount == 2 { controller?.open(controller?.items ?? []) }
        else { controller?.toggleList() }
    }

    override func menu(for event: NSEvent) -> NSMenu? { controller?.actionsMenu() }
}

/// One row in the expanded list.
final class ItemRowView: NSView {
    static let height: CGFloat = 44
    let item: ShelfItem
    weak var controller: ShelfWindowController?
    var isSelected = false { didSet { needsDisplay = true } }
    private var isHovered = false { didSet { needsDisplay = true } }

    private let iconView = PassiveImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private var mouseDownEvent: NSEvent?
    private var didDrag = false

    init(item: ShelfItem, width: CGFloat) {
        self.item = item
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        iconView.image = item.image
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.frame = NSRect(x: 8, y: 6, width: 32, height: 32)

        nameLabel.stringValue = item.displayName
        nameLabel.font = .systemFont(ofSize: 13, weight: .medium)
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.frame = NSRect(x: 48, y: 5, width: width - 56, height: 17)

        detailLabel.stringValue = item.detailText
        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingMiddle
        detailLabel.frame = NSRect(x: 48, y: 23, width: width - 56, height: 15)

        [iconView, nameLabel, detailLabel].forEach(addSubview)
        toolTip = item.webURL?.absoluteString ?? item.url.path
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Labels and icon must not swallow clicks.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) != nil ? self : nil
    }

    func refreshImage() { iconView.image = item.image }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func draw(_ dirtyRect: NSRect) {
        let fill: NSColor
        if isSelected { fill = NSColor.controlAccentColor.withAlphaComponent(0.18) }
        else if isHovered { fill = NSColor.labelColor.withAlphaComponent(0.06) }
        else { return }
        fill.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 8, yRadius: 8).fill()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(controller?.rootView)
        mouseDownEvent = event
        didDrag = false
        controller?.rowMouseDown(item, event: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down = mouseDownEvent, let controller, !didDrag else { return }
        let dx = event.locationInWindow.x - down.locationInWindow.x
        let dy = event.locationInWindow.y - down.locationInWindow.y
        guard hypot(dx, dy) > 3 else { return }
        didDrag = true
        controller.beginDrag(items: controller.itemsToDrag(startingAt: item), event: down, from: self)
    }

    override func mouseUp(with event: NSEvent) {
        defer { mouseDownEvent = nil }
        guard !didDrag else { return }
        if event.clickCount == 2 { controller?.open([item]) }
        else { controller?.rowMouseUp(item, event: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        controller?.contextMenu(for: item)
    }
}

/// Transparent view laid over the menu bar button so files can be dropped on the icon.
final class StatusDropView: NSView {
    var onDrop: ((NSPasteboard) -> Bool)?
    var onClick: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes(PasteboardImporter.acceptedTypes)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        PasteboardImporter.canImport(sender.draggingPasteboard) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDrop?(sender.draggingPasteboard) ?? false
    }

    override func mouseDown(with event: NSEvent) { onClick?() }
    override func rightMouseDown(with event: NSEvent) { onClick?() }
}

/// 26pt icon button with a soft rounded hover fill — the same control VolumeMixer uses.
final class IconButton: NSButton {
    static let size: CGFloat = 26
    private var isHovered = false { didSet { needsDisplay = true } }

    convenience init(symbol name: String, label: String, target: AnyObject, action: Selector) {
        self.init(frame: NSRect(x: 0, y: 0, width: Self.size, height: Self.size))
        isBordered = false
        imagePosition = .imageOnly
        contentTintColor = .secondaryLabelColor
        toolTip = label
        self.target = target
        self.action = action
        setSymbol(name, label: label)
    }

    func setSymbol(_ name: String, label: String? = nil) {
        image = NSImage(systemSymbolName: name, accessibilityDescription: label ?? toolTip)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered {
            NSColor.labelColor.withAlphaComponent(0.08).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
        super.draw(dirtyRect)
    }
}
