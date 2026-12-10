import CoreGraphics
import Vision

/// On-device OCR via the Vision framework. No network, no account.
public enum TextRecognizer {
    /// Recognizes text in `image` and returns it as newline-separated lines, top to bottom.
    /// Languages default to Italian then English; recognition and correction run on-device.
    public static func recognize(_ image: CGImage,
                                 languages: [String] = ["it-IT", "en-US"]) async -> String {
        await withCheckedContinuation { (cont: CheckedContinuation<String, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest { req, _ in
                    let observations = (req.results as? [VNRecognizedTextObservation]) ?? []
                    let lines = observations
                        // Vision's bounding boxes use a bottom-left origin; higher maxY == higher on screen.
                        .sorted { $0.boundingBox.maxY > $1.boundingBox.maxY }
                        .compactMap { $0.topCandidates(1).first?.string }
                    cont.resume(returning: lines.joined(separator: "\n"))
                }
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.recognitionLanguages = languages
                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                do { try handler.perform([request]) }
                catch { cont.resume(returning: "") }
            }
        }
    }
}
