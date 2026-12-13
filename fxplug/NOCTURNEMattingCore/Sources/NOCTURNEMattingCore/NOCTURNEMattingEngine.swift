import CoreImage
import CoreVideo
import Foundation
import Vision

public enum NOCTURNEBackgroundMode: String, CaseIterable, Sendable {
    case transparent, image, video, original
}

public enum NOCTURNEFitMode: String, CaseIterable, Sendable {
    case cover, contain, stretch
}

public enum NOCTURNEQuality: String, CaseIterable, Sendable {
    case fast, balanced, accurate

    fileprivate var visionLevel: VNGeneratePersonSegmentationRequest.QualityLevel {
        switch self {
        case .fast: return .fast
        case .balanced: return .balanced
        case .accurate: return .accurate
        }
    }
}

public enum NOCTURNEMattingError: Error {
    case noPersonMask
}

/// Offline Vision person matting and Core Image compositing primitives.
/// The caller owns frame scheduling and supplies the time-matched video
/// background frame when video replacement is selected.
public final class NOCTURNEMattingEngine {
    // Reuse the Vision request instead of allocating a new model request for
    // every timeline frame. FxPlug render calls may arrive concurrently, so
    // serialize access to this request. The host can maintain one engine per
    // render instance to avoid contention between independent clips.
    private let segmentationRequest = VNGeneratePersonSegmentationRequest()
    private let requestLock = NSLock()

    public init() {
        segmentationRequest.outputPixelFormat = kCVPixelFormatType_OneComponent8
    }

    /// Produces an 8-bit grayscale person matte from one source video frame.
    /// Reuses the request object across frames; callers can choose fast preview
    /// or higher-quality final rendering. This method is safe for concurrent
    /// callers, although one engine serializes its Vision requests.
    public func makePersonMask(
        from frame: CVPixelBuffer,
        quality: NOCTURNEQuality = .balanced
    ) throws -> CVPixelBuffer {
        requestLock.lock()
        defer { requestLock.unlock() }

        segmentationRequest.qualityLevel = quality.visionLevel
        let handler = VNImageRequestHandler(cvPixelBuffer: frame, options: [:])
        try handler.perform([segmentationRequest])

        guard let mask = segmentationRequest.results?.first?.pixelBuffer else {
            throw NOCTURNEMattingError.noPersonMask
        }
        return mask
    }

    /// Composites a source frame using its person matte.
    public func composite(
        source: CIImage,
        mask: CIImage,
        mode: NOCTURNEBackgroundMode,
        background: CIImage? = nil,
        fit: NOCTURNEFitMode = .cover
    ) -> CIImage {
        let extent = source.extent
        guard mode != .original else { return source }

        let backdrop: CIImage
        switch mode {
        case .transparent:
            backdrop = CIImage(color: .clear).cropped(to: extent)
        case .image, .video:
            guard let background else { return source }
            backdrop = Self.fit(background, to: extent, mode: fit)
        case .original:
            return source
        }

        let normalizedMask = Self.fit(mask, to: extent, mode: .stretch)
        return source.applyingFilter(
            "CIBlendWithMask",
            parameters: [
                kCIInputBackgroundImageKey: backdrop,
                kCIInputMaskImageKey: normalizedMask
            ]
        ).cropped(to: extent)
    }

    /// Maps an image into the target coordinate space with cover, contain,
    /// or stretch behavior, then crops to the target frame.
    public static func fit(_ image: CIImage, to target: CGRect, mode: NOCTURNEFitMode) -> CIImage {
        let input = image.extent
        guard input.width > 0, input.height > 0,
              target.width > 0, target.height > 0 else {
            return CIImage(color: .clear).cropped(to: target)
        }

        let sx = target.width / input.width
        let sy = target.height / input.height
        let scaleX: CGFloat
        let scaleY: CGFloat

        switch mode {
        case .stretch:
            scaleX = sx
            scaleY = sy
        case .cover:
            let scale = max(sx, sy)
            scaleX = scale
            scaleY = scale
        case .contain:
            let scale = min(sx, sy)
            scaleX = scale
            scaleY = scale
        }

        let scaled = image.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
        let scaledExtent = scaled.extent
        let translated = scaled.transformed(by: CGAffineTransform(
            translationX: target.midX - scaledExtent.midX,
            y: target.midY - scaledExtent.midY
        ))
        return translated.cropped(to: target)
    }
}
