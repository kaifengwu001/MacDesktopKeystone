import MetalKit
import CoreVideo
import simd

/// Must match the `Uniforms` struct in the Metal shader byte-for-byte.
/// Field order matches the shader; the trailing pad keeps 16-byte alignment.
struct KeystoneUniforms {
    var invH: simd_float3x3       // offset 0,  size 48
    var aspectScale: SIMD2<Float> // offset 48, size 8
    var gridFrequency: SIMD2<Float> // offset 56, size 8
    var showGrid: Float           // offset 64
    var gridLineWidth: Float      // offset 68
    var pad: SIMD2<Float>         // offset 72, size 8 -> stride 80
}

/// Draws the captured desktop into the projector window, applying the
/// 4-point perspective warp defined by the current corner positions.
final class MetalRenderer: NSObject, MTKViewDelegate {

    let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private var pipelineState: MTLRenderPipelineState?
    private var textureCache: CVMetalTextureCache?
    private var samplerState: MTLSamplerState?

    // Mipmapped copy of the current frame, used for anti-aliased minification.
    private var mipTexture: MTLTexture?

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
        buildSampler()
    }

    private func buildSampler() {
        let descriptor = MTLSamplerDescriptor()
        descriptor.minFilter = .linear
        descriptor.magFilter = .linear
        descriptor.mipFilter = .linear
        descriptor.sAddressMode = .clampToEdge
        descriptor.tAddressMode = .clampToEdge
        // Anisotropic filtering keeps thin lines crisp where the perspective
        // warp compresses the image (e.g. the far edge of a keystone).
        descriptor.maxAnisotropy = 8
        samplerState = device.makeSamplerState(descriptor: descriptor)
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

        // Produce a mipmapped copy of the frame before the render pass so the
        // shader can sample lower-resolution levels and avoid minification aliasing.
        var sampleTexture: MTLTexture?
        if let pixelBuffer, let base = makeTexture(from: pixelBuffer) {
            sampleTexture = updateMipmappedTexture(from: base, commandBuffer: commandBuffer)
        }

        passDescriptor.colorAttachments[0].loadAction = .clear
        passDescriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDescriptor) else {
            commandBuffer.present(drawable)
            commandBuffer.commit()
            return
        }

        if let sampleTexture, let controller, let samplerState {
            let invH = Homography.inverseHomography(for: controller.corners)
            var uniforms = KeystoneUniforms(
                invH: invH,
                aspectScale: controller.aspectScale,
                gridFrequency: controller.gridFrequency,
                showGrid: controller.showGrid ? 1 : 0,
                gridLineWidth: 1.0,
                pad: .zero
            )
            encoder.setRenderPipelineState(pipelineState)
            encoder.setFragmentTexture(sampleTexture, index: 0)
            encoder.setFragmentSamplerState(samplerState, index: 0)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<KeystoneUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }

        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    /// Blits the freshly captured frame into a private mipmapped texture and
    /// regenerates its mip levels. Returns the mipmapped texture to sample.
    private func updateMipmappedTexture(from base: MTLTexture,
                                        commandBuffer: MTLCommandBuffer) -> MTLTexture? {
        if mipTexture?.width != base.width || mipTexture?.height != base.height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: base.width,
                height: base.height,
                mipmapped: true
            )
            descriptor.usage = [.shaderRead, .renderTarget]
            descriptor.storageMode = .private
            mipTexture = device.makeTexture(descriptor: descriptor)
        }

        guard let mipTexture,
              let blit = commandBuffer.makeBlitCommandEncoder() else {
            return base
        }

        blit.copy(
            from: base,
            sourceSlice: 0,
            sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: base.width, height: base.height, depth: 1),
            to: mipTexture,
            destinationSlice: 0,
            destinationLevel: 0,
            destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
        )
        if mipTexture.mipmapLevelCount > 1 {
            blit.generateMipmaps(for: mipTexture)
        }
        blit.endEncoding()
        return mipTexture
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
