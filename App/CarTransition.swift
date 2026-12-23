import CarglanceCore
import SwiftUI
import UIKit

enum CabinGeometry {
    static func length(in size: CGSize, largeText: Bool) -> CGFloat {
        min(size.height, max(0, size.width - (largeText ? 0 : 176)) / 0.48)
    }
}

struct OverheadCar<Markers: View>: View {
    @ObservedObject var model: AppModel
    let detail: Detail
    @ViewBuilder var markers: (CGSize, CGFloat) -> Markers
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase
    @State private var visible = false

    var body: some View {
        GeometryReader { bounds in
            let size = bounds.size
            let length = CabinGeometry.length(in: size, largeText: typeSize.isAccessibilitySize)
            if reduceMotion || model.selected.artwork != .saloon {
                scene(size: size, length: length)
            } else {
                CarTransitionEndpoint(pose: .cabin, paint: model.paint,
                                      mirrored: model.selected.steeringOnRight, largeText: typeSize.isAccessibilitySize) {
                    scene(size: size, length: length)
                }
            }
        }
        .frame(maxWidth: 440)
        .frame(height: 354)
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }

    @ViewBuilder private var overhead: some View {
        if model.selected.artwork == .saloon {
            Image(uiImage: model.paint.cabin ?? UIImage()).resizable().scaledToFit()
        } else {
            CarPlan()
        }
    }

    private func scene(size: CGSize, length: CGFloat) -> some View {
        ZStack {
            overhead
                .frame(width: length * 0.48, height: length)
                .scaleEffect(x: model.selected.steeringOnRight ? -1 : 1, y: 1)
                .shadow(color: .black.opacity(0.22), radius: 10, y: 8)
                .overlay {
                    if detail == .climate && model.climateState.currentValue == true {
                        CabinAirflow(animated: visible && !reduceMotion && phase == .active)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isImage)
                .accessibilityLabel(model.selected.artwork == .saloon ? "\(model.paint.title) \(model.selected.name) from above" :
                                        "Overhead diagram of \(model.selected.name)")
                .accessibilityIdentifier("\(detail.rawValue).overhead")
            markers(size, length)
                .environment(\.layoutDirection, .leftToRight)
        }
        .frame(width: size.width, height: size.height)
    }
}

enum CarPose { case exterior, cabin }

// Keep both endpoints in their original scroll views. Only the car travels above
// the navigation transition; UIKit owns the back button, gesture and cancellation.
struct CarTransitionEndpoint<Content: View>: UIViewControllerRepresentable {
    let pose: CarPose
    let paint: VehiclePaint
    var mirrored = false
    var largeText = false
    @ViewBuilder var content: () -> Content

    func makeUIViewController(context: Context) -> CarHost<Content> {
        let host = CarHost(rootView: content())
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        return host
    }

    func updateUIViewController(_ host: CarHost<Content>, context: Context) {
        VehicleOrbit.prepare(paint)
        host.pose = pose
        host.paint = paint
        host.mirrored = mirrored
        host.largeText = largeText
        host.rootView = content()
    }
}

@MainActor private protocol CarAnchor: UIViewController {
    var pose: CarPose { get }
    var mirrored: Bool { get }
    var largeText: Bool { get }
}

private extension UIViewController {
    var carAnchor: (any CarAnchor)? {
        if let car = self as? any CarAnchor { return car }
        for child in children {
            if let car = child.carAnchor { return car }
        }
        return nil
    }
}

final class CarHost<Content: View>: UIHostingController<Content>, CarAnchor {
    var pose: CarPose = .exterior
    var paint: VehiclePaint = .silver
    var mirrored = false
    var largeText = false

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        guard !UIAccessibility.isReduceMotionEnabled,
              let navigationController, let stage = navigationController.viewIfLoaded,
              let transition = transitionCoordinator,
              transition.isAnimated,
              let from = transition.viewController(forKey: .from),
              let to = transition.viewController(forKey: .to),
              let other = from.carAnchor, other.pose != pose,
              other.navigationController === navigationController,
              view.isDescendant(of: to.view) else { return }

        // Both full-page hosts share the navigation container's coordinate space
        // before UIKit adds its transient horizontal push or pop transform.
        let source = other.view.convert(other.view.bounds, to: from.view)
        let destination = view.convert(view.bounds, to: to.view)
        let container = transition.containerView
        let opening = pose == .cabin
        var exterior = opening ? source : destination
        let overhead = opening ? destination : source
        guard !exterior.isEmpty, !overhead.isEmpty, container.bounds.intersects(overhead) else { return }
        // The status row can be below the fold. Start at the nearest edge if the car scrolled away.
        if exterior.maxY < container.bounds.minY {
            exterior.origin.y = container.bounds.minY - exterior.height
        } else if exterior.minY > container.bounds.maxY {
            exterior.origin.y = container.bounds.maxY
        }
        let cabin: any CarAnchor = opening ? self : other
        guard CabinGeometry.length(in: overhead.size, largeText: cabin.largeText) > 0 else { return }
        stage.subviews.compactMap { $0 as? CarFlight }.forEach { $0.finish() }
        guard let flight = CarFlight(exterior: exterior, cabin: overhead, paint: paint,
                                     mirrored: cabin.mirrored, largeText: cabin.largeText) else { return }
        flight.isUserInteractionEnabled = false
        flight.accessibilityElementsHidden = true
        flight.frame = container.convert(container.bounds, to: stage)
        stage.addSubview(flight)
        guard flight.setPose(opening ? 0 : 1) else { flight.removeFromSuperview(); return }
        if opening {
            // A scrolled large title can change the destination inset after viewIsAppearing.
            flight.resolveCabin = { self.view.convert(self.view.bounds, to: to.view) }
        }
        other.view.isHidden = true
        view.isHidden = true
        flight.restore = {
            other.view.isHidden = false
            self.view.isHidden = false
        }
        if transition.isInteractive {
            flight.trackSwipe()
            let registered = transition.animate(alongsideTransition: { _ in
                flight.swipeProgress.alpha = 0
            }, completion: { _ in flight.finish() })
            if !registered { flight.finish() }
        } else {
            flight.animate(opening: opening)
        }
    }
}

@MainActor private final class CarFlight: UIView {
    var restore: (() -> Void)?
    let exterior: CGRect
    var resolveCabin: (() -> CGRect)?
    private var cabin: CGRect
    let length: CGFloat
    let orbit: VehicleOrbit
    let swipeProgress = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    private let backdrop = UIView()
    private var clock: CADisplayLink?
    private var previousTick: CFTimeInterval?
    private var elapsed: CFTimeInterval = 0
    private var opening: Bool?
    private var lastPose: CGFloat = -1

    init?(exterior: CGRect, cabin: CGRect, paint: VehiclePaint, mirrored: Bool, largeText: Bool) {
        self.exterior = exterior
        self.cabin = cabin
        length = CabinGeometry.length(in: cabin.size, largeText: largeText)
        guard let orbit = VehicleOrbit(paint: paint, length: length, mirrored: mirrored) else { return nil }
        self.orbit = orbit
        super.init(frame: .zero)
        backdrop.backgroundColor = .systemGroupedBackground
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(backdrop)
        addSubview(swipeProgress)
        addSubview(orbit)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setPose(_ progress: CGFloat) -> Bool {
        if progress == lastPose { return true }
        lastPose = progress
        let lift = sin(progress * .pi)
        let scale = (exterior.width + (length - exterior.width) * progress) / length + 0.14 * lift
        orbit.center = CGPoint(x: exterior.midX + (cabin.midX - exterior.midX) * progress,
                               y: exterior.midY + (cabin.midY - exterior.midY) * progress - 8 * lift)
        orbit.transform = CGAffineTransform(scaleX: scale, y: scale)
        backdrop.alpha = 0.97 * lift
        return orbit.drawPose(progress)
    }

    func animate(opening: Bool) {
        self.opening = opening
        beginUpdates()
    }

    func trackSwipe() { beginUpdates() }

    private func beginUpdates() {
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        clock = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard window != nil else { finish(); return }
        if let resolveCabin {
            cabin = resolveCabin()
            self.resolveCabin = nil
        }
        if let opening {
            // Navigation layout can take several frames before the first drawable.
            // Advance from displayed frames, not the time the push was requested.
            let delta = link.targetTimestamp - (previousTick ?? link.timestamp)
            previousTick = link.targetTimestamp
            elapsed += min(1.0 / 30, max(0, delta))
            let t = min(1, elapsed / (opening ? 0.56 : 0.48))
            let eased = 1 - pow(1 - t, 2.2)
            if t >= 1 || !setPose(opening ? eased : 1 - eased) { finish() }
        } else if let position = swipeProgress.layer.presentation()?.opacity {
            if !setPose(CGFloat(position)) { finish() }
        }
    }

    func finish() {
        guard let restore else { return }
        self.restore = nil
        clock?.invalidate()
        clock = nil
        UIView.performWithoutAnimation {
            restore()
            removeFromSuperview()
        }
    }
}
