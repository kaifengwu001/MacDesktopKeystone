import MetalKit
import CoreVideo
import simd

/// Must match the `Uniforms` struct in the Metal shader byte-for-byte.
struct KeystoneUniforms {
    var invH: simd_float3x3
    var showGrid: Float
    var gridDensity: Float
    var aspectScale: SIMD2<Float>
}

/// Draws the captured desktop into the projector window, applying the
/// 4-point perspective warp defined by the current corner positions.
final class MetalRenderer: NSObject, MTKViewDelegate {

    let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private var pipelineState: MTLRenderPipelineState?
    private var textureCache: CVMetalTextureCache?

    weak var controller: AppController?

    private let frameLock = NSLock()
    private var latestPixelBuffer: CVPixelBuffer?

    init?(controller: AppController) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            return nil
        }
        self.device = device
        self.commandQueue = queue
        self.controller = controller
        super.init()

        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &textureCache)
        buildPipeline()
    }

    private func buildPipeline() {
        do {
            let library = try device.makeLibrary(source: metalShaderSource, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "keystone_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "keystone_fragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipelineState = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            NSLog("KeystoneProjector: failed to build Metal pipeline: \(error)")
        }
    }

    /// Called from the capture queue with each new desktop frame.
    func enqueue(pixelBuffer: CVPixelBuffer) {
        frameLock.lock()
        latestPixelBuffer = pixelBuffer
        frameLock.unlock()
    }

    // MARK: - MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let pipelineState,
              let drawable = view.currentDrawable,
              let passDescriptor = view.currentRenderPassDescriptor,
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            return
        }

        frameLock.lock()
        let pixelBuffer = latestPixelBuffer
        frameLock.unlock()

        passDescriptor.colorAttachments[0].loadAction = .clear
        passDescriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDescriptor) else {
            return
        }

        if let pixelBuffer,
           let texture = makeTexture(from: pixelBuffer),
           let controller {
            let invH = Homography.inverseHomography(for: controller.corners)
            var uniforms = KeystoneUniforms(
                invH: invH,
                showGrid: controller.showGrid ? 1 : 0,
                gridDensity: controller.gridDensity,
                aspectScale: controller.aspectScale
            )
            encoder.setRenderPipelineState(pipelineState)
            encoder.setFragmentTexture(texture, index: 0)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<KeystoneUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }

        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func makeTexture(from pixelBuffer: CVPixelBuffer) -> MTLTexture? {
        guard let textureCache else { return nil }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)

        var cvTexture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            textureCache,
            pixelBuffer,
            nil,
            .bgra8Unorm,
            width,
            height,
            0,
            &cvTexture
        )
        guard status == kCVReturnSuccess, let cvTexture else { return nil }
        return CVMetalTextureGetTexture(cvTexture)
    }
}
