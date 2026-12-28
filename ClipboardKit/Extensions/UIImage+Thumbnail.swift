//
//  UIImage+Thumbnail.swift
//  ClipboardKit
//

import ImageIO
import UIKit

public extension UIImage
{
    /// Larger pictures aren't worth the memory an extension would need to shrink them.
    private static let maximumPixelCount = 25_000_000

    /// Makes a small version of an image without decoding all of it first. Nil when it can't, or when the image is huge.
    static func thumbnail(of data: Data, maximumPixelSize: Int) -> UIImage?
    {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width * height <= self.maximumPixelCount else { return nil }

        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options).map { UIImage(cgImage: $0) }
    }
}
