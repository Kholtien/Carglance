import Foundation
#if canImport(SwiftUI)
import SwiftUI
#endif

public enum VehiclePaint: String, CaseIterable, Codable, Sendable {
    case silver, white, black, blue, red

    public var title: String {
        switch self {
        case .silver: "Silver"
        case .white: "Pearl white"
        case .black: "Midnight black"
        case .blue: "Ocean blue"
        case .red: "Ruby red"
        }
    }

    #if canImport(SwiftUI)
    public func image(widget: Bool = false, compact: Bool = false) -> Image {
        Image("Car-\(rawValue)\(compact ? "-compact" : widget ? "-widget" : "")", bundle: .module)
    }
    #endif
    #if canImport(UIKit)
    public var exterior: UIImage? { UIImage(named: "Car-\(rawValue)", in: .module, compatibleWith: nil) }
    public var cabin: UIImage? { UIImage(named: "Cabin-\(rawValue)", in: .module, compatibleWith: nil) }
    #endif
}
