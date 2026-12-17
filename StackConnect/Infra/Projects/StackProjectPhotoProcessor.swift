import UIKit

enum StackProjectPhotoError: Error, Equatable {
    /// The data isn't an image this device can read.
    case unreadable
    /// The image couldn't be encoded.
    case encoding
}

/// Turns a picked photo into a project icon.
protocol StackProjectPhotoProcessing: Sendable {
    /// The centered square of the image, downscaled to at most `maxSide`
    /// pixels, as JPEG.
    func squareJPEG(from data: Data) throws -> Data
}

/// `StackProjectPhotoProcessing` with UIKit: the photo's orientation is
/// applied, the centered square kept, at most 512 × 512 pixels.
struct StackProjectPhotoProcessor: StackProjectPhotoProcessing {

    var maxSide: CGFloat = 512
    var quality: CGFloat = 0.85

    func squareJPEG(from data: Data) throws -> Data {
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else {
            throw StackProjectPhotoError.unreadable
        }
        // `image.size` is in points with the orientation applied.
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        let side = min(maxSide, min(pixelWidth, pixelHeight)).rounded(.down)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        // Fill the square with the image (aspect fill), centered.
        let fill = max(side / pixelWidth, side / pixelHeight)
        let drawSize = CGSize(width: pixelWidth * fill, height: pixelHeight * fill)
        let origin = CGPoint(x: (side - drawSize.width) / 2, y: (side - drawSize.height) / 2)
        let output = renderer.jpegData(withCompressionQuality: quality) { _ in
            image.draw(in: CGRect(origin: origin, size: drawSize))
        }
        guard !output.isEmpty else { throw StackProjectPhotoError.encoding }
        return output
    }
}
