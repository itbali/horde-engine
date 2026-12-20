import SpriteKit

/// Живой фон забега (наше, в 2.0.1 не было): туман, частицы в воздухе и виньетка по биому
/// плюс кровь на земле после убийств. Без новой графики: туман — шум, нарисованный кодом,
/// частицы — мягкая точка, кровь — последний кадр брызг `splat`.
final class WorldAmbience {

    /// Настройка биома: туман (цвет, плотность) и частицы
    struct Style {
        var fog: SKColor
        var fogAlpha: CGFloat
        var particles: Particles?
    }

    enum Particles {
        /// Пыль/споры: медленно плывут, проявляются и гаснут
        case drift(SKColor, rate: CGFloat, size: CGFloat, glow: Bool)
        /// Угли/искры: поднимаются вверх, светятся
        case rise(SKColor, rate: CGFloat)
        /// Светлячки/блёстки: мерцают на месте
        case twinkle(SKColor, rate: CGFloat)
    }

    /// Атмосфера из пакета (`ambience` у биома в content/biomes.json)
    private static func style(_ a: Biome.Ambience) -> Style {
        var particles: Particles?
        if let p = a.particles {
            switch p.kind {
            case "rise": particles = .rise(p.color.color, rate: p.rate)
            case "twinkle": particles = .twinkle(p.color.color, rate: p.rate)
            default: particles = .drift(p.color.color, rate: p.rate, size: p.size, glow: p.glow)
            }
        }
        return Style(fog: a.fog.color, fogAlpha: a.fogAlpha, particles: particles)
    }

    /// Атмосфера биома по имени; у биома без `ambience` в пакете — никакой (ни тумана, ни частиц)
    static func style(for biome: String) -> Style? {
        Biome.named(biome)?.ambience.map(style)
    }

    private let camera: SKNode
    private let world: SKNode
    private let size: CGSize
    private let reduceMotion = MetaStore.reduceEffects

    /// Два слоя тумана — каждый из 3×3 плиток бесшовной текстуры, сдвигаются по модулю плитки
    private var fogLayers: [(node: SKNode, tile: CGFloat, wind: CGVector, parallax: CGFloat)] = []
    private var emitter: SKEmitterNode?
    private var time: TimeInterval = 0

    /// Кровь на земле: старые пятна убираем, чтобы не копились
    private var stains: [SKSpriteNode] = []
    private static var maxStains: Int { MetaStore.lowEndMode ? 20 : 60 }

    /// `z` — над персонажами и эффектами, под HUD
    init(camera: SKNode, world: SKNode, sceneSize: CGSize, biome: String, z: CGFloat) {
        self.camera = camera
        self.world = world
        self.size = sceneSize

        let vignette = SKSpriteNode(texture: Self.vignetteTexture, size: CGSize(width: sceneSize.width * 1.05,
                                                                              height: sceneSize.height * 1.05))
        vignette.zPosition = z + 2
        vignette.alpha = 0.55
        camera.addChild(vignette)
        apply(biome: biome, z: z)
    }

    /// Смена биома: новый туман и частицы
    func apply(biome: String, z: CGFloat? = nil) {
        let z = z ?? fogLayers.first?.node.zPosition ?? GameConfig.Z.effects + 5
        fogLayers.forEach { $0.node.removeFromParent() }
        fogLayers.removeAll()
        emitter?.removeFromParent()
        emitter = nil

        guard var style = Self.style(for: biome) else { return }
        // Автор: «мало тумана и частиц» — гуще в 1,7 раза
        style.fogAlpha = min(0.45, style.fogAlpha * 1.7)
        // Слабый телефон: один слой тумана вместо двух (18 больших полупрозрачных спрайтов → 9)
        let layerCount = MetaStore.lowEndMode ? 1 : 2
        // Крупный медленный слой и мелкий побыстрее навстречу — туман «дышит»
        for (index, spec) in [(tile: CGFloat(900), wind: CGVector(dx: 9, dy: 3), parallax: CGFloat(0.35), alpha: style.fogAlpha),
                              (tile: CGFloat(560), wind: CGVector(dx: -6, dy: 5), parallax: CGFloat(0.6), alpha: style.fogAlpha * 0.7)]
            .prefix(layerCount).enumerated() {
            let layer = SKNode()
            layer.zPosition = z + CGFloat(index) * 0.1
            for gx in -1...1 {
                for gy in -1...1 {
                    let tile = SKSpriteNode(texture: Self.fogTexture, size: CGSize(width: spec.tile, height: spec.tile))
                    tile.position = CGPoint(x: CGFloat(gx) * spec.tile, y: CGFloat(gy) * spec.tile)
                    tile.color = style.fog
                    tile.colorBlendFactor = 1
                    layer.addChild(tile)
                }
            }
            layer.alpha = spec.alpha
            camera.addChild(layer)
            fogLayers.append((layer, spec.tile, reduceMotion ? .zero : spec.wind, spec.parallax))
        }

        guard !reduceMotion, let particles = style.particles else { return }
        let e = SKEmitterNode()
        e.particleTexture = MenuAmbience.dotTexture
        e.particlePositionRange = CGVector(dx: size.width * 1.6, dy: size.height * 1.6)
        e.particleColorBlendFactor = 1
        // Частицы живут в мире: при движении героя проплывают мимо, а не едут вместе с экраном
        e.targetNode = world
        e.zPosition = z + 0.5
        let density: CGFloat = 2.2
        defer { e.particleBirthRate *= density }
        switch particles {
        case .drift(let color, let rate, let scale, let glow):
            e.particleBirthRate = rate
            e.particleLifetime = 9
            e.particleLifetimeRange = 4
            e.emissionAngleRange = .pi * 2
            e.particleSpeed = 10
            e.particleSpeedRange = 8
            e.particleScale = scale
            e.particleScaleRange = scale * 0.6
            e.particleColor = color
            e.particleAlphaSequence = SKKeyframeSequence(keyframeValues: [0, 0.7, 0.7, 0], times: [0, 0.25, 0.75, 1])
            if glow { e.particleBlendMode = .add }
        case .rise(let color, let rate):
            e.particleBirthRate = rate
            e.particleLifetime = 5
            e.particleLifetimeRange = 2
            e.emissionAngle = .pi / 2
            e.emissionAngleRange = 0.6
            e.particleSpeed = 40
            e.particleSpeedRange = 20
            e.xAcceleration = 6
            e.particleScale = 0.35
            e.particleScaleRange = 0.2
            e.particleColor = color
            e.particleAlphaSequence = SKKeyframeSequence(keyframeValues: [0, 0.9, 0.6, 0], times: [0, 0.15, 0.6, 1])
            e.particleBlendMode = .add
        case .twinkle(let color, let rate):
            e.particleBirthRate = rate
            e.particleLifetime = 3
            e.particleLifetimeRange = 1.5
            e.emissionAngleRange = .pi * 2
            e.particleSpeed = 6
            e.particleSpeedRange = 4
            e.particleScale = 0.45
            e.particleScaleRange = 0.25
            e.particleColor = color
            e.particleAlphaSequence = SKKeyframeSequence(keyframeValues: [0, 1, 0.2, 0.9, 0], times: [0, 0.2, 0.45, 0.7, 1])
            e.particleBlendMode = .add
        }
        camera.addChild(e)
        e.advanceSimulationTime(6)
        emitter = e
    }

    /// Каждый кадр после камеры: туман смещается ветром и с параллаксом к движению камеры
    func update(deltaTime dt: TimeInterval, cameraPosition: CGPoint) {
        time += dt
        for layer in fogLayers {
            let x = -cameraPosition.x * layer.parallax + layer.wind.dx * CGFloat(time)
            let y = -cameraPosition.y * layer.parallax + layer.wind.dy * CGFloat(time)
            func wrap(_ v: CGFloat) -> CGFloat {
                let m = v.truncatingRemainder(dividingBy: layer.tile)
                return m < 0 ? m + layer.tile : m
            }
            layer.node.position = CGPoint(x: wrap(x) - layer.tile / 2, y: wrap(y) - layer.tile / 2)
        }
    }

    /// Пятно крови на полу после убийства: остаётся ~25 с и медленно выцветает
    func addStain(at point: CGPoint, extent: CGFloat, tint: SKColor? = nil) {
        // Самый широкий кадр брызг (3-й или 4-й): к концу анимации они растворяются почти целиком
        guard let frames = VFX.frames("splat")?.animations["play"], frames.count >= 4 else { return }
        let frame = frames[Int.random(in: 2...3)]
        let stain = SKSpriteNode(texture: frame)
        let aspect = frame.size().width / max(1, frame.size().height)
        let h = extent * CGFloat.random(in: 0.8...1.1)
        stain.size = CGSize(width: h * aspect, height: h * 0.75)
        stain.position = point
        stain.zRotation = .random(in: -0.4...0.4)
        stain.zPosition = GameConfig.Z.background + 1
        // Цвет пятна — палитра скина (`world.stain`): у первой игры кровь, у лесных зверей — примятая земля
        stain.color = tint ?? Skin.color("world.stain", SKColor(red: 0.35, green: 0, blue: 0, alpha: 1))
        stain.colorBlendFactor = 0.75
        stain.alpha = 0
        world.addChild(stain)
        stain.run(.sequence([.fadeAlpha(to: 0.7, duration: 0.6), .wait(forDuration: 20),
                             .fadeOut(withDuration: 6), .removeFromParent()]))
        stains.removeAll { $0.parent == nil }
        stains.append(stain)
        if stains.count > Self.maxStains {
            let old = stains.removeFirst()
            old.removeAllActions()
            old.run(.sequence([.fadeOut(withDuration: 0.5), .removeFromParent()]))
        }
    }

    // MARK: Текстуры, нарисованные кодом

    /// Бесшовный «облачный» шум 256×256: белый с прозрачностью, цвет — через colorBlend
    private static let fogTexture: SKTexture = {
        let n = 256
        var grid = [Float](repeating: 0, count: n * n)
        var amplitude: Float = 1
        var total: Float = 0
        // Октавы шума значений на решётках 4, 8, 16, 32 — все делят 256, поэтому шум бесшовный
        for cells in [4, 8, 16, 32] {
            var values = [Float](repeating: 0, count: cells * cells)
            var seed: UInt64 = UInt64(cells) &* 0x9E3779B97F4A7C15
            for i in values.indices {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                values[i] = Float(seed >> 40) / Float(1 << 24)
            }
            let step = n / cells
            for y in 0..<n {
                for x in 0..<n {
                    let cx = x / step, cy = y / step
                    let fx = Float(x % step) / Float(step), fy = Float(y % step) / Float(step)
                    let sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy)
                    let v00 = values[cy * cells + cx]
                    let v10 = values[cy * cells + (cx + 1) % cells]
                    let v01 = values[((cy + 1) % cells) * cells + cx]
                    let v11 = values[((cy + 1) % cells) * cells + (cx + 1) % cells]
                    let top = v00 + (v10 - v00) * sx, bottom = v01 + (v11 - v01) * sx
                    grid[y * n + x] += (top + (bottom - top) * sy) * amplitude
                }
            }
            total += amplitude
            amplitude *= 0.5
        }
        var pixels = [UInt8](repeating: 0, count: n * n * 4)
        for i in 0..<(n * n) {
            // Клочья: ниже порога — чисто, выше — плотнее
            let v = max(0, min(1, (grid[i] / total - 0.35) / 0.45))
            let a = UInt8(v * v * 255)
            pixels[i * 4] = a; pixels[i * 4 + 1] = a; pixels[i * 4 + 2] = a; pixels[i * 4 + 3] = a
        }
        let texture = SKTexture(data: Data(pixels), size: CGSize(width: n, height: n))
        texture.filteringMode = .linear
        return texture
    }()

    /// Затемнение к краям экрана
    private static let vignetteTexture: SKTexture = {
        let size = CGSize(width: 256, height: 256)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor.black.withAlphaComponent(0).cgColor, UIColor.black.withAlphaComponent(0).cgColor,
                          UIColor.black.withAlphaComponent(0.85).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                      locations: [0, 0.55, 1])!
            context.cgContext.drawRadialGradient(gradient, startCenter: CGPoint(x: 128, y: 128), startRadius: 0,
                                                 endCenter: CGPoint(x: 128, y: 128), endRadius: 181, options: [])
        }
        return SKTexture(image: image)
    }()
}
