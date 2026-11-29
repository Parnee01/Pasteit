import AppKit
import ImageIO
import Vision

/// Reads the text in a picture, on this Mac: Apple's Vision framework, nothing sent anywhere.
enum TextRecognizer {
    /// The text found in `image`, line by line in the order Vision reads it; empty if there is none.
    static func recognize(_ image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true // without this Vision reads English only: Japanese, Russian or Arabic comes back empty or garbled
        do { try VNImageRequestHandler(cgImage: image, options: [:]).perform([request]) } catch { return "" }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func recognize(fileAt url: URL) -> String {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return "" }
        return recognize(image)
    }
}
