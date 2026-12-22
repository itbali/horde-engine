import SpriteKit

/// Спутник героя (`companions.json`): держится рядом, стреляет сам и бегает за добычей. Врагам не цель и дороги никому не загораживает.
/// Что можно подобрать и что при этом происходит, решает сцена
final class CompanionNode: SKNode {
    let def: CompanionDef
    private(set) var level: Int
    /// За какой добычей бежит
    private(set) weak var errand: DropEntity?

    private let sprite: SKSpriteNode
    private let shadow: SKShapeNode
    private var animator: CharacterAnimatorComponent?
    /// Высота картинки над землёй: летающий парит
    private var lift: CGFloat = 0
    private var clock: TimeInterval = .random(in: 0..<3)
    private var fireTimer: TimeInterval = 0.8
    /// Не взял: рюкзак полон — вещи пока не трогает
    private var refusal: TimeInterval = 0
    private var side: CGFloat = -1
    private var isWalking = false

    static let followDistance: CGFloat = 62
    static let reach: CGFloat = 26

    static func texture(_ def: CompanionDef) -> SKTexture? { AssetStore.optionalTexture(subdirectory: "companions", def.sprite) }

    init(def: CompanionDef, level: Int) {
        self.def = def
        self.level = level
        sprite = SKSpriteNode(texture: Self.texture(def))
        let width = def.height(1) * 0.8
        shadow = SKShapeNode(ellipseOf: CGSize(width: width, height: width * 0.34))
        super.init()
        zPosition = GameConfig.Z.player + (def.flies == true ? 2 : -1)
        shadow.fillColor = SKColor(white: 0, alpha: 0.28)
        shadow.strokeColor = .clear
        shadow.zPosition = -1
        addChild(shadow)
        addChild(sprite)
        fit()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Рост по уровню: кадры персонажа, если они нарисованы, иначе картинка карточки
    private func fit() {
        let height = def.height(level)
        if let frames = CharacterFrameSet.load(skin: def.sprite) {
            animator = CharacterAnimatorComponent(sprite: sprite, normal: frames, damaged: nil, characterHeight: height)
            sprite.position.y = -height / 2
            sprite.xScale = abs(sprite.xScale)
        } else if let size = sprite.texture?.size() {
            sprite.size = CGSize(width: height * size.width / max(1, size.height), height: height)
        }
        lift = def.flies == true ? height * 0.6 : 0
        shadow.setScale(height / def.height(1))
        shadow.position.y = -height / 2
    }

    func grow(to level: Int) {
        guard level != self.level else { return }
        self.level = level
        fit()
        run(.sequence([.scale(to: 1.35, duration: 0.14), .scale(to: 1, duration: 0.2)]))
    }

    /// Рядом с героем, со стороны спины
    func home(_ player: PlayerEntity) -> CGPoint {
        CGPoint(x: player.position.x + side * Self.followDistance, y: player.position.y + (def.flies == true ? 18 : -12))
    }

    /// Герой перенёсся (мини-карта) — спутник рядом
    func join(_ player: PlayerEntity) {
        errand = nil
        position = home(player)
    }

    /// `wants` — нужна ли добыча сейчас; `take` — подобрать, false — некуда
    func tick(deltaTime dt: TimeInterval, player: PlayerEntity, targets: [DamageableTarget], drops: [DropEntity],
              wants: (DropEntity) -> Bool, take: (DropEntity) -> Bool, fire: (CGPoint, CGFloat, ShotSpec) -> Void) {
        clock += dt
        refusal -= dt
        if let vx = player.physicsBody?.velocity.dx, abs(vx) > 40 { side = vx > 0 ? -1 : 1 }
        if hypot(position.x - player.position.x, position.y - player.position.y) > 1400 { join(player) }

        chooseErrand(player: player, drops: drops, wants: wants)
        let goal = errand?.position ?? home(player)
        let dx = goal.x - position.x, dy = goal.y - position.y, distance = hypot(dx, dy)
        if errand != nil || isWalking || distance > 44 {
            let top = max(player.effectiveMoveSpeed, GameConfig.playerMoveSpeed) * (def.collect?.speed ?? 1.5)
            // К герою подходит плавно, за добычей — бегом
            let speed = errand == nil ? min(top, max(60, distance * 5)) : top
            let step = min(distance, speed * CGFloat(dt))
            if distance > 0.5 {
                position.x += dx / distance * step
                position.y += dy / distance * step
            }
            isWalking = distance - step > 8
            if abs(dx) > 6 { face(left: dx < 0) }
        }
        if let drop = errand, hypot(drop.position.x - position.x, drop.position.y - position.y) <= Self.reach {
            errand = nil
            if !take(drop) { refusal = 4 }
        }
        shoot(dt, player: player, targets: targets, fire: fire)
        animate(dt)
    }

    private func chooseErrand(player: PlayerEntity, drops: [DropEntity], wants: (DropEntity) -> Bool) {
        guard let collect = def.collect else { return }
        let radius = def.radius(level)
        func fromHero(_ drop: DropEntity) -> CGFloat { hypot(drop.position.x - player.position.x, drop.position.y - player.position.y) }
        if let drop = errand {
            if drops.contains(where: { $0 === drop }), fromHero(drop) < radius * 1.2, wants(drop) { return }
            errand = nil
        }
        errand = drops.filter { drop in
            guard collect.loot?.contains(drop.kind.loot) ?? true, !drop.isItem || refusal <= 0 else { return false }
            let distance = fromHero(drop)
            // Что и так летит к герою — не трогает
            return distance <= radius && (drop.isItem || distance > player.stats.pickupRadius) && wants(drop)
        }.min { a, b in
            hypot(a.position.x - position.x, a.position.y - position.y) < hypot(b.position.x - position.x, b.position.y - position.y)
        }
    }

    private func shoot(_ dt: TimeInterval, player: PlayerEntity, targets: [DamageableTarget], fire: (CGPoint, CGFloat, ShotSpec) -> Void) {
        guard let shot = def.shoot else { return }
        fireTimer -= dt
        guard fireTimer <= 0 else { return }
        let k = EnemyType.worldScale, range = shot.range * k
        var best: (target: DamageableTarget, distance: CGFloat)?
        for target in targets where !target.isDeadTarget {
            let d = hypot(target.targetPosition.x - position.x, target.targetPosition.y - position.y)
            if d < best?.distance ?? range { best = (target, d) }
        }
        guard let best else { return }
        let base = player.weapon.sustainedDPS * CGFloat(def.share(level) * shot.every) * (1 + player.stats.minionDamage)
        // Меньше единицы — не «ноль урона», а реже по единице
        fireTimer = shot.every / Double(min(1, max(0.05, base)))
        let isCrit = CGFloat.random(in: 0..<1) < player.stats.critChance
        let raw = max(1, base) * (isCrit ? 1 + player.stats.critDamage : 1)
        let whole = raw.rounded(.down)
        let damage = Int(whole) + (CGFloat.random(in: 0..<1) < raw - whole ? 1 : 0)
        let origin = CGPoint(x: position.x, y: position.y + lift)
        let angle = atan2(best.target.targetPosition.y - origin.y, best.target.targetPosition.x - origin.x)
        if errand == nil { face(left: cos(angle) < 0) }
        var spec = ShotSpec(damage: damage, speed: (shot.speed ?? 12) * 60 * k, range: range * 1.15, pierce: shot.pierce ?? 0,
                            aoeRadius: (shot.aoe ?? 0) * k, color: shot.color?.color ?? SKColor(red: 0.6, green: 0.9, blue: 1, alpha: 1), isCrit: isCrit,
                            status: shot.status.map { ($0.kind, $0.chance, $0.duration) }, bonusFrozenChance: 0)
        spec.look = shot.look
        fire(origin, angle, spec)
        if let sound = shot.sound { SFXManager.shared.play(named: sound, fallback: nil, volume: 0.3) }
    }

    private func face(left: Bool) { sprite.xScale = left ? -abs(sprite.xScale) : abs(sprite.xScale) }

    private func animate(_ dt: TimeInterval) {
        let height = def.height(level)
        if let animator {
            animator.speedFactor = isWalking || errand != nil ? 1 : 0
            animator.update(deltaTime: dt)
            sprite.position.y = -height / 2 + lift + (lift > 0 ? CGFloat(sin(clock * 4)) * 4 : 0)
        } else if lift > 0 {
            sprite.position.y = lift + CGFloat(sin(clock * 4)) * 4
        } else {
            // Без кадров — подпрыгивает на бегу
            let hop = isWalking || errand != nil ? abs(CGFloat(sin(clock * 12))) : 0
            sprite.position.y = hop * height * 0.16
            sprite.yScale = 1 + hop * 0.06
        }
    }
}

private extension DropEntity.Kind {
    var loot: CompanionDef.Loot {
        switch self {
        case .coin: return .coin
        case .medkit: return .medkit
        case .ammoBox: return .ammo
        case .item: return .item
        case .buffChest: return .chest
        }
    }
}
