import AppKit

/// "Copy text from the screen": the user drags a box over any text on the screen (macOS's own selection tool, the same as for
/// a screenshot), and Pasteit reads the text in it. The picture exists only for that moment: it is a temporary file, deleted
/// as soon as it has been read, and only the text is kept.
final class ScreenTextCapture {
    /// Lets the user select an area and writes the picture to the file; false if they cancelled.
    var takePicture: (URL) -> Bool = ScreenTextCapture.runScreencapture
    /// Reads the text in the picture.
    var read: (URL) -> String = TextRecognizer.recognize(fileAt:)

    private let queue = DispatchQueue(label: "pasteit.screentext", qos: .userInitiated)

    /// Asks for an area and reads it. `done` is called on the main thread: with nil if the selection was cancelled, with the
    /// text found (empty if there was none) otherwise.
    func capture(done: @escaping (String?) -> Void) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pasteit-screen-\(UUID().uuidString).png")
        queue.async { [self] in
            var text: String?
            if takePicture(file), FileManager.default.fileExists(atPath: file.path) { text = read(file) }
            try? FileManager.default.removeItem(at: file) // the picture is never kept
            DispatchQueue.main.async { done(text) }
        }
    }

    /// macOS's selection tool: a box dragged with the mouse (no window mode, no sound), written to `file`.
    static func runScreencapture(_ file: URL) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-i", "-s", "-x", file.path]
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0 && FileManager.default.fileExists(atPath: file.path)
    }

    /// Reading the screen needs Screen Recording; without it the tool captures only the wallpaper, so it is asked for first.
    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }
    static func requestPermission() { _ = CGRequestScreenCaptureAccess() }
}
