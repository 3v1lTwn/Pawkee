import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import PawkeeCore

@Suite("PetImageProcessor Tests")
struct PetImageProcessorTests {
    private func makeTestPNG(
        width: Int,
        height: Int,
        opaqueRect: CGRect
    ) -> Data {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(red: 0.9, green: 0.4, blue: 0.2, alpha: 1.0))
        ctx.fill(opaqueRect)

        let cgImage = ctx.makeImage()!
        let mutableData = NSMutableData()
        let dest = CGImageDestinationCreateWithData(
            mutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        )!
        CGImageDestinationAddImage(dest, cgImage, nil)
        CGImageDestinationFinalize(dest)
        return mutableData as Data
    }

    @Test("Rejects empty and invalid image bytes")
    func rejectsInvalidData() {
        let processor = PetImageProcessor(maxDimension: 256)

        #expect(throws: PetImageProcessingError.unreadableImageData) {
            try processor.process(imageData: Data(), removeBackground: false)
        }

        #expect(throws: PetImageProcessingError.unreadableImageData) {
            try processor.process(imageData: Data("hello not an image".utf8), removeBackground: true)
        }
    }

    @Test("Trims transparent borders when background removal is disabled")
    func trimsTransparentBorders() throws {
        let png = makeTestPNG(
            width: 200,
            height: 200,
            opaqueRect: CGRect(x: 50, y: 50, width: 60, height: 80)
        )
        let processor = PetImageProcessor(maxDimension: 512)
        let result = try processor.process(imageData: png, removeBackground: false)

        #expect(!result.pngData.isEmpty)
        #expect(!result.backgroundRemoved)
        #expect(result.pixelSize.width == 60)
        #expect(result.pixelSize.height == 80)
    }

    @Test("Downscales oversized images to maxDimension")
    func downscalesLargeImage() throws {
        let png = makeTestPNG(
            width: 800,
            height: 400,
            opaqueRect: CGRect(x: 0, y: 0, width: 800, height: 400)
        )
        let processor = PetImageProcessor(maxDimension: 200)
        let result = try processor.process(imageData: png, removeBackground: false)

        #expect(result.pixelSize.width <= 200)
        #expect(result.pixelSize.height <= 100)
    }

    @Test("Background removal pipeline succeeds or falls back cleanly without throwing")
    func backgroundRemovalPipeline() throws {
        let png = makeTestPNG(
            width: 200,
            height: 200,
            opaqueRect: CGRect(x: 40, y: 40, width: 120, height: 120)
        )
        let processor = PetImageProcessor(maxDimension: 256)
        let result = try processor.process(imageData: png, removeBackground: true)

        #expect(!result.pngData.isEmpty)
        #expect(result.pixelSize.width > 0)
        #expect(result.pixelSize.height > 0)
    }

    @Test("Asymmetric transparent border trim preserves actual opaque pixels without Y-flip")
    func asymmetricTrimPreservesPixels() throws {
        // Draw opaque rect near top-left in CGContext coordinates (y=150..180 in 200px image)
        let png = makeTestPNG(
            width: 200,
            height: 200,
            opaqueRect: CGRect(x: 10, y: 150, width: 40, height: 30)
        )
        let processor = PetImageProcessor(maxDimension: 512)
        let result = try processor.process(imageData: png, removeBackground: false)

        #expect(result.pixelSize.width == 40)
        #expect(result.pixelSize.height == 30)

        // Decode cropped PNG and verify center pixel is opaque orange-red (not transparent)
        let source = try #require(CGImageSourceCreateWithData(result.pngData as CFData, nil))
        let cg = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var pixel = [UInt8](repeating: 0, count: 4)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try #require(CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.draw(cg, in: CGRect(x: -20, y: -15, width: 40, height: 30))
        #expect(pixel[3] > 200)
        #expect(pixel[0] > 180)
    }

    @Test("Respects EXIF orientation 6 (90° CW) on JPEG images")
    func respectsExifOrientation() throws {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: 600,
            height: 300,
            bitsPerComponent: 8,
            bytesPerRow: 600 * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        ctx.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 300))
        let cgImage = ctx.makeImage()!

        let jpegData = NSMutableData()
        let dest = CGImageDestinationCreateWithData(jpegData, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cgImage, [kCGImagePropertyOrientation: 6] as CFDictionary)
        CGImageDestinationFinalize(dest)

        let processor = PetImageProcessor(maxDimension: 200)
        let result = try processor.process(imageData: jpegData as Data, removeBackground: false)

        // 600x300 rotated 90° CW becomes 300x600, then downscaled to 100x200
        #expect(result.pixelSize.width == 100)
        #expect(result.pixelSize.height == 200)
    }
}
