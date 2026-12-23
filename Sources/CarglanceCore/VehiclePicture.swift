import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

/// The provider's picture of the selected car, shared with the widgets.
public struct VehiclePicture: Sendable {
    public enum Size: String, CaseIterable, Sendable {
        case full, widget, compact

        // Widgets and Live Activities reject images much larger than they display.
        var width: Int {
            switch self { case .full: 1050; case .widget: 480; case .compact: 96 }
        }
    }
    enum Failure: Error { case unavailable, invalid }

    private let folder: URL?
    private var source: URL? { folder?.appending(path: "source") }

    public init(folder: URL? = shared) { self.folder = folder }

    public static var shared: URL? {
        SnapshotStore.group
            .flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }?
            .appending(path: "VehiclePicture")
    }

    public func file(_ size: Size) -> URL? { folder?.appending(path: size.rawValue + ".png") }

    public var isAvailable: Bool { file(.widget).map { FileManager.default.fileExists(atPath: $0.path()) } ?? false }

    #if canImport(UIKit)
    public func image(_ size: Size) -> UIImage? {
        file(size).flatMap { UIImage(contentsOfFile: $0.path()) }
    }
    #endif

    private static func key(_ url: URL) -> Data { Data(SHA256.hash(data: Data(url.absoluteString.utf8))) }

    public func holds(_ url: URL) -> Bool {
        guard let source, let saved = try? Data(contentsOf: source) else { return false }
        return saved == Self.key(url)
    }

    /// Follows the link in `Vehicle.picture`, without cookies or credentials.
    @concurrent
    public func download(_ url: URL, session: URLSession = URLSession(configuration: .ephemeral)) async throws {
        guard url.scheme == "https" else { throw Failure.invalid }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 8_000_000 else { throw Failure.unavailable }
        try Task.checkCancellation()
        try save(data, from: url)
    }

    func save(_ data: Data, from url: URL) throws {
        guard let folder, let source else { throw Failure.unavailable }
        guard let image = CGImageSourceCreateWithData(data as CFData, nil)
            .flatMap({ CGImageSourceCreateImageAtIndex($0, 0, nil) }),
              (200...4096).contains(image.width), (80...4096).contains(image.height) else { throw Failure.invalid }
        let car = Self.trimmed(image)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The key goes last, so an interrupted save is downloaded again.
        try? FileManager.default.removeItem(at: source)
        for size in Size.allCases {
            try Self.png(car, width: min(size.width, car.width))
                .write(to: folder.appending(path: size.rawValue + ".png"),
                       options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        try Self.key(url).write(to: source, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    public func clear() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    private static func context(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// Removes the empty margin so every car fills the same space as the built-in artwork.
    static func trimmed(_ image: CGImage) -> CGImage {
        let width = image.width, height = image.height
        guard let canvas = context(width: width, height: height) else { return image }
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let pixels = canvas.data?.assumingMemoryBound(to: UInt8.self) else { return image }
        var left = width, right = -1, top = height, bottom = -1
        for y in 0..<height {
            for x in 0..<width where pixels[(y * width + x) * 4 + 3] > 96 {
                left = min(left, x); right = max(right, x)
                top = min(top, y); bottom = max(bottom, y)
            }
        }
        guard right > left, bottom > top else { return image }
        // A ground shadow can be wider than the car. Fade it out inside a narrow margin instead of cutting it off.
        let margin = width / 40
        let minX = max(0, left - margin), maxX = min(width - 1, right + margin)
        let minY = max(0, top - 2), maxY = min(height - 1, bottom + margin)
        for y in minY...maxY {
            for x in minX...maxX {
                let distance = min(x - left + margin, right + margin - x, bottom + margin - y)
                guard distance < margin else { continue }
                let pixel = (y * width + x) * 4
                for channel in 0..<4 { pixels[pixel + channel] = UInt8(Int(pixels[pixel + channel]) * max(0, distance) / margin) }
            }
        }
        return canvas.makeImage()?.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)) ?? image
    }

    private static func png(_ image: CGImage, width: Int) throws -> Data {
        let height = max(1, image.height * width / image.width)
        guard let canvas = context(width: width, height: height) else { throw Failure.invalid }
        canvas.interpolationQuality = .high
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        guard let scaled = canvas.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw Failure.invalid
        }
        CGImageDestinationAddImage(destination, scaled, nil)
        guard CGImageDestinationFinalize(destination) else { throw Failure.invalid }
        return data as Data
    }
}
