import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import WhatNextCore

/// Reads a pasted picture and makes it small enough to keep in the library and send with every sync.
enum PictureLoader {
    #if os(macOS)
    /// A picture copied in Finder comes as a file, along with an image that is only its icon.
    static let types: [UTType] = [.fileURL, .image]
    #else
    static let types: [UTType] = [.image]
    #endif

    /// Sharp on the largest paper the app shows
    private static let widest = [1000, 700, 450]
    private static let bytes = 250_000

    /// The picture as base64, and its height for a width of 1.
    /// Reading starts before this returns, because the system allows it only while the paste is being handled.
    @MainActor
    static func load(_ provider: NSItemProvider) -> Task<(image: String, ratio: Double)?, Never> {
        let (stream, reading) = AsyncStream<Data?>.makeStream()
        read(provider) { data in
            reading.yield(data)
            reading.finish()
        }
        return Task.detached {
            for await data in stream { return data.flatMap(shrink) }
            return nil
        }
    }

    @MainActor
    private static func read(_ provider: NSItemProvider, _ done: @escaping @Sendable (Data?) -> Void) {
        #if os(macOS)
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true else { return done(nil) }
                let opened = url.startAccessingSecurityScopedResource()
                defer { if opened { url.stopAccessingSecurityScopedResource() } }
                done(try? Data(contentsOf: url))
            }
            return
        }
        #endif
        // Apps also offer pictures in formats of their own, which nothing else reads.
        let readable = Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])
        guard let type = provider.registeredTypeIdentifiers.first(where: readable.contains) else { return done(nil) }
        _ = provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in done(data) }
    }

    static func shrink(_ data: Data) -> (image: String, ratio: Double)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        var best: (Data, CGImage)?
        for side in widest {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side,
                kCGImageSourceCreateThumbnailWithTransform: true, // Photos are often stored on their side.
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            let clear = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
            guard let small = encode(image, .heic) ?? encode(image, clear ? .png : .jpeg) else { return nil }
            best = (small, image)
            if small.count <= bytes { break }
        }
        return best.map { ($0.base64EncodedString(), Double($1.height) / Double($1.width)) }
    }

    private static func encode(_ image: CGImage, _ type: UTType) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
