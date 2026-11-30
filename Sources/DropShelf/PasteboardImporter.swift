import AppKit

/// Temporary storage for content that isn't a file yet (text, images, links, file promises).
enum TempStore {
    static let root: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("DropShelf", isDirectory: true)

    static func newDirectory() -> URL {
        let dir = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func write(_ data: Data, name: String) -> URL? {
        let url = newDirectory().appendingPathComponent(sanitize(name))
        do { try data.write(to: url); return url } catch { return nil }
    }

    static func remove(_ item: ShelfItem) {
        guard item.isTemporary else { return }
        let dir = item.url.deletingLastPathComponent().standardizedFileURL
        guard dir.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path else { return }
        try? FileManager.default.removeItem(at: dir)
    }

    static func cleanAll() {
        try? FileManager.default.removeItem(at: root)
    }

    static func sanitize(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Untitled" : String(cleaned.prefix(120))
    }
}

/// Turns whatever is on a pasteboard (drag or general) into shelf items.
enum PasteboardImporter {
    static let urlNameType = NSPasteboard.PasteboardType("public.url-name")

    static var acceptedTypes: [NSPasteboard.PasteboardType] {
        [.fileURL, .URL, .string, .png, .tiff, .pdf]
            + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
    }

    private static let promiseQueue: OperationQueue = {
        let q = OperationQueue()
        q.qualityOfService = .userInitiated
        return q
    }()

    static func canImport(_ pb: NSPasteboard) -> Bool {
        pb.availableType(from: acceptedTypes) != nil
    }

    /// Reads the pasteboard synchronously; file promises are delivered later.
    /// Returns false if nothing usable was found.
    @discardableResult
    static func importItems(from pb: NSPasteboard, deliver: @escaping ([ShelfItem]) -> Void) -> Bool {
        // 1. Real files.
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            deliver(urls.map { ShelfItem(url: $0) })
            return true
        }

        // 2. File promises (Photos, Mail attachments, Safari images, ...).
        if let receivers = pb.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver],
           !receivers.isEmpty {
            for receiver in receivers {
                let dir = TempStore.newDirectory()
                receiver.receivePromisedFiles(atDestination: dir, options: [:], operationQueue: promiseQueue) { url, error in
                    guard error == nil else { return }
                    DispatchQueue.main.async { deliver([ShelfItem(url: url, isTemporary: true)]) }
                }
            }
            return true
        }

        // 3. Raw image data.
        if let data = pb.data(forType: .png) ?? pngData(from: pb.data(forType: .tiff)),
           let url = TempStore.write(data, name: "Изображение \(timestamp()).png") {
            deliver([ShelfItem(url: url, isTemporary: true)])
            return true
        }
        if let data = pb.data(forType: .pdf), let url = TempStore.write(data, name: "Документ \(timestamp()).pdf") {
            deliver([ShelfItem(url: url, isTemporary: true)])
            return true
        }

        // 4. Web links.
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] {
            let web = urls.filter { !$0.isFileURL }
            if !web.isEmpty {
                let title = pb.string(forType: urlNameType)
                let items = web.compactMap { weblocItem(for: $0, title: web.count == 1 ? title : nil) }
                if !items.isEmpty { deliver(items); return true }
            }
        }

        // 5. Plain text (or a URL typed as text).
        if let text = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            if !text.contains(where: \.isWhitespace), let url = URL(string: text),
               let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
               let item = weblocItem(for: url, title: nil) {
                deliver([item])
                return true
            }
            let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "Текст"
            let name = String(firstLine.prefix(40)) + ".txt"
            if let url = TempStore.write(Data(text.utf8), name: name) {
                deliver([ShelfItem(url: url, isTemporary: true)])
                return true
            }
        }
        return false
    }

    private static func weblocItem(for url: URL, title: String?) -> ShelfItem? {
        guard let data = try? PropertyListSerialization.data(
            fromPropertyList: ["URL": url.absoluteString], format: .xml, options: 0) else { return nil }
        let base = title?.isEmpty == false ? title! : (url.host ?? "Ссылка")
        guard let file = TempStore.write(data, name: base + ".webloc") else { return nil }
        return ShelfItem(url: file, isTemporary: true, webURL: url)
    }

    private static func pngData(from tiff: Data?) -> Data? {
        guard let tiff, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    private static func timestamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'в' HH.mm.ss"
        return f.string(from: Date())
    }
}
