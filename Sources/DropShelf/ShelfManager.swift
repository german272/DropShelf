import AppKit

final class ShelfManager {
    static let shared = ShelfManager()
    private(set) var shelves: [ShelfWindowController] = []

    @discardableResult
    func newShelf(centeredAt point: NSPoint = NSEvent.mouseLocation, items: [ShelfItem] = []) -> ShelfWindowController {
        let shelf = ShelfWindowController()
        shelf.onClose = { [weak self] closed in self?.shelves.removeAll { $0 === closed } }
        shelves.append(shelf)
        shelf.add(items)
        shelf.show(centeredAt: point)
        return shelf
    }

    /// Shake: reuse an empty shelf if there is one, otherwise open a new one.
    func shelfForShake(at point: NSPoint) {
        if let empty = shelves.first(where: { $0.isEmpty && !$0.hasPendingImports }) {
            empty.createdByShake = true
            empty.show(centeredAt: point)
        } else {
            newShelf(centeredAt: point).createdByShake = true
        }
    }

    /// After a shake-drag ends, close shake shelves nothing was dropped on.
    func dragEndedAfterShake() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.shelves
                .filter { $0.createdByShake && $0.isEmpty && !$0.hasPendingImports }
                .forEach { $0.closeShelf() }
        }
    }

    func showAll() {
        shelves.forEach {
            $0.pruneMissing()
            $0.window?.orderFrontRegardless()
        }
    }

    func closeAll() {
        shelves.forEach { $0.closeShelf() }
    }
}
