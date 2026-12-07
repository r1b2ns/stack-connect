import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import StackConnect

/// Choose Photo's QR reader: Vision first, Core Image when Vision throws or
/// finds nothing (Vision fails on the Simulator with "Could not create
/// inference context", which made every picture read as "No QR code").
final class AuthenticatorQRImageDecoderTests: XCTestCase {

    private struct DetectorFailure: Error {}

    private struct StubDetector: AuthenticatorQRDetecting {
        let name: String
        let result: Result<[String], DetectorFailure>

        func detect(in image: CGImage) throws -> [String] {
            try result.get()
        }
    }

    private let totpLink = "otpauth://totp/GitHub:dana@example.com?secret=JBSWY3DPEHPK3PXP&issuer=GitHub"

    /// A Google Authenticator export of five accounts, as dense as the real one.
    private var migrationLink: String {
        let entries = [
            ("GitHub", "dana@example.com"),
            ("Amazon Web Services", "dana.ops@example.com"),
            ("Google", "dana.avery@gmail.com"),
            ("Dropbox", "dana@example.org"),
            ("Microsoft", "dana.avery@outlook.com")
        ].enumerated().map { index, item in
            MigrationPayloadFixture.Entry(
                secret: Data((0..<20).map { UInt8(truncatingIfNeeded: $0 * 7 + index * 31) }),
                name: "\(item.0):\(item.1)",
                issuer: item.0
            )
        }
        return MigrationPayloadFixture.link(MigrationPayloadFixture.payload(entries, batchSize: 1, batchIndex: 0, batchId: 1_234_567))
    }

    private func image(width: Int = 10, height: Int = 10) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(UIColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    /// A PNG of `payload`'s QR code, `moduleSize` points per module, with a
    /// white quiet zone.
    private func qrPNG(_ payload: String, moduleSize: CGFloat = 10) throws -> Data {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        let code = try XCTUnwrap(filter.outputImage)
            .transformed(by: CGAffineTransform(scaleX: moduleSize, y: moduleSize))
        let margin = moduleSize * 4
        let canvas = CGRect(x: 0, y: 0, width: code.extent.width + margin * 2, height: code.extent.height + margin * 2)
        let composed = code
            .transformed(by: CGAffineTransform(translationX: margin, y: margin))
            .composited(over: CIImage(color: .white).cropped(to: canvas))
        let cgImage = try XCTUnwrap(CIContext().createCGImage(composed, from: canvas))
        return try XCTUnwrap(UIImage(cgImage: cgImage).pngData())
    }

    /// `image` encoded as a JPEG tagged with an EXIF `orientation`.
    private func jpeg(_ image: CGImage, orientation: CGImagePropertyOrientation) throws -> Data {
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation.rawValue] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    // MARK: - Fallback

    func testVisionResultIsUsedWhenItFindsCodes() {
        let payloads = SystemAuthenticatorQRImageDecoder.payloads(
            in: image(),
            primary: StubDetector(name: "Vision", result: .success(["a", "b"])),
            fallback: StubDetector(name: "CoreImage", result: .success(["c"]))
        )

        XCTAssertEqual(payloads, ["a", "b"])
    }

    func testFallsBackToCoreImageWhenVisionThrows() {
        let payloads = SystemAuthenticatorQRImageDecoder.payloads(
            in: image(),
            primary: StubDetector(name: "Vision", result: .failure(DetectorFailure())),
            fallback: StubDetector(name: "CoreImage", result: .success(["c"]))
        )

        XCTAssertEqual(payloads, ["c"])
    }

    func testFallsBackToCoreImageWhenVisionFindsNothing() {
        let payloads = SystemAuthenticatorQRImageDecoder.payloads(
            in: image(),
            primary: StubDetector(name: "Vision", result: .success([])),
            fallback: StubDetector(name: "CoreImage", result: .success(["c", "d"]))
        )

        XCTAssertEqual(payloads, ["c", "d"])
    }

    func testNothingWhenBothDetectorsFail() {
        let payloads = SystemAuthenticatorQRImageDecoder.payloads(
            in: image(),
            primary: StubDetector(name: "Vision", result: .failure(DetectorFailure())),
            fallback: StubDetector(name: "CoreImage", result: .failure(DetectorFailure()))
        )

        XCTAssertEqual(payloads, [])
    }

    func testPayloadsAreDeduplicatedInOrder() {
        let payloads = SystemAuthenticatorQRImageDecoder.payloads(
            in: image(),
            primary: StubDetector(name: "Vision", result: .success([])),
            fallback: StubDetector(name: "CoreImage", result: .success(["b", "a", "b", "c", "a"]))
        )

        XCTAssertEqual(payloads, ["b", "a", "c"])
    }

    // MARK: - Loading

    func testLoaderAppliesTheEXIFOrientation() throws {
        let data = try jpeg(image(width: 120, height: 40), orientation: .right)

        let upright = try XCTUnwrap(AuthenticatorQRImageLoader.uprightImage(from: data))

        XCTAssertEqual(upright.width, 40)
        XCTAssertEqual(upright.height, 120)
    }

    func testLoaderScalesDownVeryLargePictures() throws {
        let data = try XCTUnwrap(UIImage(cgImage: image(width: 4000, height: 1000)).pngData())

        let scaled = try XCTUnwrap(AuthenticatorQRImageLoader.uprightImage(from: data))

        XCTAssertEqual(max(scaled.width, scaled.height), AuthenticatorQRImageLoader.maximumPixelSize)
        XCTAssertEqual(scaled.width / scaled.height, 4)
    }

    func testLoaderRefusesData() {
        XCTAssertNil(AuthenticatorQRImageLoader.uprightImage(from: Data("not a picture".utf8)))
    }

    // MARK: - Real detectors (regression: must pass on the Simulator)

    func testDecodesASetupCodePicture() async throws {
        let payloads = await SystemAuthenticatorQRImageDecoder().payloads(in: try qrPNG(totpLink))

        XCTAssertEqual(payloads, [totpLink])
    }

    func testDecodesAGoogleAuthenticatorExportPicture() async throws {
        let link = migrationLink
        XCTAssertGreaterThan(link.count, 400, "As long as a real five-account export")

        let payloads = await SystemAuthenticatorQRImageDecoder().payloads(in: try qrPNG(link))

        XCTAssertEqual(payloads, [link])
        XCTAssertEqual(try GoogleAuthenticatorMigrationParser.parse(try XCTUnwrap(payloads.first)).result.drafts.count, 5)
    }

    func testDecodesAVeryLargeExportPicture() async throws {
        let link = migrationLink
        let data = try qrPNG(link, moduleSize: 60)
        let size = try XCTUnwrap(UIImage(data: data)?.cgImage)
        XCTAssertGreaterThan(max(size.width, size.height), AuthenticatorQRImageLoader.maximumPixelSize, "Scaled down before detection")

        let payloads = await SystemAuthenticatorQRImageDecoder().payloads(in: data)

        XCTAssertEqual(payloads, [link])
    }
}
