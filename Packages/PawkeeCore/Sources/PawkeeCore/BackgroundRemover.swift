import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

public enum PetImageProcessingError: Error, LocalizedError, Equatable {
    case unreadableImageData
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .unreadableImageData:
            return "Could not decode the uploaded image. Please choose a valid PNG, JPEG, HEIC, or WebP file."
        case .encodingFailed:
            return "Failed to encode the processed pet image."
        }
    }
}

public struct ProcessedPetImage: Sendable {
    public let pngData: Data
    public let backgroundRemoved: Bool
    public let pixelSize: CGSize

    public init(pngData: Data, backgroundRemoved: Bool, pixelSize: CGSize) {
        self.pngData = pngData
        self.backgroundRemoved = backgroundRemoved
        self.pixelSize = pixelSize
    }
}

/// Processes user-uploaded pet photos: removes background via Apple Vision (macOS 14+),
/// crops tightly to the pet's visible bounds, and scales to a crisp desktop-friendly size.
public struct PetImageProcessor: Sendable {
    public let maxDimension: CGFloat

    public init(maxDimension: CGFloat = 512) {
        self.maxDimension = max(64, maxDimension)
    }

    public func process(
        imageData: Data,
        removeBackground: Bool
    ) throws -> ProcessedPetImage {
        let extracted = try extractTrimmedForeground(
            imageData: imageData,
            removeBackground: removeBackground
        )
        let resized = resizeIfNeeded(extracted.cgImage, maxDimension: maxDimension) ?? extracted.cgImage

        guard let pngData = encodePNG(resized) else {
            throw PetImageProcessingError.encodingFailed
        }

        return ProcessedPetImage(
            pngData: pngData,
            backgroundRemoved: extracted.backgroundRemoved,
            pixelSize: CGSize(width: resized.width, height: resized.height)
        )
    }

    /// Extracts foreground (optionally removing background), defringes white halo, and trims transparent borders
    /// without resizing — allowing multi-pose sprite sheet slicers to normalize scale consistently across all poses.
    public func extractTrimmedForeground(
        imageData: Data,
        removeBackground: Bool
    ) throws -> (cgImage: CGImage, backgroundRemoved: Bool) {
        guard !imageData.isEmpty,
              let decodedCG = decodeCGImage(from: imageData),
              decodedCG.width > 0,
              decodedCG.height > 0
        else {
            throw PetImageProcessingError.unreadableImageData
        }

        var workingCG = decodedCG
        var didRemoveBackground = false

        if removeBackground, let maskedCG = attemptForegroundExtraction(from: decodedCG) {
            workingCG = defringeWhiteEdges(in: maskedCG) ?? maskedCG
            didRemoveBackground = true
        }

        let trimmed = trimTransparentBorders(in: workingCG) ?? workingCG
        return (trimmed, didRemoveBackground)
    }

    /// Scales a CGImage by an explicit uniform factor (<= 1.0) and encodes it as PNG.
    public func scaleAndEncodePNG(_ image: CGImage, scale: CGFloat) throws -> Data {
        let clampedScale = max(0.01, min(1.0, scale))
        let target: CGImage
        if clampedScale < 0.999 {
            let newWidth = max(1, Int((CGFloat(image.width) * clampedScale).rounded()))
            let newHeight = max(1, Int((CGFloat(image.height) * clampedScale).rounded()))
            target = resize(image, toWidth: newWidth, height: newHeight) ?? image
        } else {
            target = image
        }

        guard let pngData = encodePNG(target) else {
            throw PetImageProcessingError.encodingFailed
        }
        return pngData
    }

    private func decodeCGImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0
        else {
            return nil
        }
        let decodeCap = Int(max(maxDimension * 2, 1024))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: decodeCap,
            kCGImageSourceShouldCacheImmediately: true
        ]
        if let oriented = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return oriented
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private func attemptForegroundExtraction(from image: CGImage) -> CGImage? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
            guard let observation = request.results?.first,
                  !observation.allInstances.isEmpty
            else {
                return nil
            }
            let maskedBuffer = try observation.generateMaskedImage(
                ofInstances: observation.allInstances,
                from: handler,
                croppedToInstancesExtent: true
            )
            let ciImage = CIImage(cvPixelBuffer: maskedBuffer)
            let rect = ciImage.extent.integral
            if let rendered = CIContext(options: nil).createCGImage(ciImage, from: rect) {
                return rendered
            }
            return CIContext(options: [.useSoftwareRenderer: true]).createCGImage(ciImage, from: rect)
        } catch {
            return nil
        }
    }

    private func resizeIfNeeded(_ image: CGImage, maxDimension: CGFloat) -> CGImage? {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let maxSide = max(width, height)
        guard maxSide > maxDimension else {
            return image
        }

        let scale = maxDimension / maxSide
        let newWidth = max(1, Int((width * scale).rounded()))
        let newHeight = max(1, Int((height * scale).rounded()))
        return resize(image, toWidth: newWidth, height: newHeight)
    }

    private func resize(_ image: CGImage, toWidth newWidth: Int, height newHeight: Int) -> CGImage? {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: newWidth,
                  height: newHeight,
                  bitsPerComponent: 8,
                  bytesPerRow: newWidth * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            return nil
        }

        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))
        return ctx.makeImage()
    }

    /// Trims fully transparent outer padding around a CGImage so the pet fills its desktop box.
    private func trimTransparentBorders(in image: CGImage) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }

        // Opaque images have no transparent border to trim
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return image
        default:
            break
        }

        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: &pixels,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            return nil
        }

        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        var minX = width
        var maxX = 0
        var minY = height
        var maxY = 0
        var foundOpaque = false

        for y in 0..<height {
            let rowOffset = y * bytesPerRow
            for x in 0..<width {
                let alpha = pixels[rowOffset + x * bytesPerPixel + 3]
                if alpha > 12 {
                    foundOpaque = true
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }

        guard foundOpaque, maxX >= minX, maxY >= minY else {
            return nil
        }

        let cropRect = CGRect(
            x: minX,
            y: minY,
            width: maxX - minX + 1,
            height: maxY - minY + 1
        )
        return image.cropping(to: cropRect)
    }

    /// Softly removes semi-transparent near-white halo pixels left along fur edges after cutting out a white studio background.
    private func defringeWhiteEdges(in image: CGImage) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }

        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: &pixels,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            return nil
        }

        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        let pixelCount = width * height
        for idx in 0..<pixelCount {
            let offset = idx * 4
            let a = pixels[offset + 3]
            if a > 0 && a < 215 {
                // Un-premultiply to check if this semi-transparent edge pixel is near-white studio fringe
                let af = Float(a) / 255.0
                let r = min(255.0, Float(pixels[offset]) / af)
                let g = min(255.0, Float(pixels[offset + 1]) / af)
                let b = min(255.0, Float(pixels[offset + 2]) / af)
                if r > 225 && g > 225 && b > 225 {
                    let newA = UInt8(max(0, Int(Float(a) * 0.35)))
                    let scale = Float(newA) / max(1.0, Float(a))
                    pixels[offset] = UInt8(min(255, Int(Float(pixels[offset]) * scale)))
                    pixels[offset + 1] = UInt8(min(255, Int(Float(pixels[offset + 1]) * scale)))
                    pixels[offset + 2] = UInt8(min(255, Int(Float(pixels[offset + 2]) * scale)))
                    pixels[offset + 3] = newA
                }
            }
        }

        return ctx.makeImage()
    }

    private func encodePNG(_ cgImage: CGImage) -> Data? {
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return mutableData as Data
    }
}
