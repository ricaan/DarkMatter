import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Vision

struct ImageInspectionResult: Sendable {
    let width: Int
    let height: Int
    let format: String
    let ocrText: String
    let jpegDataURL: String?
    let thumbnailData: Data?
}

/// Pure local Apple Vision OCR + ImageIO/AppKit multimodal encoder.
/// Always call from a background thread/Task.detached — NEVER on @MainActor.
enum ImageInspector {
    static let supportedExtensions: Set<String> = [
        "jpg", "jpeg", "png", "webp", "heic", "heif", "gif", "tiff", "tif", "bmp"
    ]

    nonisolated static func isImage(_ url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }

    /// The picture as it is seen. Phones save vertical photos lying down, with a note on how to turn them.
    private nonisolated static func upright(_ src: CGImageSource) -> CGImage? {
        let info = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        guard let turn = info?[kCGImagePropertyOrientation] as? Int, turn != 1,
              let width = info?[kCGImagePropertyPixelWidth] as? Int, let height = info?[kCGImagePropertyPixelHeight] as? Int else {
            return CGImageSourceCreateImageAtIndex(src, 0, nil)
        }
        return CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height)
        ] as CFDictionary)
    }

    /// Fast thumbnail + resized JPEG encoding without invoking ANE/Vision OCR (typically <25ms).
    nonisolated static func encodeOnly(url: URL, maxEdge: CGFloat = 896) -> (width: Int, height: Int, format: String, jpegDataURL: String?, thumbnailData: Data?)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = upright(src) else {
            return nil
        }
        let width = cgImage.width
        let height = cgImage.height
        let format = url.pathExtension.uppercased()
        let resized = resizeIfNeeded(cgImage, maxEdge: maxEdge)
        let jpegData = encodeJPEG(resized, quality: 0.78)
        let dataURL = jpegData.map { "data:image/jpeg;base64,\($0.base64EncodedString())" }
        let thumbImg = resizeIfNeeded(cgImage, maxEdge: 120)
        let thumbData = encodeJPEG(thumbImg, quality: 0.72)
        return (width, height, format, dataURL, thumbData)
    }

    /// Full image inspection with OCR. Uses `.fast` by default to avoid ANE AOT compile hangs
    /// (especially under macOS Low Power Mode); `.accurate` is reserved for explicit tool calls.
    nonisolated static func inspect(url: URL, maxEdge: CGFloat = 896, accurateOCR: Bool = false) -> ImageInspectionResult? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = upright(src) else {
            return nil
        }

        let width = cgImage.width
        let height = cgImage.height
        let format = url.pathExtension.uppercased()

        let ocrText = recognizeText(in: cgImage, accurate: accurateOCR)
        let resized = resizeIfNeeded(cgImage, maxEdge: maxEdge)
        let jpegData = encodeJPEG(resized, quality: 0.78)
        let dataURL = jpegData.map { "data:image/jpeg;base64,\($0.base64EncodedString())" }

        let thumbImg = resizeIfNeeded(cgImage, maxEdge: 120)
        let thumbData = encodeJPEG(thumbImg, quality: 0.72)

        return ImageInspectionResult(
            width: width,
            height: height,
            format: format,
            ocrText: ocrText,
            jpegDataURL: dataURL,
            thumbnailData: thumbData
        )
    }

    nonisolated static func recognizeText(in cgImage: CGImage, accurate: Bool = false) -> String {
        var recognizedLines: [String] = []
        let request = VNRecognizeTextRequest { req, _ in
            guard let observations = req.results as? [VNRecognizedTextObservation] else { return }
            for obs in observations {
                if let top = obs.topCandidates(1).first {
                    let line = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !line.isEmpty { recognizedLines.append(line) }
                }
            }
        }
        // `.fast` runs instantaneously without triggering ANE E5 AOT compilation stalls.
        request.recognitionLevel = accurate ? .accurate : .fast
        request.usesLanguageCorrection = accurate
        request.recognitionLanguages = ["es-ES", "en-US"]
        if #available(macOS 13.0, *) {
            request.usesCPUOnly = !accurate
        }

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([request])
        return recognizedLines.joined(separator: "\n")
    }

    private nonisolated static func resizeIfNeeded(_ image: CGImage, maxEdge: CGFloat) -> CGImage {
        let w = CGFloat(image.width)
        let h = CGFloat(image.height)
        let longest = max(w, h)
        guard longest > maxEdge, longest > 0 else { return image }

        let scale = maxEdge / longest
        let nw = max(1, Int((w * scale).rounded()))
        let nh = max(1, Int((h * scale).rounded()))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: nw,
            height: nh,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: nw, height: nh))
        return ctx.makeImage() ?? image
    }

    private nonisolated static func encodeJPEG(_ image: CGImage, quality: CGFloat) -> Data? {
        let rep = NSBitmapImageRep(cgImage: image)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: quality])
    }
}
