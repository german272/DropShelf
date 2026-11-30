import AppKit
import Quartz
import QuickLookThumbnailing

/// One thing sitting on a shelf. Everything is file-backed: text, images and links
/// dropped from other apps are written to a temporary file first.
final class ShelfItem: NSObject, QLPreviewItem {
    let url: URL
    /// File was created by DropShelf (text/image/link/file promise) and lives in the temp store.
    let isTemporary: Bool
    /// For `.webloc` items: the actual web link, so browsers get a URL on drag-out.
    let webURL: URL?
    let icon: NSImage
    private(set) var thumbnail: NSImage?
    var onThumbnail: (() -> Void)?

    init(url: URL, isTemporary: Bool = false, webURL: URL? = nil) {
        self.url = url
        self.isTemporary = isTemporary
        self.webURL = webURL
        self.icon = NSWorkspace.shared.icon(forFile: url.path)
        super.init()
        loadThumbnail()
    }

    var image: NSImage { thumbnail ?? icon }
    var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    var displayName: String {
        if let webURL { return webURL.host ?? webURL.absoluteString }
        return FileManager.default.displayName(atPath: url.path)
    }

    var fileSize: Int64? {
        guard let v = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey]),
              v.isDirectory != true, let size = v.fileSize else { return nil }
        return Int64(size)
    }

    var detailText: String {
        if let webURL { return webURL.absoluteString }
        if let size = fileSize { return ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }
        return (try? url.resourceValues(forKeys: [.localizedTypeDescriptionKey]))?.localizedTypeDescription ?? ""
    }

    func pasteboardWriter() -> NSPasteboardWriting {
        guard let webURL else { return url as NSURL }
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        item.setString(webURL.absoluteString, forType: .URL)
        item.setString(webURL.absoluteString, forType: .string)
        return item
    }

    private func loadThumbnail() {
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: CGSize(width: 160, height: 160),
            scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] rep, _ in
            guard let rep else { return }
            DispatchQueue.main.async {
                self?.thumbnail = rep.nsImage
                self?.onThumbnail?()
            }
        }
    }

    // MARK: QLPreviewItem
    var previewItemURL: URL! { url }
    var previewItemTitle: String! { displayName }
}
