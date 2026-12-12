import AppKit
import CryptoKit
import Foundation

/// История буфера: текст, картинки (на диске) и файлы.
/// Закреплённые записи всегда сверху и не вытесняются лимитом.
final class ClipboardStore {
    private(set) var entries: [ClipEntry] = []
    var onChange: (() -> Void)?

    let imagesDirectory: URL

    private var limit = Preferences.historyLimit
    private let maxTextBytes = 300_000
    private let maxImageBytes = 20_000_000
    private let fileURL: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Buffer", isDirectory: true)
        imagesDirectory = dir.appendingPathComponent("images", isDirectory: true)
        fileURL = dir.appendingPathComponent("history.json")

        let manager = FileManager.default
        try? manager.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
        load()
    }

    // MARK: - Добавление

    func addText(_ text: String) {
        guard !text.isEmpty, text.utf8.count <= maxTextBytes else { return }
        if let index = entries.firstIndex(where: { $0.content == .text(text) }) {
            moveToTop(index)
        } else {
            insert(ClipEntry(content: .text(text)))
        }
    }

    func addImage(_ pngData: Data, width: Int, height: Int) {
        guard pngData.count <= maxImageBytes, width > 1, height > 1 else {
            Log.write("store: изображение пропущено (\(pngData.count) байт, \(width)×\(height))")
            return
        }

        let hash = SHA256.hash(data: pngData).map { String(format: "%02x", $0) }.joined()
        if let index = entries.firstIndex(where: { entry in
            if case .image(let image) = entry.content { return image.hash == hash }
            return false
        }) {
            moveToTop(index)
            return
        }

        let id = UUID()
        let fileName = "\(id.uuidString).png"
        let thumbName = "\(id.uuidString)-thumb.png"
        let imageURL = imagesDirectory.appendingPathComponent(fileName)

        do {
            try pngData.write(to: imageURL, options: .atomic)
        } catch {
            Log.write("store: не удалось сохранить картинку: \(error.localizedDescription)")
            return
        }

        let thumbURL = imagesDirectory.appendingPathComponent(thumbName)
        if let thumb = Self.makeThumbnail(pngData) {
            try? thumb.write(to: thumbURL, options: .atomic)
        } else {
            try? FileManager.default.copyItem(at: imageURL, to: thumbURL)
        }

        let image = ClipImage(
            fileName: fileName,
            thumbName: thumbName,
            width: width,
            height: height,
            byteSize: pngData.count,
            hash: hash
        )
        insert(ClipEntry(id: id, content: .image(image)))
    }

    func addFiles(_ urls: [URL]) {
        let paths = urls.map { $0.path }
        guard !paths.isEmpty else { return }
        if let index = entries.firstIndex(where: { $0.content == .files(paths) }) {
            moveToTop(index)
        } else {
            insert(ClipEntry(content: .files(paths)))
        }
    }

    // MARK: - Изменение истории

    func promote(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        moveToTop(index)
    }

    func togglePin(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].pinned.toggle()
        Log.write("store: \(entries[index].pinned ? "закреплено" : "откреплено") \(entries[index].title.prefix(30).debugDescription)")
        sort()
        persist()
    }

    func remove(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let entry = entries.remove(at: index)
        removeFiles(for: entry)
        persist()
    }

    func setLimit(_ value: Int) {
        limit = max(20, value)
        Preferences.historyLimit = limit
        trim()
        persist()
    }

    func clear() {
        guard !entries.isEmpty else { return }
        for entry in entries {
            removeFiles(for: entry)
        }
        entries.removeAll()
        persist()
    }

    // MARK: - Внутреннее

    private func insert(_ entry: ClipEntry) {
        entries.append(entry)
        sort()
        trim()
        persist()
    }

    private func moveToTop(_ index: Int) {
        var entry = entries.remove(at: index)
        entry.date = Date()
        entries.insert(entry, at: 0)
        sort()
        persist()
    }

    /// Закреплённые сверху, дальше по свежести.
    private func sort() {
        entries.sort { lhs, rhs in
            if lhs.pinned != rhs.pinned { return lhs.pinned }
            return lhs.date > rhs.date
        }
    }

    /// Вытесняем только незакреплённые.
    private func trim() {
        while entries.count > limit {
            guard let index = entries.lastIndex(where: { !$0.pinned }) else { break }
            let removed = entries.remove(at: index)
            removeFiles(for: removed)
        }
    }

    private func removeFiles(for entry: ClipEntry) {
        guard case .image(let image) = entry.content else { return }
        let manager = FileManager.default
        try? manager.removeItem(at: imagesDirectory.appendingPathComponent(image.fileName))
        try? manager.removeItem(at: imagesDirectory.appendingPathComponent(image.thumbName))
    }

    private func persist() {
        do {
            let data = try JSONEncoder().encode(entries)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            Log.write("store: не удалось сохранить историю: \(error.localizedDescription)")
        }
        onChange?()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        if let saved = try? JSONDecoder().decode([ClipEntry].self, from: data) {
            entries = saved
            sort()
            trim()
            return
        }

        // Миграция со старого формата (только текст).
        struct LegacyEntry: Codable {
            let id: UUID
            let text: String
            let date: Date
        }
        if let legacy = try? JSONDecoder().decode([LegacyEntry].self, from: data) {
            entries = legacy.map {
                ClipEntry(id: $0.id, date: $0.date, content: .text($0.text))
            }
            Log.write("store: миграция старой истории, \(entries.count) записей")
            sort()
            trim()
            persist()
        }
    }

    private static func makeThumbnail(_ png: Data, maxSide: CGFloat = 72) -> Data? {
        guard let image = NSImage(data: png) else { return nil }
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }

        let scale = min(maxSide / max(size.width, size.height), 1)
        let target = NSSize(
            width: max(1, (size.width * scale).rounded()),
            height: max(1, (size.height * scale).rounded())
        )

        let thumb = NSImage(size: target)
        thumb.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: target))
        thumb.unlockFocus()

        guard let tiff = thumb.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
