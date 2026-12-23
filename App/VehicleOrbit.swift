import CarglanceCore
import MetalKit
import OSLog
import UIKit

@MainActor final class VehicleOrbit: UIView {
    private static var ready: CarRenderer?
    private static var preparing: Task<Void, Never>?
    private static var requested: VehiclePaint?
    private let renderer: CarRenderer
    private let mirrored: Bool
    override class var layerClass: AnyClass { CAMetalLayer.self }

    static func prepare(_ paint: VehiclePaint) {
        guard requested != paint else { return }
        preparing?.cancel()
        requested = paint
        guard ready?.paint != paint else { return }
        guard let exterior = paint.exterior?.cgImage,
              let cabin = paint.cabin?.cgImage else {
            Logger().error("Transition artwork unavailable; using standard navigation.")
            return
        }
        preparing = Task {
            do {
                let renderer = try await CarRenderer.make(paint, exterior: exterior, cabin: cabin)
                if !Task.isCancelled { ready = renderer }
            } catch {
                if !Task.isCancelled {
                    requested = nil
                    Logger().error("Car renderer unavailable: \(error.localizedDescription). Using standard navigation.")
                }
            }
        }
    }

    init?(paint: VehiclePaint, length: CGFloat, mirrored: Bool) {
        guard let renderer = Self.ready, renderer.paint == paint else { return nil }
        self.renderer = renderer
        self.mirrored = mirrored
        super.init(frame: CGRect(x: 0, y: 0, width: length * 1.34, height: length * 1.28))
        isOpaque = false
        guard let surface = layer as? CAMetalLayer else { return nil }
        surface.device = renderer.device
        surface.pixelFormat = .bgra8Unorm
        surface.presentsWithTransaction = true
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, let surface = layer as? CAMetalLayer else { return }
        let scale = traitCollection.displayScale
        surface.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func drawPose(_ progress: CGFloat) -> Bool {
        guard let surface = layer as? CAMetalLayer, let drawable = surface.nextDrawable() else { return false }
        return renderer.draw(drawable, progress: Float(progress), mirrored: mirrored)
    }
}

private final class CarRenderer {
    enum Failure: Error { case metalUnavailable }
    let paint: VehiclePaint
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let exterior, cabin: MTLTexture
    private let mesh: MTLBuffer
    private let count: Int

    // Prepare the two textures and one immutable mesh before navigation, never in a display tick.
    @concurrent static func make(_ paint: VehiclePaint, exterior: CGImage, cabin: CGImage) async throws -> sending CarRenderer {
        try CarRenderer(paint, exterior: exterior, cabin: cabin)
    }

    private init(_ paint: VehiclePaint, exterior: CGImage, cabin: CGImage) throws {
        guard let gpu = MTLCreateSystemDefaultDevice(), let commands = gpu.makeCommandQueue() else {
            throw Failure.metalUnavailable
        }
        device = gpu
        queue = commands
        self.paint = paint
        let loader = MTKTextureLoader(device: gpu)
        let options: [MTKTextureLoader.Option: Any] = [.SRGB: false, .generateMipmaps: true]
        self.exterior = try loader.newTexture(cgImage: exterior, options: options)
        self.cabin = try loader.newTexture(cgImage: cabin, options: options)
        let data = Self.vertices(paint)
        guard let buffer = gpu.makeBuffer(bytes: data, length: MemoryLayout<Vertex>.stride * data.count) else {
            throw Failure.metalUnavailable
        }
        mesh = buffer
        count = data.count
        let library = try gpu.makeLibrary(source: Self.shader, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "camera")
        descriptor.fragmentFunction = library.makeFunction(name: "surface")
        let color = descriptor.colorAttachments[0]!
        color.pixelFormat = .bgra8Unorm
        color.isBlendingEnabled = true
        color.sourceRGBBlendFactor = .one
        color.sourceAlphaBlendFactor = .one
        color.destinationRGBBlendFactor = .oneMinusSourceAlpha
        color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        pipeline = try gpu.makeRenderPipelineState(descriptor: descriptor)
    }

    func draw(_ drawable: CAMetalDrawable, progress: Float, mirrored: Bool) -> Bool {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else {
            return false
        }
        var camera = SIMD2<Float>(progress, mirrored ? -1 : 1)
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(mesh, offset: 0, index: 0)
        encoder.setVertexBytes(&camera, length: MemoryLayout.size(ofValue: camera), index: 1)
        encoder.setFragmentTexture(exterior, index: 0)
        encoder.setFragmentTexture(cabin, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: count)
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilScheduled()
        drawable.present()
        return true
    }

    private struct Vertex {
        let point: SIMD4<Float>
        let material: SIMD4<Float>
    }

    private static func vertices(_ paint: VehiclePaint) -> [Vertex] {
        // Photo coordinates are in the 1320 x 648 exterior image. The plan is in
        // the cabin image's 1000-unit bumper-to-bumper axis and 480-unit mirror span.
        typealias Point = SIMD4<Float>
        let v: (Float, Float, Float, Float) -> Point = { Point($0, $1, $2, $3) }
        let metal: SIMD4<Float> = switch paint {
        case .silver: [0.69, 0.75, 0.82, 1]
        case .black: [0.14, 0.18, 0.23, 1]
        case .white: [0.89, 0.92, 0.96, 1]
        case .red: [0.70, 0.12, 0.20, 1]
        case .blue: [0.10, 0.36, 0.64, 1]
        }
        let glass: SIMD4<Float> = [0.105, 0.155, 0.20, 4]
        let photo: SIMD4<Float> = [0, 0, 0, 2]
        var output: [Vertex] = []
        func panel(_ points: [Point], _ material: SIMD4<Float>) {
            for i in 2..<points.count {
                for point in [points[0], points[i - 1], points[i]] {
                    output.append(Vertex(point: point, material: material))
                }
            }
        }
        func strip(_ upper: [Point], _ lower: [Point]) {
            for i in 1..<upper.count { panel([upper[i-1], upper[i], lower[i], lower[i-1]], photo) }
        }
        let nose = [v(0,330,-436,-165), v(75,285,-456,-153), v(122,306,-475,-109),
                    v(281,314,-485,12), v(478,314,-473,121), v(610,302,-415,172),
                    v(686,286,-337,191), v(714,239,-278,196), v(811,210,-203,187)]
        let belt = [nose[8], v(888,213,-137,194), v(953,209,-43,195), v(1017,204,46,197),
                    v(1075,197,133,198), v(1125,190,213,198), v(1202,182,300,197), v(1240,185,370,182)]
        let tail = [v(1279,208,430,172), v(1299,272,465,143), v(1320,321,482,107)]
        let shoulder = nose + belt.dropFirst() + tail
        let farSide = [nose[1], v(121,244,-410,-183), v(184,215,-349,-195), v(302,195,-250,-178),
                       v(516,75,-111,-195), v(789,39,92,-197), v(1032,60,280,-196),
                       v(1177,131,391,-184), v(1257,205,450,-169), v(1278,228,478,-110), v(1287,233,486,0)]
        let glassBase = [farSide[3], v(398,198,-240,-80), v(569,202,-227,36), v(692,206,-221,120), nose[8]]
        let windshield = [v(538,65,-77,-151), v(625,58,-88,-77), v(722,56,-92,14), v(844,58,-88,103), v(916,61,-77,151)]
        let roof = [windshield[0], v(627,46,-24,-157), v(785,37,82,-158), v(952,49,192,-154),
                    v(1009,66,232,-142), v(1059,75,246,-30), v(1103,90,239,130),
                    v(1060,68,166,151), v(1005,52,72,155), v(950,47,-22,154), windshield[4]]
        panel([v(0,0,0,0), v(1320,0,0,0), v(1320,648,0,0), v(0,648,0,0)], .zero)
        panel(farSide + shoulder.dropFirst().reversed(), metal)
        panel([farSide[3], farSide[4], farSide[5], farSide[6], farSide[7], roof[4], roof[0]], glass)
        panel([roof[4], roof[5], roof[6], belt[7], v(1183,142,383,66), v(1072,84,370,-147)], glass)
        strip(shoulder, shoulder.map { v($0.x, 646, $0.z, $0.w) })
        strip([nose[0], farSide[0], farSide[1], farSide[2]] + glassBase, nose)
        strip(windshield, glassBase)
        strip([belt[0], v(856,111,-133,160), windshield[4], roof[9], roof[8], roof[7], roof[6], belt[7]], belt)
        panel(roof + windshield.dropLast().reversed(), glass)
        panel([v(0,0,-500,240), v(0,0,-500,-240), v(0,0,500,-240), v(0,0,500,240)], [0,0,0,3])
        return output
    }

    // Both endpoint images and the moving mesh share one camera and one render pass.
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Vertex { float4 point; float4 material; };
    struct Varying {
        float4 position [[position]];
        float2 uv;
        float2 plan;
        float4 material;
        float progress;
    };
    float2 project(float3 point, float turn) {
        float yaw = 0.925 * (1.0 - turn);
        float elevation = mix(0.105, 1.57079633, turn);
        float x = dot(point.xy, float2(cos(yaw), sin(yaw)));
        float y = dot(point.xy, float2(-sin(yaw), cos(yaw)));
        float depth = y*cos(elevation) + point.z*sin(elevation);
        float zoom = (1.0 + 0.085*cos(elevation))/(1.0 - depth*cos(elevation)/3800.0);
        return float2(x, y*sin(elevation) - point.z*cos(elevation))*zoom + float2(36*cos(elevation), 0);
    }
    vertex Varying camera(uint id [[vertex_id]], const device Vertex* vertices [[buffer(0)]],
                          constant float2& motion [[buffer(1)]]) {
        Vertex vertexData = vertices[id];
        float p = motion.x;
        float2 photo = vertexData.point.xy;
        float2 plan = vertexData.point.zw;
        float2 uv = photo / float2(1320,648);
        float2 start = (uv - 0.5)*float2(1000, 1000.0*648/1320);
        float2 pos = start;
        float kind = vertexData.material.w;
        float turn = smoothstep(0.0, 0.96, p);
        if (kind == 3) {
            uv = float2(0.5 - motion.y*plan.y/480.0, 0.5 + plan.x/1000.0);
            pos = project(float3(plan, 98), turn);
        } else if (kind != 0) {
            float d = dot(plan, float2(-sin(0.925), cos(0.925)));
            float3 body = float3(plan, (324 - photo.y)*(1.0 - d/3800.0)/1.43 + d*0.105);
            // Correct the lens offset at the photo endpoint without a second moving silhouette.
            pos = project(body, turn) + (start - project(body, 0))*(1.0 - smoothstep(0.0, 0.52, p));
        }
        float angle = p*1.57079633;
        float2 rotated = float2(pos.x*cos(angle)-pos.y*sin(angle), pos.x*sin(angle)+pos.y*cos(angle));
        return {float4(rotated / float2(670,-640), 0, 1), uv, plan, vertexData.material, p};
    }
    fragment float4 surface(Varying in [[stage_in]], texture2d<float> exterior [[texture(0)]],
                            texture2d<float> cabin [[texture(1)]]) {
        constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_edge);
        float p = in.progress;
        float kind = in.material.w;
        if (kind == 0) return exterior.sample(s, in.uv)*(1.0 - smoothstep(0.025, 0.13, p));
        if (kind == 3) {
            float2 radius = abs(in.uv - float2(0.5, 0.54))*float2(2.95, 4.6);
            float shell = smoothstep(0.77, 1.12, max(radius.x, radius.y));
            float reveal = mix(smoothstep(0.46, 0.76, p), smoothstep(0.72, 0.95, p), shell);
            return cabin.sample(s, in.uv)*reveal;
        }
        float opacity = 1.0 - smoothstep(0.81, 0.95, p);
        if (kind == 2) return exterior.sample(s, in.uv)*opacity;
        float sheen = 0.92 + 0.24*cos(12.0*in.uv.x - 5.0*in.uv.y + p*3.0);
        float3 color = in.material.rgb * sheen;
        if (kind == 4) {
            float edge = abs(abs(in.plan.y) - 154.0);
            float beam = 1.0 - smoothstep(0.0, 84.0, abs(in.plan.x + in.plan.y*0.65 - 370.0*p + 120.0));
            color += 0.14*beam + 0.42*(1.0 - smoothstep(0.5, 4.0, edge));
        } else {
            float2 uv = float2(0.5 - in.plan.y/480.0, 0.5 + in.plan.x/1000.0);
            float4 paint = cabin.sample(s, uv);
            color = mix(color, paint.rgb, paint.a*smoothstep(0.16, 0.76, p));
        }
        return float4(color, 1)*opacity*smoothstep(0.015, 0.13, p);
    }
    """
}
