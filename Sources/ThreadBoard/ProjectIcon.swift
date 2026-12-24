import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ProjectSymbol: String, CaseIterable, Codable, Identifiable {
    case android = "Android", apple = "Apple", web = "Web", ai = "AI", api = "API"
    case data = "Data", server = "Server", design = "Design", terminal = "CLI", desktop = "Desktop"
    var id: Self { self }
}

struct ProjectIconStyle: Codable, Equatable {
    // Decode older preferences without following their paths or looking up artwork.
    enum Base: Codable, Equatable {
        case initial, thumbnail(Data)
        case automatic, image(String)
    }
    enum Overlay: Codable, Equatable {
        case none, symbol(ProjectSymbol), thumbnail(Data)
        case automatic, image(String)
    }
    var base: Base = .initial
    var overlay: Overlay = .none

    var iconData: Data? {
        if case .thumbnail(let data) = base { return data }
        return nil
    }

    var badge: Overlay {
        switch overlay {
        case .automatic, .image: .none
        default: overlay
        }
    }
}

enum ProjectArtwork {
    static func importDrop(_ providers: [NSItemProvider], completion: @escaping @MainActor (Data?) -> Void) -> Bool {
        guard providers.count == 1, let provider = providers.first else { return false }
        // A provider's temporary file only exists until its completion handler returns.
        let read: @Sendable (URL?, Error?) -> Void = { url, _ in
            let data = url.flatMap { importImage($0) }
            DispatchQueue.main.async { completion(data) }
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier, completionHandler: read)
        } else if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            // Finder may offer only a file URL.
            _ = provider.loadObject(ofClass: URL.self, completionHandler: read)
        } else {
            return false
        }
        return true
    }

    // Store a small PNG so drawing a tile never needs the original file or its containing folder.
    static func importImage(_ url: URL, badge: Bool = false) -> Data? {
        guard url.isFileURL, (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: badge ? 48 : 84,
              ] as CFDictionary) else { return nil }
        return png(image)
    }

    // Keep just the display pixels, without source metadata or 16-bit color planes.
    static func png(_ image: CGImage) -> Data? {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let thumbnail = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, thumbnail, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
