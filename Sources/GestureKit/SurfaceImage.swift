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
}
