import Foundation
import CoreGraphics
import CoreImage
import IOSurface
import ImageIO
import UniformTypeIdentifiers

/// 시뮬레이터 프레임버퍼(IOSurface)를 이미지로 바꾼다.
public enum SurfaceImage {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    public static func cgImage(from surface: IOSurfaceRef) -> CGImage? {
        let image = CIImage(ioSurface: surface)
        return context.createCGImage(image, from: image.extent)
    }

    public static func png(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw GestureHubError(String(localized: "PNG를 만들지 못했습니다"))
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw GestureHubError(String(localized: "PNG를 만들지 못했습니다")) }
        return data as Data
    }

    /// JPEG 인코딩. quality는 0~1(기본 0.72). 알파는 버린다.
    public static func jpeg(_ image: CGImage, quality: Double = 0.72) throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw GestureHubError("Could not create a JPEG encoder")
        }
        let q = min(1, max(0.05, quality.isFinite ? quality : 0.72))
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: q] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw GestureHubError("Could not encode JPEG") }
        return data as Data
    }

    /// 긴 변이 maxSide 픽셀이 되도록 줄인다. 이미 작거나 maxSide가 0 이하면 원본을 돌려준다.
    public static func resized(_ image: CGImage, maxSide: Int) -> CGImage {
        let longest = max(image.width, image.height)
        guard maxSide > 0, longest > maxSide else { return image }
        let scale = Double(maxSide) / Double(longest)
        let w = max(1, Int((Double(image.width) * scale).rounded())), h = max(1, Int((Double(image.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }
}
