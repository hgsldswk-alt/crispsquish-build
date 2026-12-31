import MetalKit
import UIKit
import simd
#if DEBUG
import os
#endif

final class SquishRenderer: NSObject, MTKViewDelegate {
    static let samples = 4
    private static let grid = 192
    private static let mapSide = 768
    private static let holeSide = 256
    private static let wall: Float = 0.018

    private struct Vertex {
        var place: SIMD4<Float>
        var data: SIMD4<Float>
    }

    private struct Uniforms {
        var screen = SIMD4<Float>()
        var body = SIMD4<Float>()
        var motion = SIMD4<Float>(1, 1, 0, 0)
        var dent0 = SIMD4<Float>(), dent1 = SIMD4<Float>(), dent2 = SIMD4<Float>(), dent3 = SIMD4<Float>()
        var tint = SIMD4<Float>()
        var second = SIMD4<Float>()
        var look = SIMD4<Float>()
        var extra = SIMD4<Float>()
    }

    private struct Piece {
        var turn = matrix_identity_float4x4
        var shift = SIMD4<Float>()
        var pivot = SIMD4<Float>()
        var loose = SIMD4<Float>()
    }

    private struct Ball {
        var place = SIMD4<Float>()
        var colour = SIMD4<Float>()
    }

    private struct Mesh {
        let vertices: MTLBuffer
        let indices: MTLBuffer?
        let count: Int
    }

    let scene: SquishScene
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let toy: MTLRenderPipelineState
    private let shell: MTLRenderPipelineState
    private let shadow: MTLRenderPipelineState
    private let bead: MTLRenderPipelineState
    private let sprite: MTLRenderPipelineState
    private lazy var plate: (picture: MTLTexture, aspect: Float)? = {
        let n = 1024
        guard let image = UIImage(named: "standShop"), image.size.width > 0, let pixels = Surface.pixels(image, n),
              let picture = self.texture(pixels, n, .rgba8Unorm, bytesPerPixel: 4, mips: true)
        else { return nil }
        return (picture, Float(image.size.height / image.size.width))
    }()
    private let writeDepth: MTLDepthStencilState
    private let readDepth: MTLDepthStencilState

    private var photo: MTLTexture?
    private var glaze: MTLTexture?
    private var wax: MTLTexture?
    private var ids: MTLTexture?
    private var holes: MTLTexture?
    private var deepHoles: MTLTexture?
    private var toyMesh: Mesh?
    private var shellMesh: Mesh?
    private var pieces: [Int: Mesh] = [:]
    private var heights = HeightField.flat
    private var waxSmall: [Bool] = []
    private var idSmall: [UInt8] = []
    private var state = [SIMD2<Float>](repeating: .zero, count: 256)
    private var deepState = [SIMD2<Float>](repeating: .zero, count: 256)
    private var drawn = (subject: -1, shell: -1, state: -1)
    private var foot = (left: Float(0.1), right: Float(0.9), top: Float(0.13), bottom: Float(0.93))
    private var base = Float(0.93)

    init?(scene: SquishScene, device: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let device, let queue = device.makeCommandQueue(),
              let library = try? device.makeDefaultLibrary(bundle: Bundle(for: SquishRenderer.self))
        else { return nil }
        func pipeline(_ vertex: String, _ fragment: String) -> MTLRenderPipelineState? {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            descriptor.rasterSampleCount = SquishRenderer.samples
            descriptor.depthAttachmentPixelFormat = .depth32Float
            let colour = descriptor.colorAttachments[0]!
            colour.pixelFormat = .bgra8Unorm
            colour.isBlendingEnabled = true
            colour.sourceRGBBlendFactor = .one
            colour.sourceAlphaBlendFactor = .one
            colour.destinationRGBBlendFactor = .oneMinusSourceAlpha
            colour.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try? device.makeRenderPipelineState(descriptor: descriptor)
        }
        let depth = MTLDepthStencilDescriptor()
        depth.depthCompareFunction = .lessEqual
        depth.isDepthWriteEnabled = true
        let writing = device.makeDepthStencilState(descriptor: depth)
        depth.isDepthWriteEnabled = false
        let reading = device.makeDepthStencilState(descriptor: depth)
        guard let toy = pipeline("squishVertex", "toyFragment"), let shell = pipeline("squishVertex", "shellFragment"),
              let shadow = pipeline("shadowVertex", "shadowFragment"), let bead = pipeline("beadVertex", "beadFragment"),
              let sprite = pipeline("standVertex", "standFragment"),
              let writing, let reading
        else { return nil }
        self.scene = scene
        self.device = device
        self.queue = queue
        self.toy = toy
        self.shell = shell
        self.shadow = shadow
        self.bead = bead
        self.sprite = sprite
        writeDepth = writing
        readDepth = reading
        super.init()
    }


#if DEBUG
    private struct Receipt: Encodable {
        let frame: SquishScene.PilotFrame
        let submitted, presented: TimeInterval
    }
    private var sampleRequested = false
    private var bakedSubject = -1
    private var lastReceipt: Receipt?
    private var sample: (frame: SquishScene.PilotFrame, commands: MTLCommandBuffer,
                         submitted: TimeInterval, clock: OSAllocatedUnfairLock<TimeInterval?>)?

    func readPilotFrame() -> String? {
        guard scene.pilotAtRest else { return nil }
        if let sample {
            let time = sample.clock.withLock { $0 }
            if let time, time > 0, sample.commands.status == .completed {
                lastReceipt = Receipt(frame: sample.frame, submitted: sample.submitted, presented: time)
                self.sample = nil
            } else if time == 0 || sample.commands.status == .error || CACurrentMediaTime() - sample.submitted > 2 {
                self.sample = nil
                lastReceipt = nil
            }
        }
        if sample == nil { sampleRequested = true }
        guard let lastReceipt, lastReceipt.frame == scene.pilotFrame,
              let data = try? JSONEncoder().encode(lastReceipt) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private func samplePresentation(_ drawable: CAMetalDrawable, commands: MTLCommandBuffer) {
        sampleRequested = false
#if targetEnvironment(simulator)
        sample = nil
        lastReceipt = nil
#else
        guard scene.pilotAtRest, bakedSubject == scene.subjectVersion,
              toyMesh != nil, shellMesh != nil, photo != nil, wax != nil, ids != nil, holes != nil,
              scene.skin == nil || glaze != nil, scene.under == nil ? scene.inner.isEmpty : deepHoles != nil,
              !scene.stand || plate != nil, scene.flakes.allSatisfy({ pieces[$0.id] != nil }),
              scene.pilotCoverage(ids: idSmall, wax: waxSmall) else { lastReceipt = nil; return }
        let clock = OSAllocatedUnfairLock<TimeInterval?>(initialState: nil)
        sample = (scene.pilotFrame, commands, CACurrentMediaTime(), clock)
        drawable.addPresentedHandler { shown in
            let time = shown.presentedTime
            clock.withLock { $0 = time }
        }
#endif
    }

#endif
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        scene.advance(to: CACurrentMediaTime())
        refresh()
        guard let descriptor = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: descriptor)
        else { return }
        encode(encoder)
        encoder.endEncoding()
#if DEBUG
        if sampleRequested { samplePresentation(drawable, commands: commands) }
#endif
        commands.present(drawable)
        commands.commit()
    }

    func snapshot(scale: CGFloat = 1) -> UIImage? {
        refresh()
        let width = Int(scene.size.width * scale), height = Int(scene.size.height * scale)
        guard width > 0, height > 0 else { return nil }
        func target(_ format: MTLPixelFormat, samples: Int) -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            descriptor.textureType = samples > 1 ? .type2DMultisample : .type2D
            descriptor.sampleCount = samples
            descriptor.usage = .renderTarget
            descriptor.storageMode = .private
            return device.makeTexture(descriptor: descriptor)
        }
        let pass = MTLRenderPassDescriptor()
        guard let many = target(.bgra8Unorm, samples: Self.samples), let one = target(.bgra8Unorm, samples: 1),
              let depth = target(.depth32Float, samples: Self.samples),
              let out = device.makeBuffer(length: width * height * 4, options: .storageModeShared),
              let commands = queue.makeCommandBuffer()
        else { return nil }
        pass.colorAttachments[0].texture = many
        pass.colorAttachments[0].resolveTexture = one
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encode(encoder)
        encoder.endEncoding()
        guard let blit = commands.makeBlitCommandEncoder() else { return nil }
        blit.copy(from: one, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: width, height: height, depth: 1), to: out, destinationOffset: 0,
                  destinationBytesPerRow: width * 4, destinationBytesPerImage: width * height * 4)
        blit.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        let data = Data(bytes: out.contents(), count: width * height * 4)
        let order = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: order),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        return UIImage(cgImage: image)
    }

    private func encode(_ encoder: MTLRenderCommandEncoder) {
        let frame = scene.bodyFrame
        let side = Float(frame.width)
        var uniforms = Uniforms()
        uniforms.screen = SIMD4(Float(scene.size.width), Float(scene.size.height), Float(frame.midX), Float(frame.midY))
        uniforms.body = SIMD4(side, 2.6, 0.12, 0.5 - base)
        uniforms.extra.x = glaze == nil ? 0 : 1
        uniforms.extra.z = scene.lies ? 1 : 0
        let crystal = scene.look == .crystal
        uniforms.extra.y = crystal ? 1 : 0
        if UserDefaults.standard.string(forKey: "wax") != "matte" { uniforms.look.x = 1 }
        uniforms.look.z = scene.jelly
        uniforms.look.w = scene.toyHidden && !crystal ? 1 : 0
        let squash = scene.squash
        uniforms.motion = SIMD4(squash.x, squash.y, scene.lift, Float(scene.pinch) * 0.25)
        let dents = scene.dents
        if dents.count > 0 { uniforms.dent0 = dents[0] }
        if dents.count > 1 { uniforms.dent1 = dents[1] }
        if dents.count > 2 { uniforms.dent2 = dents[2] }
        if dents.count > 3 { uniforms.dent3 = dents[3] }
        func dye(_ coat: Flavor) -> Uniforms {
            var dyed = uniforms
            dyed.tint = SIMD4(coat.wax.x, coat.wax.y, coat.wax.z, scene.cover)
            dyed.second = SIMD4(coat.second.x, coat.second.y, coat.second.z, Float(coat.style.rawValue))
            dyed.look.y = Float(coat.id)
            return dyed
        }
        uniforms = dye(scene.flavor)
        let size = MemoryLayout<Uniforms>.stride

        let pinch = Float(scene.pinch), across = scene.pinchAcross
        let rise: Float = across ? 0 : 0.2, spread: Float = across ? -0.45 : 0.2
        let near: Float = (uniforms.body.y - uniforms.body.z) / uniforms.body.y
        let floorY: Float = Float(frame.midY) + side * ((foot.bottom - 0.022 - 0.5) * near - rise * pinch)
        let midX: Float = Float(frame.midX) + side * ((foot.left + foot.right) / 2 - 0.5) * near
        let wide: Float = side * (foot.right - foot.left) * near * (1 + spread * pinch)
        let down: Float = max(0, 1 - scene.lift * 3)
        encoder.setRenderPipelineState(shadow)
        encoder.setDepthStencilState(readDepth)
        encoder.setVertexBytes(&uniforms, length: size, index: 1)
        var shades = [(SIMD4<Float>(midX, floorY + side * 0.014, wide * 0.56, side * 0.056), Float(0.46)),
                      (SIMD4<Float>(midX, floorY + side * 0.002, wide * 0.36, side * 0.017), Float(0.62))]
        if scene.lies {
            if scene.look == .table {
                let tall: Float = side * (foot.bottom - foot.top) * near
                let middle: Float = Float(frame.midY) + side * ((foot.top + foot.bottom) / 2 - 0.5) * near
                shades = [(SIMD4<Float>(midX + side * 0.055, middle + side * 0.070, wide * 0.50, tall * 0.46), Float(-0.30)),
                          (SIMD4<Float>(midX + side * 0.022, middle + side * 0.040, wide * 0.46, tall * 0.44), Float(-0.20))]
            }
            let stick: Float = side * (base - foot.bottom) * near
            if stick > 0 {
                let halfway: Float = Float(frame.midY) + side * ((foot.bottom + base) / 2 - 0.5) * near
                shades.append((SIMD4<Float>(midX + side * 0.022, halfway + side * 0.014, side * 0.030, stick * 0.55), Float(-0.26)))
            }
        }
        if scene.stand, let plate = plate {
            let width: Float = min(Float(scene.size.width) * 0.94, side * 1.08)
            let height: Float = width * plate.aspect
            let still: Float = Float(frame.midY) + side * (foot.bottom - 0.022 - 0.5) * near
            var place = SIMD4<Float>(Float(frame.midX) - width / 2, still - height * 0.32, width, height)
            encoder.setRenderPipelineState(sprite)
            encoder.setVertexBytes(&place, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
            encoder.setFragmentTexture(plate.picture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            encoder.setRenderPipelineState(shadow)
        }
        for (rect, weight) in shades {
            var table = rect
            var strength = weight * down * (crystal ? 0.55 : 1)
            encoder.setVertexBytes(&table, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
            encoder.setFragmentBytes(&strength, length: MemoryLayout<Float>.stride, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }

        guard let toyMesh, let shellMesh else { return }
        encoder.setDepthStencilState(writeDepth)
        encoder.setFragmentTexture(photo, index: 0)
        encoder.setFragmentTexture(wax, index: 1)
        encoder.setFragmentTexture(ids, index: 2)
        encoder.setFragmentTexture((scene.under == nil ? holes : deepHoles) ?? holes, index: 3)
        encoder.setFragmentTexture(holes, index: 4)
        encoder.setFragmentTexture(glaze ?? photo, index: 5)
        var still = Piece()
        encoder.setVertexBytes(&uniforms, length: size, index: 1)
        scene.warp.withUnsafeBytes { encoder.setVertexBytes($0.baseAddress!, length: $0.count, index: 2) }
        encoder.setVertexBytes(&still, length: MemoryLayout<Piece>.stride, index: 3)
        encoder.setFragmentBytes(&uniforms, length: size, index: 1)
        state.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 2) }
        encoder.setFragmentBytes(&still, length: MemoryLayout<Piece>.stride, index: 3)
        encoder.setRenderPipelineState(toy)
        if let under = scene.under {
            var dyed = dye(under)
            encoder.setFragmentBytes(&dyed, length: size, index: 1)
        }
        draw(toyMesh, with: encoder)
        encoder.setFragmentBytes(&uniforms, length: size, index: 1)
        encoder.setRenderPipelineState(shell)
        if let under = scene.under {
            var low = Piece()
            low.loose.z = -0.006
            var dyed = dye(under)
            encoder.setVertexBytes(&low, length: MemoryLayout<Piece>.stride, index: 3)
            encoder.setFragmentBytes(&low, length: MemoryLayout<Piece>.stride, index: 3)
            encoder.setFragmentBytes(&dyed, length: size, index: 1)
            deepState.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 2) }
            draw(shellMesh, with: encoder)
            encoder.setVertexBytes(&still, length: MemoryLayout<Piece>.stride, index: 3)
            encoder.setFragmentBytes(&still, length: MemoryLayout<Piece>.stride, index: 3)
            encoder.setFragmentBytes(&uniforms, length: size, index: 1)
            state.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 2) }
        }
        encoder.setFragmentTexture(holes, index: 3)
        draw(shellMesh, with: encoder)

        for flake in scene.flakes {
            if pieces[flake.id] == nil { pieces[flake.id] = mesh(for: flake.shard) }
            guard let part = pieces[flake.id] else { continue }
            let u = Float(flake.shard.center.x), v = Float(flake.shard.center.y)
            var piece = Piece()
            piece.turn = Self.turn(flake.angles)
            piece.shift = SIMD4(flake.position.x, flake.position.y, flake.position.z, 0)
            piece.pivot = SIMD4(u - 0.5, 0.5 - v, heights.value(u, v), 0)
            piece.loose = SIMD4(1, flake.settled ? 0.7 : 1, 0, 0)
            var dyed = dye(flake.coat)
            encoder.setFragmentBytes(&dyed, length: size, index: 1)
            encoder.setVertexBytes(&piece, length: MemoryLayout<Piece>.stride, index: 3)
            encoder.setFragmentBytes(&piece, length: MemoryLayout<Piece>.stride, index: 3)
            draw(part, with: encoder)
        }

        guard !scene.beads.isEmpty else { return }
        let balls = scene.beads.sorted { $0.position.z + $0.radius < $1.position.z + $1.radius }.map { b in
            Ball(place: SIMD4(b.position.x, b.position.y, b.position.z, b.radius),
                 colour: SIMD4(b.colour.x, b.colour.y, b.colour.z, b.settled ? 1 : 0))
        }
        encoder.setRenderPipelineState(bead)
        encoder.setDepthStencilState(readDepth)
        encoder.setVertexBytes(&uniforms, length: size, index: 1)
        balls.withUnsafeBytes { encoder.setVertexBytes($0.baseAddress!, length: $0.count, index: 0) }
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: balls.count)
    }

    private func draw(_ mesh: Mesh, with encoder: MTLRenderCommandEncoder) {
        encoder.setVertexBuffer(mesh.vertices, offset: 0, index: 0)
        if let indices = mesh.indices {
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: mesh.count, indexType: .uint32, indexBuffer: indices,
                                          indexBufferOffset: 0)
        } else {
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: mesh.count)
        }
    }

    private static func turn(_ a: SIMD3<Float>) -> simd_float4x4 {
        let x = simd_float4x4(simd_quatf(angle: a.x, axis: SIMD3(1, 0, 0)))
        let y = simd_float4x4(simd_quatf(angle: a.y, axis: SIMD3(0, 1, 0)))
        let z = simd_float4x4(simd_quatf(angle: a.z, axis: SIMD3(0, 0, 1)))
        return z * y * x
    }


    private func refresh() {
        if scene.stand { _ = plate }
        if drawn.subject != scene.subjectVersion {
            drawn = (scene.subjectVersion, -1, -1)
            buildBody()
        }
        if drawn.shell != scene.shellVersion {
            drawn.shell = scene.shellVersion
            drawn.state = -1
            buildShards()
        }
        if drawn.state != scene.stateVersion {
            drawn.state = scene.stateVersion
            buildHoles()
        }
    }

    private func buildBody() {
        let n = Self.mapSide, g = Self.grid
        guard let picture = Surface.pixels(scene.subject, n), let coat = Surface.pixels(scene.coat, n) else { return }
        var body = [UInt8](repeating: 0, count: n * n), outline = body
        for i in 0..<n * n {
            body[i] = picture[i * 4 + 3]
            outline[i] = coat[i * 4 + 3]
        }
        photo = texture(picture, n, .rgba8Unorm, bytesPerPixel: 4, mips: true)
        wax = texture(outline, n, .r8Unorm, bytesPerPixel: 1)
        glaze = scene.skin.flatMap { Surface.pixels($0, n) }.flatMap { texture($0, n, .rgba8Unorm, bytesPerPixel: 4, mips: true) }

        func inside(_ alpha: [UInt8]) -> (Float, Float) -> Bool {
            { u, v in alpha[min(Int(v * Float(n)), n - 1) * n + min(Int(u * Float(n)), n - 1)] > 115 }
        }
        let shellBase = Surface.blur(Relief.inflate(cells: g, inside: inside(outline)).z, g + 1, radius: 1, passes: 3)
            .map { $0 * 0.86 + 0.018 }
        let whole = Surface.filled(body.map { $0 > 115 }, n).map { $0 ? UInt8(255) : 0 }
        let toyBase = Surface.blur(Relief.inflate(cells: g, inside: inside(whole)).z, g + 1, radius: 1, passes: 2)
        let coarse = Relief.lumps(cells: g, spacing: 0.085, seed: 13), fine = Relief.lumps(cells: g, spacing: 0.032, seed: 14)
        let runs = Relief.drips(cells: g, inside: inside(outline), seed: 21)
        let sculpt = Relief.emboss(cells: g, rgba: picture, side: n)
        var outer = shellBase, under = toyBase
        let lumpy: Float = glaze == nil ? 1 : 0
        for i in 0..<outer.count {
            let rise: Float = coarse[i] * 0.006 + fine[i] * 0.0012 + runs[i] + sculpt[i] * 0.0055
            outer[i] += rise * lumpy * min(shellBase[i] / 0.06, 1)
            under[i] = min(toyBase[i] * 0.86 + sculpt[i] * 0.007, outer[i] - 0.012)
        }
        heights = HeightField(cells: g, z: outer)
        shellMesh = mesh(heights, alpha: outline)
        toyMesh = mesh(HeightField(cells: g, z: under), alpha: body)

        let h = Self.holeSide
        waxSmall = (0..<h * h).map { i in outline[(i / h * n / h + 1) * n + i % h * n / h + 1] > 127 }
        var left = n, right = 0, top = n, bottom = 0, lowest = 0
        for y in 0..<n {
            for x in 0..<n {
                if body[y * n + x] > 127 { lowest = y }
                guard outline[y * n + x] > 127 else { continue }
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = max(bottom, y)
            }
        }
        if right > left {
            foot = (Float(left) / Float(n), Float(right) / Float(n), Float(top) / Float(n), Float(bottom) / Float(n))
            base = Float(max(lowest, bottom)) / Float(n)
        }
        pieces = [:]
#if DEBUG
        bakedSubject = scene.subjectVersion
#endif
    }

    private func buildShards() {
        let n = Self.mapSide, h = Self.holeSide
        let map = Relief.shardMap(scene.shards, side: n)
        ids = texture(map, n, .r8Uint, bytesPerPixel: 1)
        idSmall = (0..<h * h).map { i in map[(i / h * n / h + 1) * n + i % h * n / h + 1] }
        pieces = [:]
    }

    private func buildHoles() {
        (state, holes) = opened(scene.shards)
        if scene.under != nil { (deepState, deepHoles) = opened(scene.inner) }
    }

    private func opened(_ shards: [Shard]) -> ([SIMD2<Float>], MTLTexture?) {
        var state = [SIMD2<Float>](repeating: .zero, count: 256)
        for i in 0..<min(shards.count, 256) { state[i] = SIMD2(shards[i].gone ? 1 : 0, shards[i].cracked ? 1 : 0) }
        let h = Self.holeSide
        guard waxSmall.count == h * h, idSmall.count == h * h else { return (state, nil) }
        var open = [Float](repeating: 0, count: h * h)
        for i in 0..<h * h where waxSmall[i] && Int(idSmall[i]) < shards.count && shards[Int(idSmall[i])].gone { open[i] = 1 }
        let soft = Surface.blur(open, h, radius: 2, passes: 2)
        return (state, texture(soft.map { UInt8(min(max($0, 0), 1) * 255) }, h, .r8Unorm, bytesPerPixel: 1))
    }

    private func texture(_ bytes: [UInt8], _ side: Int, _ format: MTLPixelFormat, bytesPerPixel: Int, mips: Bool = false) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: side, height: side, mipmapped: mips)
        descriptor.usage = mips ? [.shaderRead, .renderTarget] : .shaderRead
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor),
              let buffer = device.makeBuffer(bytes: bytes, length: bytes.count, options: .storageModeShared),
              let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder()
        else { return nil }
        blit.copy(from: buffer, sourceOffset: 0, sourceBytesPerRow: side * bytesPerPixel, sourceBytesPerImage: bytes.count,
                  sourceSize: MTLSize(width: side, height: side, depth: 1), to: texture, destinationSlice: 0,
                  destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        if mips { blit.generateMipmaps(for: texture) }
        blit.endEncoding()
        commands.commit()
        return texture
    }

    private func mesh(_ field: HeightField, alpha: [UInt8]) -> Mesh? {
        let n = Self.mapSide, g = field.cells, step = n / g
        var vertices = [Vertex]()
        vertices.reserveCapacity((g + 1) * (g + 1))
        for j in 0...g {
            for i in 0...g {
                let u = Float(i) / Float(g), v = Float(j) / Float(g)
                let (du, dv) = field.slope(u, v)
                vertices.append(Vertex(place: SIMD4(u, v, field.at(i, j), 0), data: SIMD4(du, dv, 0, 0)))
            }
        }
        var indices = [UInt32]()
        for j in 0..<g {
            for i in 0..<g {
                var covered = false
                for y in max(j * step - 2, 0)..<min((j + 1) * step + 2, n) where !covered {
                    for x in max(i * step - 2, 0)..<min((i + 1) * step + 2, n) where alpha[y * n + x] > 4 {
                        covered = true
                        break
                    }
                }
                guard covered else { continue }
                let a = UInt32(j * (g + 1) + i), b = a + 1, c = a + UInt32(g + 1), d = c + 1
                indices.append(contentsOf: [a, c, b, b, c, d])
            }
        }
        guard !indices.isEmpty,
              let vertexBuffer = device.makeBuffer(bytes: vertices, length: vertices.count * MemoryLayout<Vertex>.stride,
                                                   options: .storageModeShared),
              let indexBuffer = device.makeBuffer(bytes: indices, length: indices.count * MemoryLayout<UInt32>.stride,
                                                  options: .storageModeShared)
        else { return nil }
        return Mesh(vertices: vertexBuffer, indices: indexBuffer, count: indices.count)
    }

    private func mesh(for shard: Shard) -> Mesh? {
        let ring = ShellGeometry.tornOutline(shard.points).map { SIMD2(Float($0.x), Float($0.y)) }
        guard ring.count >= 3 else { return nil }
        let centre = SIMD2(Float(shard.center.x), Float(shard.center.y))
        var vertices = [Vertex]()
        func face(_ p: SIMD2<Float>) {
            let (du, dv) = heights.slope(p.x, p.y)
            vertices.append(Vertex(place: SIMD4(p.x, p.y, heights.value(p.x, p.y), 0), data: SIMD4(du, dv, 0, 0)))
        }
        let rings = 4
        for k in ring.indices {
            let p = ring[k], q = ring[(k + 1) % ring.count]
            for r in 0..<rings {
                let inner = Float(r) / Float(rings), outer = Float(r + 1) / Float(rings)
                let p0 = centre + (p - centre) * inner, q0 = centre + (q - centre) * inner
                let p1 = centre + (p - centre) * outer, q1 = centre + (q - centre) * outer
                for point in [p0, p1, q1, p0, q1, q0] { face(point) }
            }
            let edge = q - p
            var normal = SIMD3<Float>(edge.y, edge.x, 0)
            let middle = (p + q) / 2 - centre
            if normal.x * middle.x - normal.y * middle.y < 0 { normal *= -1 }
            normal /= max(simd_length(normal), 0.000001)
            for (point, drop) in [(p, Float(0)), (p, -Self.wall), (q, -Self.wall), (p, Float(0)), (q, -Self.wall), (q, Float(0))] {
                vertices.append(Vertex(place: SIMD4(point.x, point.y, heights.value(point.x, point.y), drop),
                                       data: SIMD4(normal.x, normal.y, 0, 1)))
            }
        }
        guard let buffer = device.makeBuffer(bytes: vertices, length: vertices.count * MemoryLayout<Vertex>.stride,
                                             options: .storageModeShared)
        else { return nil }
        return Mesh(vertices: buffer, indices: nil, count: vertices.count)
    }
}
