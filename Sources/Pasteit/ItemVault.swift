import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Where an item's files are: its picture (and the small copy of it) and the formatted versions of its text. Both the
/// history and the pinboards keep items, each with files of its own.
protocol ItemFiles: AnyObject {
    func imageURL(for item: ClipItem) -> URL?
    /// The small copy of a picture the panel shows (the picture itself can be a whole screenshot).
    func thumbnailURL(for item: ClipItem) -> URL?
    func richData(for item: ClipItem) -> [String: Data]
}

/// The files of a store's items, in a folder of its own: `images/` and `rich/`. The history and the pinboards each have
/// one, so trimming or clearing the history never touches what is pinned.
extension ItemVault {
    /// Whether `folder` holds a file whose name starts with `prefix`: an unreadable list set aside, whose pictures and formatted
    /// copies must stay where they are until it is dealt with.
    static func hasFile(withPrefix prefix: String, in folder: URL) -> Bool {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).contains { $0.hasPrefix(prefix) }
    }

    /// Deletes the lists set aside as unreadable (named `prefix` and the time they were set aside, in seconds) before `cutoff`.
    /// One whose name has no time is kept.
    static func removeFiles(withPrefix prefix: String, setAsideBefore cutoff: Date, in folder: URL) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(prefix) {
            guard let seconds = name.dropFirst(prefix.count).split(separator: ".").first.flatMap({ TimeInterval($0) }),
                  Date(timeIntervalSince1970: seconds) < cutoff else { continue }
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}

final class ItemVault: ItemFiles {
    let folder: URL
    private var imagesFolder: URL { folder.appendingPathComponent("images", isDirectory: true) }
    private var richFolder: URL { folder.appendingPathComponent("rich", isDirectory: true) }

    init(folder: URL) {
        self.folder = folder
        for sub in [imagesFolder, richFolder] { try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true) }
    }

    func imageURL(for item: ClipItem) -> URL? { item.imageFile.map { imagesFolder.appendingPathComponent($0) } }

    func thumbnailURL(for item: ClipItem) -> URL? { item.imageFile.map { imagesFolder.appendingPathComponent("thumb-" + $0) } }

    func richData(for item: ClipItem) -> [String: Data] {
        var found: [String: Data] = [:]
        for type in item.richTypes {
            if let data = try? Data(contentsOf: richFolder.appendingPathComponent("\(item.id.uuidString).\(type)")) { found[type] = data }
        }
        return found
    }

    // MARK: Writing

    /// Keeps a picture and a small copy of it for item `id`; nil if the bytes aren't a picture.
    func storeImage(_ data: Data, for id: UUID, as name: String? = nil) -> (file: String, size: CGSize)? {
        guard let size = Self.pixelSize(of: data) else { return nil }
        let file = name ?? id.uuidString + ".png"
        do { try data.write(to: imagesFolder.appendingPathComponent(file), options: .atomic) } catch { return nil } // a picture that was not written is not stored
        if let thumbnail = Self.thumbnail(of: data) { try? thumbnail.write(to: imagesFolder.appendingPathComponent("thumb-" + file)) }
        return (file, size)
    }

    /// Turns the picture of `item` a quarter turn and keeps it under a new file name (so nothing showing the old one is stale). The
    /// old files are NOT deleted here: whoever keeps the list deletes them once the list refers to the new ones. Nil if the picture
    /// is missing, can't be turned, or the new one can't be written.
    func rotateImage(of item: ClipItem, clockwise: Bool) -> (file: String, size: CGSize, key: String)? {
        guard item.kind == .image, let url = imageURL(for: item), let data = try? Data(contentsOf: url),
              let turned = Self.rotated(data, clockwise: clockwise), let stored = storeImage(turned, for: item.id, as: "\(item.id.uuidString)-\(Int(Date().timeIntervalSince1970 * 1000)).png") else { return nil }
        return (stored.file, stored.size, ClipItem.imageKey(turned))
    }

    /// Keeps the formatted versions of text for item `id`; returns the types kept.
    func storeRich(_ rich: [String: Data], for id: UUID) -> [String] {
        var kept: [String] = []
        for (type, data) in rich.sorted(by: { $0.key < $1.key }) {
            try? data.write(to: richFolder.appendingPathComponent("\(id.uuidString).\(type)"))
            kept.append(type)
        }
        return kept
    }

    /// A copy of `item` as item `id`, with its files copied here from `source` (pinning an item from the history).
    /// Nil if its picture is missing there.
    func copy(_ item: ClipItem, from source: any ItemFiles, as id: UUID) -> ClipItem? {
        var copy = item
        copy.id = id
        if item.kind == .image {
            guard let picture = source.imageURL(for: item), FileManager.default.fileExists(atPath: picture.path) else { return nil }
            let file = id.uuidString + ".png"
            copy.imageFile = file
            try? FileManager.default.copyItem(at: picture, to: imagesFolder.appendingPathComponent(file))
            if let thumbnail = source.thumbnailURL(for: item) { try? FileManager.default.copyItem(at: thumbnail, to: imagesFolder.appendingPathComponent("thumb-" + file)) }
        }
        copy.richTypes = storeRich(source.richData(for: item), for: id)
        return copy
    }

    func delete(_ item: ClipItem) {
        if let url = imageURL(for: item) { try? FileManager.default.removeItem(at: url) }
        if let url = thumbnailURL(for: item) { try? FileManager.default.removeItem(at: url) }
        for type in item.richTypes { try? FileManager.default.removeItem(at: richFolder.appendingPathComponent("\(item.id.uuidString).\(type)")) }
    }

    /// Deletes the files no item in `items` refers to (left by a crash), or every file when `items` is empty.
    func sweep(keeping items: [ClipItem]) {
        let kept = Set(items.flatMap { item -> [String] in
            var names = item.richTypes.map { "\(item.id.uuidString).\($0)" }
            if let picture = item.imageFile { names += [picture, "thumb-" + picture] }
            return names
        })
        for folder in [imagesFolder, richFolder] {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !kept.contains(name) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            }
        }
    }

    // MARK: Pictures

    /// A picture turned a quarter turn, as PNG; nil if the bytes aren't a picture.
    static func rotated(_ data: Data, clockwise: Bool) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.height, height: image.width, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let width = CGFloat(image.width), height = CGFloat(image.height)
        context.translateBy(x: height / 2, y: width / 2)
        context.rotate(by: clockwise ? -.pi / 2 : .pi / 2) // the context's y goes up: a negative turn is clockwise on screen
        context.translateBy(x: -width / 2, y: -height / 2)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let turned = context.makeImage() else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, turned, nil)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }

    /// A picture's size in pixels; nil if the bytes aren't an image.
    static func pixelSize(of data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }

    /// A PNG of the picture no more than `maxPixel` on its long side.
    static func thumbnail(of data: Data, maxPixel: Int = 520) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixel,
              ] as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }
}

/// A JSON file written a moment after the last change, on a queue of its own: a long history takes a while to write, and
/// nothing the user does waits for it.
final class DebouncedFile<Value: Encodable> {
    let url: URL
    private let writer: DispatchQueue
    private var scheduled = false

    init(url: URL, label: String) {
        self.url = url
        writer = DispatchQueue(label: label, qos: .utility)
    }

    /// Writes `snapshot()` (read on the main thread when the write is due) 0.4 s after the first change since the last write.
    func schedule(_ snapshot: @escaping () -> Value) {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, scheduled else { return }
            scheduled = false
            let value = snapshot(), url = url
            writer.async { Self.write(value, to: url) }
        }
    }

    /// Writes `value` now and waits for it (when the app quits, in tests, and when something must be gone at once).
    func flush(_ value: Value) {
        scheduled = false
        let url = url
        writer.sync { Self.write(value, to: url) }
    }

    private static func write(_ value: Value, to url: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(value) { try? data.write(to: url, options: .atomic) }
    }
}
