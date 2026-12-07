import SwiftUI

#if canImport(UIKit)
import UIKit

public typealias PlatformImage = UIImage
public typealias PlatformEdgeInsets = UIEdgeInsets

extension Image {
    init(platformImage: PlatformImage) {
        self.init(uiImage: platformImage)
    }
}

extension Color {
    static var platformBackground: Color { Color(uiColor: .systemBackground) }
}

extension UIImage {
    nonisolated var platformCGImage: CGImage? { cgImage }

    nonisolated func withBlurredCGImage(_ cgImage: CGImage) -> UIImage {
        UIImage(cgImage: cgImage, scale: scale, orientation: imageOrientation)
    }

    nonisolated var jpegRepresentation: Data? { jpegData(compressionQuality: 0.8) }

    nonisolated static func decodedForDisplay(_ data: Data) -> UIImage? {
        UIImage(data: data)?.preparingForDisplay()
    }
}
#else
import AppKit

public typealias PlatformImage = NSImage
public typealias PlatformEdgeInsets = NSEdgeInsets

extension Image {
    init(platformImage: PlatformImage) {
        self.init(nsImage: platformImage)
    }
}

extension Color {
    static var platformBackground: Color { Color(nsColor: .windowBackgroundColor) }
}

extension NSImage {
    nonisolated var platformCGImage: CGImage? {
        cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    nonisolated var scale: CGFloat {
        guard size.width > 0, let cgImage = platformCGImage else { return 1 }
        return CGFloat(cgImage.width) / size.width
    }

    nonisolated func withBlurredCGImage(_ cgImage: CGImage) -> NSImage {
        NSImage(cgImage: cgImage, size: size)
    }

    nonisolated var jpegRepresentation: Data? {
        guard let cgImage = platformCGImage else { return nil }
        return NSBitmapImageRep(cgImage: cgImage)
            .representation(using: .jpeg, properties: [.compressionFactor: 0.8])
    }

    /// Decoded to a bitmap up front, so the first draw does no decoding.
    nonisolated static func decodedForDisplay(_ data: Data) -> NSImage? {
        guard let rep = NSBitmapImageRep(data: data), let cgImage = rep.cgImage else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: rep.pixelsWide, height: rep.pixelsHigh))
    }
}
#endif
