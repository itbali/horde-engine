import SpriteKit

/// Покадровые эффекты: взрывы, огонь, яд, ударные волны, искры, брызги.
/// Кадры — `assets/effects/<имя>/<анимация>_NN.webp` + meta.json (к/с, зациклен ли, размер кадра);
/// листы рисуются на чёрном фоне и выгружаются `scripts/sprites/batch_effects.py`.
/// Эффекты добавляются в мировой узел, поэтому на паузе стоят вместе с игрой.
/// Нет кадров — эффект просто не появляется (вызывающий код оставляет свой запасной вид).
enum VFX {

    struct Frames {
        let animations: [String: [SKTexture]]
        let fps: Double
        let loop: Bool
        /// Холст кадра, px
        let size: CGSize
        /// Статус поверх врага (`StatusOverlay`): ширина и высота в размерах видимого тела; nil — обычные
        var cover: CGSize?

        func textures(_ name: String) -> [SKTexture] {
            animations[name] ?? animations["play"] ?? animations.values.first ?? []
        }
    }

    private struct Meta: Decodable {
        let fps: Double
        let loop: Bool
        let size: [CGFloat]
        let animations: [String: Int]
        let cover: [CGFloat]?
    }

    private static var cache: [String: Frames?] = [:]

    static func frames(_ name: String) -> Frames? {
        if let cached = cache[name] { return cached }
        let dir = "effects/\(name)"
        var result: Frames?
        if let data = AssetStore.data(subdirectory: dir, "meta", ext: "json"),
           let meta = try? JSONDecoder().decode(Meta.self, from: data), meta.size.count == 2 {
            var animations: [String: [SKTexture]] = [:]
            for (anim, count) in meta.animations where count > 0 {
                let textures = (1...count).compactMap {
                    AssetStore.optionalTexture(subdirectory: dir, anim + "_" + String(format: "%02d", $0))
                }
                if textures.count == count { animations[anim] = textures }
            }
            if !animations.isEmpty {
                result = Frames(animations: animations, fps: meta.fps, loop: meta.loop,
                                size: CGSize(width: meta.size[0], height: meta.size[1]),
                                cover: meta.cover.flatMap { $0.count == 2 ? CGSize(width: $0[0], height: $0[1]) : nil })
            }
        }
        cache[name] = result
        return result
    }

    /// Кусочки из задетой цели (щепки, шерсть, искры): разлетаются веером от удара `away` и падают, крутясь
    static func chips(at point: CGPoint, away: CGFloat, colors: [SKColor], count: Int, in parent: SKNode) {
        for _ in 0..<count {
            let piece = SKSpriteNode(color: colors.randomElement() ?? .brown,
                                     size: CGSize(width: .random(in: 3...7), height: .random(in: 2...4)))
            piece.position = point
            piece.zPosition = GameConfig.Z.effects
            piece.zRotation = .random(in: 0...(2 * .pi))
            parent.addChild(piece)
            let direction = away + .random(in: -0.9...0.9)
            let distance = CGFloat.random(in: 25...60)
            let rise = CGFloat.random(in: 10...28)
            let time = TimeInterval.random(in: 0.35...0.55)
            let out = SKAction.moveBy(x: cos(direction) * distance, y: sin(direction) * distance * 0.6, duration: time)
            out.timingMode = .easeOut
            let hop = SKAction.sequence([.moveBy(x: 0, y: rise, duration: time * 0.4), .moveBy(x: 0, y: -rise - 8, duration: time * 0.6)])
            hop.timingMode = .easeIn
            piece.run(.sequence([
                .group([out, hop, .rotate(byAngle: .random(in: -9...9), duration: time)]),
                .fadeOut(withDuration: 0.25), .removeFromParent(),
            ]))
        }
    }

    /// Спрайт эффекта: `extent` — больший размер кадра в единицах мира
    private static func sprite(_ frames: Frames, anim: String, extent: CGFloat) -> SKSpriteNode {
        let textures = frames.textures(anim)
        let node = SKSpriteNode(texture: textures.first)
        let scale = extent / max(frames.size.width, frames.size.height)
        node.size = CGSize(width: frames.size.width * scale, height: frames.size.height * scale)
        node.zPosition = GameConfig.Z.effects
        return node
    }

    /// Разовый эффект: проигрывается один раз и удаляется
    @discardableResult
    static func play(_ name: String, anim: String = "play", at point: CGPoint, extent: CGFloat, in parent: SKNode,
                     rotation: CGFloat = 0, speed: Double = 1, z: CGFloat? = nil) -> SKSpriteNode? {
        guard let frames = frames(name) else { return nil }
        let node = sprite(frames, anim: anim, extent: extent)
        node.position = point
        node.zRotation = rotation
        if let z { node.zPosition = z }
        parent.addChild(node)
        let textures = frames.textures(anim)
        node.run(.sequence([
            .animate(with: textures, timePerFrame: 1 / (frames.fps * speed)),
            .removeFromParent(),
        ]))
        return node
    }

    /// Зацикленный эффект (облако, ракета, летящий плевок); удаляет владелец
    static func looping(_ name: String, anim: String = "play", extent: CGFloat, speed: Double = 1) -> SKSpriteNode? {
        guard let frames = frames(name) else { return nil }
        let node = sprite(frames, anim: anim, extent: extent)
        let textures = frames.textures(anim)
        // Разная начальная фаза, чтобы одинаковые эффекты рядом не мигали в такт
        let offset = Int.random(in: 0..<textures.count)
        let shifted = Array(textures[offset...] + textures[..<offset])
        node.texture = shifted.first
        node.run(.repeatForever(.animate(with: shifted, timePerFrame: 1 / (frames.fps * speed))))
        return node
    }

    /// Кольцо под ногами (`aura_*`, `loot_glow`: круг вида сверху, край на 0,94 половины кадра —
    /// scripts/sprites/telegraphs.py). `squash` — сжатие по вертикали (кольцо лежит на земле перед
    /// камерой 3/4), кольцо медленно вращается в своей плоскости и дышит; `tint` перекрашивает белое.
    /// Слабый телефон / Reduce Motion — без вращения. Нет картинки — nil.
    static func groundRing(_ name: String, radius: CGFloat, squash: CGFloat = 0.36, tint: SKColor? = nil,
                           spin: TimeInterval = 6) -> SKNode? {
        guard let texture = frames(name)?.textures("play").first else { return nil }
        let plane = SKNode()
        plane.yScale = squash
        let ring = SKSpriteNode(texture: texture, size: CGSize(width: 2 * radius / 0.94, height: 2 * radius / 0.94))
        if let tint {
            ring.color = tint
            ring.colorBlendFactor = 1
        }
        plane.addChild(ring)
        if !MetaStore.reduceEffects {
            ring.run(.repeatForever(.rotate(byAngle: -.pi * 2, duration: spin)))
        }
        ring.run(.repeatForever(.sequence([
            .group([.scale(to: 1.08, duration: 0.45), .fadeAlpha(to: 0.7, duration: 0.45)]),
            .group([.scale(to: 0.96, duration: 0.45), .fadeAlpha(to: 1, duration: 0.45)]),
        ])))
        return plane
    }

    /// Анимация растянута на заданное время (пламя огнемёта живёт столько, сколько летит)
    static func stretched(_ name: String, anim: String = "play", extent: CGFloat, duration: TimeInterval) -> SKSpriteNode? {
        guard let frames = frames(name) else { return nil }
        let node = sprite(frames, anim: anim, extent: extent)
        let textures = frames.textures(anim)
        node.run(.animate(with: textures, timePerFrame: max(0.01, duration / Double(textures.count))))
        return node
    }
}
