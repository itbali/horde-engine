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
        /// Дождь (штрихи) или снег (хлопья): падают быстро и под наклоном
        case fall(SKColor, rate: CGFloat, size: CGFloat, speed: CGFloat, slant: CGFloat, streak: Bool)

        init(_ p: Biome.Ambience.Particles) {
            switch p.kind {
            case "rise": self = .rise(p.color.color, rate: p.rate)
            case "twinkle": self = .twinkle(p.color.color, rate: p.rate)
            case "fall": self = .fall(p.color.color, rate: p.rate, size: p.size, speed: p.speed, slant: p.slant, streak: p.streak)
            default: self = .drift(p.color.color, rate: p.rate, size: p.size, glow: p.glow)
            }
        }
    }

    /// Атмосфера из пакета (`ambience` у биома в content/biomes.json)
    private static func style(_ a: Biome.Ambience) -> Style {
        Style(fog: a.fog.color, fogAlpha: a.fogAlpha, particles: a.particles.map(Particles.init))
    }

    /// Атмосфера биома по имени; у биома без `ambience` в пакете — никакой (ни тумана, ни частиц)
    static func style(for biome: String) -> Style? {
        Biome.named(biome)?.ambience.map(style)
    }

    private let camera: SKNode
    private let world: SKNode
    private let size: CGSize
    private let reduceMotion = MetaStore.reduceEffects

    /// Один «воздух»: туман, частицы и тьма. У биома свой, у погоды и времени суток — свои поверх
    private struct Air {
        /// Два слоя тумана — каждый из 3×3 плиток бесшовной текстуры, сдвигаются по модулю плитки
        var fog: [(node: SKNode, tile: CGFloat, wind: CGVector, parallax: CGFloat)] = []
        var emitter: SKEmitterNode?
        var shade: SKNode?
    }
    private var air = Air()
    private var fieldAir: [String: Air] = [:]
    private let baseZ: CGFloat
    private var time: TimeInterval = 0

    /// Кровь на земле: старые пятна убираем, чтобы не копились
    private var stains: [SKSpriteNode] = []
    private static var maxStains: Int { MetaStore.lowEndMode ? 20 : 60 }

    /// `z` — над персонажами и эффектами, под HUD
    init(camera: SKNode, world: SKNode, sceneSize: CGSize, biome: String, z: CGFloat) {
        self.camera = camera
        self.world = world
        self.size = sceneSize
        baseZ = z

        let vignette = SKSpriteNode(texture: Self.vignetteTexture, size: CGSize(width: sceneSize.width * 1.05,
                                                                              height: sceneSize.height * 1.05))
        vignette.zPosition = z + 2
        vignette.alpha = 0.55
        camera.addChild(vignette)
        apply(biome: biome)
    }

    /// Смена биома: новый туман и частицы
    func apply(biome: String) {
        remove(air)
        air = Self.style(for: biome).map { makeAir($0, z: baseZ) } ?? Air()
    }

    /// Погода и время суток: появляются и тают плавно, смена биома их не трогает
    func apply(field: [FieldCondition]) {
        let wanted = field.filter { $0.look != nil }
        for (id, old) in fieldAir where !wanted.contains(where: { $0.id == id }) {
            remove(old, fade: Self.fade)
            fieldAir[id] = nil
        }
        for condition in wanted where fieldAir[condition.id] == nil {
            guard let look = condition.look else { continue }
            var new = makeAir(Style(fog: look.fog?.color ?? .clear, fogAlpha: look.fog == nil ? 0 : look.fogAlpha ?? 0.1,
                                    particles: look.particles.map(Particles.init)), z: baseZ + 0.7)
            for layer in new.fog {
                let alpha = layer.node.alpha
                layer.node.alpha = 0
                layer.node.run(.fadeAlpha(to: alpha, duration: Self.fade))
            }
            if let shade = look.shade { new.shade = addShade(shade) }
            fieldAir[condition.id] = new
        }
    }

    private static let fade: TimeInterval = 1.5

    private func remove(_ air: Air, fade: TimeInterval = 0) {
        for node in air.fog.map(\.node) + [air.shade].compactMap({ $0 }) {
            node.run(.sequence([.fadeOut(withDuration: fade), .removeFromParent()]))
            if fade == 0 { node.removeFromParent() }
        }
        guard let emitter = air.emitter else { return }
        guard fade > 0 else { emitter.removeFromParent(); return }
        emitter.particleBirthRate = 0
        emitter.run(.sequence([.wait(forDuration: 3), .removeFromParent()]))
    }

    /// Тьма или пелена с чистым кругом вокруг героя. Это обзор, а не украшение: «Меньше эффектов» её не убирает
    private func addShade(_ shade: FieldCondition.Shade) -> SKNode {
        // Радиус света — в единицах мира, а тьма — на камере
        let light = shade.light / max(0.1, camera.xScale)
        let side = max(2.4 * hypot(size.width, size.height), light * 4)
        let node = SKSpriteNode(texture: Self.shadeTexture(hole: light / (side / 2)), size: CGSize(width: side, height: side))
        node.name = "shade"
        node.color = shade.color.color
        node.colorBlendFactor = 1
        node.zPosition = baseZ + 1.5
        node.alpha = 0
        node.run(.fadeAlpha(to: shade.alpha, duration: Self.fade))
        camera.addChild(node)
        return node
    }

    private func makeAir(_ source: Style, z: CGFloat) -> Air {
        var style = source
        var air = Air()
        // Автор: «мало тумана и частиц» — гуще в 1,7 раза
        style.fogAlpha = min(0.45, style.fogAlpha * 1.7)
        // Слабый телефон: один слой тумана вместо двух (18 больших полупрозрачных спрайтов → 9)
        let layerCount = style.fogAlpha <= 0 ? 0 : MetaStore.lowEndMode ? 1 : 2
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
            air.fog.append((layer, spec.tile, reduceMotion ? .zero : spec.wind, spec.parallax))
        }
        if !reduceMotion, let particles = style.particles { air.emitter = addEmitter(particles, z: z) }
        return air
    }

    private func addEmitter(_ particles: Particles, z: CGFloat) -> SKEmitterNode {
        let e = SKEmitterNode()
        e.particleTexture = MenuAmbience.dotTexture
        e.particlePositionRange = CGVector(dx: size.width * 1.6, dy: size.height * 1.6)
        e.particleColorBlendFactor = 1
        // Частицы живут в мире: при движении героя проплывают мимо, а не едут вместе с экраном
        e.targetNode = world
        e.zPosition = z + 0.5
        var density: CGFloat = 2.2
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
        case .fall(let color, let rate, let scale, let speed, let slant, let streak):
            // Капель на экране много, живут они доли секунды; на слабом телефоне — втрое реже
            density = MetaStore.lowEndMode ? 0.35 : 1
            let angle = -.pi / 2 + atan(slant)
            // Рождаются по всему экрану, а не у верхнего края: герой бежит, и у нижнего края остались бы пустоты
            e.particleBirthRate = rate
            e.particleLifetime = min(6, size.height * camera.xScale * 0.6 / max(1, speed))
            e.particleLifetimeRange = e.particleLifetime * 0.5
            e.emissionAngle = angle
            e.particleSpeed = speed
            e.particleSpeedRange = speed * 0.25
            e.particleScale = scale
            e.particleScaleRange = scale * 0.4
            e.particleColor = color
            // У частиц, живущих доли секунды, SpriteKit ведёт прозрачность по ключам для всех разом: раз в полсекунды
            // дождь пропадал целиком. Быстрой капле проявляться и гаснуть незачем — на такой скорости этого не видно
            if e.particleLifetime < 1 {
                e.particleAlpha = 0.75
            } else {
                e.particleAlphaSequence = SKKeyframeSequence(keyframeValues: [0, 0.75, 0.75, 0], times: [0, 0.1, 0.8, 1])
            }
            if streak {
                e.particleTexture = Self.streakTexture
                e.particleRotation = angle + .pi / 2
            } else {
                e.emissionAngleRange = 0.5
            }
        }
        camera.addChild(e)
        e.advanceSimulationTime(6)
        return e
    }

    /// Каждый кадр после камеры: туман смещается ветром и с параллаксом к движению камеры
    /// `hero` — где герой: круг света идёт за ним, а не за камерой (она отстаёт на бегу)
    func update(deltaTime dt: TimeInterval, cameraPosition: CGPoint, hero: CGPoint? = nil) {
        if let hero {
            let scale = max(0.1, camera.xScale)
            let spot = CGPoint(x: (hero.x - cameraPosition.x) / scale, y: (hero.y - cameraPosition.y) / scale)
            for air in fieldAir.values { air.shade?.position = spot }
        }
        time += dt
        for layer in air.fog + fieldAir.values.flatMap(\.fog) {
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

    /// Капля дождя: тонкий штрих, к концам тает
    private static let streakTexture: SKTexture = {
        let size = CGSize(width: 4, height: 48)
        return SKTexture(image: UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor.white.withAlphaComponent(0).cgColor, UIColor.white.cgColor, UIColor.white.withAlphaComponent(0).cgColor]
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 0.7, 1])!
            context.cgContext.clip(to: CGRect(x: 1, y: 0, width: 2, height: size.height))
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        })
    }()

    /// Сплошная заливка с мягким круглым окном: `hole` — радиус окна в долях половины картинки
    private static func shadeTexture(hole: CGFloat) -> SKTexture {
        let side: CGFloat = 512
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            let colors = [UIColor.white.withAlphaComponent(0).cgColor, UIColor.white.withAlphaComponent(0).cgColor, UIColor.white.cgColor]
            let edge = min(0.95, hole)
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray,
                                      locations: [0, edge * 0.55, edge])!
            let center = CGPoint(x: side / 2, y: side / 2)
            context.cgContext.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center,
                                                 endRadius: side / 2, options: .drawsAfterEndLocation)
        }
        return SKTexture(image: image)
    }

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
