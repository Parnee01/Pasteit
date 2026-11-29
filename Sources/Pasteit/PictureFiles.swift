import Foundation

/// A copied picture as a real file, for pasting or dragging it into an app that wants a file (a chat, a web page's upload box,
/// Finder). The file is a named copy in a temporary folder, tidied away a day later.
enum PictureFiles {
    static var folder: URL { FileManager.default.temporaryDirectory.appendingPathComponent("Pasteit-pictures", isDirectory: true) }

    /// "Picture 1280×800 2026-11-20 18.20.31.png": what it is, how big, when it was copied.
    static func name(for item: ClipItem) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let size = item.imageSize.map { " \(Int($0.width))×\(Int($0.height))" } ?? ""
        return "Picture\(size) \(formatter.string(from: item.date))"
    }

    /// The picture as a file, made once: asking again for the same picture gives the same file. Nil if it isn't a picture or its
    /// stored file is gone.
    static func export(_ item: ClipItem, from source: any ItemFiles, to folder: URL = PictureFiles.folder) -> URL? {
        let fileManager = FileManager.default
        guard item.kind == .image, let stored = source.imageURL(for: item), fileManager.fileExists(atPath: stored.path) else { return nil }
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = name(for: item)
        var n = 1
        while true { // two different pictures copied in the same second get " 2", " 3"…
            let target = folder.appendingPathComponent(base + (n == 1 ? "" : " \(n)") + ".png")
            if !fileManager.fileExists(atPath: target.path) {
                do { try fileManager.copyItem(at: stored, to: target) } catch { return nil }
                try? fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: target.path) // a copy keeps its source's age: it is new now
                return target
            }
            if fileManager.contentsEqual(atPath: stored.path, andPath: target.path) { return target }
            n += 1
        }
    }

    /// Deletes every exported file (the history was cleared: nothing of it may stay behind).
    static func removeAll(in folder: URL = PictureFiles.folder) { try? FileManager.default.removeItem(at: folder) }

    /// Deletes the files older than `age` (a day by default).
    static func sweep(olderThan age: TimeInterval = 86_400, in folder: URL = PictureFiles.folder, now: Date = Date()) {
        let fileManager = FileManager.default
        for url in (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if now.timeIntervalSince(modified) > age { try? fileManager.removeItem(at: url) }
        }
    }
}
