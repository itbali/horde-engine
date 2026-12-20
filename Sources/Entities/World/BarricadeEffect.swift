import SpriteKit

/// Баррикада инженера (навык `barricade`, 17.12.2026). В веб-версии навык был недоделан: враги её
/// не замечали, ломали только пули самого героя — поведение здесь наше.
/// Стенка из трёх стальных ящиков (`abilities/barricade`, по 64 px TS) поперёк направления к ближайшему
/// врагу, в 80 px TS от героя: перекрывает сектор около 100°. Один ящик, как в вебе, закрывал слишком
/// узкий сектор — толпа со всех сторон до него почти не доходила (замер 52-й волны: 40–55 урона за 90 с).
/// Тело — статичное препятствие: в него упираются герой и враги (призраки проходят насквозь).
/// Карта обхода (`NavField`) его не учитывает, как и ящики, поэтому враги не обходят стенку,
/// а упираются, останавливаются и бьют её своим обычным ударом (`MeleeAttackComponent`). Пули героя,
/// плевки, огонь, лазер, гранаты и облака проходят сквозь. Прочность общая: 500 × рост урона врагов
/// с волной × 1.2 у инженера — держит одинаково на любой волне. Стоит 20 с (меньше кулдауна 30 с);
/// новая заменяет старую.
final class BarricadeEffect: SKNode, WorldEffect {
    /// Стоящие баррикады сцены — их видят удары врагов. Сцена чистит список при выходе
    static var active: [BarricadeEffect] = []
    #if DEBUG
    /// Замеры (`-demoBench`): сколько урона баррикады приняли на себя за забег и сколько раз их сломали
    static var benchAbsorbed = 0
    static var benchBroken = 0
    #endif

    static let lifetime: TimeInterval = 20
    /// Расстояние от героя до центра стенки, px TS × масштаб мира
    static let distance: CGFloat = 80 * EnemyType.worldScale
    /// Ширина одного ящика
    static let segmentWidth: CGFloat = 64 * EnemyType.worldScale

    /// Центры трёх ящиков относительно центра стенки — поперёк направления `angle`
    static func segmentOffsets(angle: CGFloat) -> [CGPoint] {
        let step = segmentWidth * 0.95
        let across = CGPoint(x: -sin(angle), y: cos(angle))
        return [-1, 0, 1].map { CGPoint(x: across.x * step * $0, y: across.y * step * $0) }
    }

    let maxHP: Int
    private(set) var hp: Int
    private var age: TimeInterval = 0
    private var sprites: [SKSpriteNode] = []
    private let barBack: SKSpriteNode
    private let bar: SKSpriteNode
    /// Тело ящика: нижняя часть картинки (верх нарисован в перспективе)
    private let footprint: CGSize
    private let bodyCenters: [CGPoint]

    var isBroken: Bool { hp <= 0 }

    /// Специализации инженера (`SkillMod`): починка, шипы, лечение героя рядом, стрельба
    private let mod: SkillMod
    private var repairCarry: CGFloat = 0
    private var spikeTimer: TimeInterval = 0
    private var healTimer: TimeInterval = 0
    private var shotTimer: TimeInterval = 0

    /// `durability` — множитель прокачки навыка (`ClassSkillUpgrade.barricade`) и специализации
    init(wave: Int, classMult: CGFloat = 1, angle: CGFloat = 0, durability: CGFloat = 1, mod: SkillMod = SkillMod()) {
        maxHP = Int((500 * Difficulty.damageMod(wave: wave) * classMult * durability).rounded())
        hp = maxHP
        self.mod = mod
        let texture = AssetStore.texture(.abilities, "barricade")
        let width = Self.segmentWidth
        let height = width * texture.size().height / max(1, texture.size().width)
        footprint = CGSize(width: width * 0.9, height: height * 0.6)
        let offsets = Self.segmentOffsets(angle: angle)
        bodyCenters = offsets.map { CGPoint(x: $0.x, y: $0.y - height * 0.14) }
        barBack = SKSpriteNode(color: SKColor(white: 0, alpha: 0.7), size: CGSize(width: width * 0.9, height: 5))
        bar = SKSpriteNode(color: SKColor(red: 0.4, green: 0.9, blue: 0.4, alpha: 1), size: CGSize(width: width * 0.9 - 2, height: 3))
        super.init()
        zPosition = GameConfig.Z.obstacles

        // Нижний ящик рисуется поверх верхнего
        for (index, offset) in offsets.enumerated() {
            let sprite = SKSpriteNode(texture: texture, size: CGSize(width: width, height: height))
            sprite.position = CGPoint(x: offset.x, y: offset.y + 40)
            sprite.zPosition = -offset.y * 0.001
            sprite.alpha = 0
            addChild(sprite)
            sprites.append(sprite)
            // Падают сверху по очереди и пружинят, как турель
            let drop = SKAction.moveTo(y: offset.y, duration: 0.18)
            drop.timingMode = .easeIn
            sprite.run(.sequence([
                .wait(forDuration: 0.06 * Double(index)),
                .group([drop, .fadeIn(withDuration: 0.12)]),
                .scaleX(to: 1.12, y: 0.88, duration: 0.06), .scale(to: 1, duration: 0.1),
            ]))
        }
        let parts = bodyCenters.map { SKPhysicsBody(rectangleOf: footprint, center: $0) }
        let body = SKPhysicsBody(bodies: parts)
        body.isDynamic = false
        body.categoryBitMask = GameConfig.Physics.obstacle
        physicsBody = body

        let top = offsets.map(\.y).max() ?? 0
        barBack.position = CGPoint(x: offsets.first { $0.y == top }?.x ?? 0, y: top + height / 2 + 6)
        barBack.zPosition = 2
        addChild(barBack)
        bar.anchorPoint = CGPoint(x: 0, y: 0.5)
        bar.position = CGPoint(x: barBack.position.x - bar.size.width / 2, y: barBack.position.y)
        bar.zPosition = 3
        addChild(bar)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Расстояние от точки до края ближайшего ящика (0 — внутри)
    func distance(to point: CGPoint) -> CGFloat {
        bodyCenters.map { local in
            let center = CGPoint(x: position.x + local.x, y: position.y + local.y)
            let dx = max(abs(point.x - center.x) - footprint.width / 2, 0)
            let dy = max(abs(point.y - center.y) - footprint.height / 2, 0)
            return hypot(dx, dy)
        }.min() ?? .infinity
    }

    /// Удар врага или босса
    func receiveHit(_ amount: Int) {
        guard hp > 0 else { return }
        #if DEBUG
        Self.benchAbsorbed += min(hp, max(1, amount))
        if hp <= max(1, amount) { Self.benchBroken += 1 }
        #endif
        hp -= max(1, amount)
        let fraction = max(0, CGFloat(hp) / CGFloat(max(1, maxHP)))
        bar.xScale = fraction
        bar.color = SKColor(red: 0.4 + 0.55 * (1 - fraction), green: 0.25 + 0.65 * fraction, blue: 0.3, alpha: 1)
        if hp <= 0 {
            crumble()
            return
        }
        for sprite in sprites {
            sprite.removeAction(forKey: "hit")
            sprite.color = SKColor(red: 1, green: 0.55, blue: 0.2, alpha: 1)
            sprite.colorBlendFactor = 0.5
            sprite.run(.colorize(withColorBlendFactor: 0, duration: 0.12), withKey: "hit")
        }
    }

    func tick(deltaTime dt: TimeInterval,
              targets: [DamageableTarget],
              player: PlayerEntity,
              fireProjectile: (CGPoint, CGFloat, ShotSpec) -> Void) -> Bool {
        guard hp > 0 else { return false }
        age += dt
        if age >= Self.lifetime {
            crumble()
            return false
        }
        // Последние 3 с мигает — скоро рассыплется
        if Self.lifetime - age < 3, action(forKey: "expire") == nil {
            run(.repeatForever(.sequence([.fadeAlpha(to: 0.45, duration: 0.25), .fadeAlpha(to: 1, duration: 0.25)])),
                withKey: "expire")
        }
        applySpecs(dt, targets: targets, player: player, fireProjectile: fireProjectile)
        return true
    }

    /// Механик: чинится; Оружейник: шипы; Фортификатор: лечит героя рядом; Бастион: стреляет, как турель
    private func applySpecs(_ dt: TimeInterval, targets: [DamageableTarget], player: PlayerEntity,
                            fireProjectile: (CGPoint, CGFloat, ShotSpec) -> Void) {
        if mod.wallRepair > 0, hp < maxHP {
            repairCarry += CGFloat(maxHP) * mod.wallRepair * CGFloat(dt)
            if repairCarry >= 1 {
                hp = min(maxHP, hp + Int(repairCarry))
                repairCarry -= CGFloat(Int(repairCarry))
                refreshBar()
            }
        }
        if mod.wallSpikes {
            spikeTimer -= dt
            if spikeTimer <= 0 {
                spikeTimer = 0.5
                let damage = max(1, Int((CGFloat(maxHP) * 0.012).rounded()))
                for target in targets where !target.isDeadTarget && distance(to: target.targetPosition) < target.bodyRadius + 14 {
                    target.receiveDamage(damage, isCrit: false)
                }
            }
        }
        if mod.wallHeal {
            healTimer -= dt
            if healTimer <= 0 {
                healTimer = 1.0 / 3
                if distance(to: player.position) < 160 { player.heal(1) }
            }
        }
        if mod.wallTurret {
            shotTimer -= dt
            let range: CGFloat = 320 * EnemyType.worldScale
            guard shotTimer <= 0 else { return }
            let origin = CGPoint(x: position.x, y: position.y + 30)
            let target = targets.filter { !$0.isDeadTarget }.min {
                hypot($0.targetPosition.x - origin.x, $0.targetPosition.y - origin.y)
                    < hypot($1.targetPosition.x - origin.x, $1.targetPosition.y - origin.y)
            }
            guard let target, hypot(target.targetPosition.x - origin.x, target.targetPosition.y - origin.y) < range else { return }
            shotTimer = 0.4
            let angle = atan2(target.targetPosition.y - origin.y, target.targetPosition.x - origin.x)
            // Как у турели: 6 × (1 + minionDamage), крит — по шансу героя
            let isCrit = CGFloat.random(in: 0..<1) < player.stats.critChance
            let raw = 6 * (1 + player.stats.minionDamage) * (isCrit ? 1 + player.stats.critDamage : 1)
            fireProjectile(origin, angle, ShotSpec(damage: max(1, Int(raw.rounded())), speed: 900, range: range, pierce: 0,
                                                   aoeRadius: 0, color: SKColor(red: 0.4, green: 0.85, blue: 1, alpha: 1),
                                                   isCrit: isCrit, status: nil, bonusFrozenChance: 0))
            if let parent { VFX.play("hits", anim: "muzzle", at: origin, extent: 22, in: parent, rotation: angle) }
            SFXManager.shared.play(.shotLight, volume: 0.3)
        }
    }

    private func refreshBar() {
        let fraction = max(0, CGFloat(hp) / CGFloat(max(1, maxHP)))
        bar.xScale = fraction
        bar.color = SKColor(red: 0.4 + 0.55 * (1 - fraction), green: 0.25 + 0.65 * fraction, blue: 0.3, alpha: 1)
    }

    /// Ящики рассыпаются на куски своей картинки (3×3) и гаснут; тело убирается сразу
    func crumble() {
        hp = min(hp, 0)
        physicsBody = nil
        Self.active.removeAll { $0 === self }
        guard let parent else {
            removeFromParent()
            return
        }
        let n = 3
        for sprite in sprites {
            guard let texture = sprite.texture else { continue }
            let center = CGPoint(x: position.x + sprite.position.x, y: position.y + sprite.position.y)
            let piece = CGSize(width: sprite.size.width / CGFloat(n), height: sprite.size.height / CGFloat(n))
            for row in 0..<n {
                for col in 0..<n {
                    let rect = CGRect(x: CGFloat(col) / CGFloat(n), y: CGFloat(row) / CGFloat(n),
                                      width: 1 / CGFloat(n), height: 1 / CGFloat(n))
                    let part = SKSpriteNode(texture: SKTexture(rect: rect, in: texture), size: piece)
                    let offset = CGPoint(x: (CGFloat(col) - 1) * piece.width, y: (CGFloat(row) - 1) * piece.height)
                    part.position = CGPoint(x: center.x + offset.x, y: center.y + offset.y)
                    part.zPosition = zPosition + 1
                    parent.addChild(part)
                    let push = CGFloat.random(in: 0.6...1.3)
                    let land = CGPoint(x: part.position.x + offset.x * push + .random(in: -8...8),
                                       y: center.y - sprite.size.height * 0.3 + offset.y * 0.3 + .random(in: -8...8))
                    let fly = SKAction.move(to: land, duration: 0.35)
                    fly.timingMode = .easeOut
                    part.run(.sequence([
                        .group([fly, .rotate(byAngle: .random(in: -2...2), duration: 0.35)]),
                        .wait(forDuration: 0.8), .fadeOut(withDuration: 0.5), .removeFromParent(),
                    ]))
                }
            }
        }
        removeFromParent()
    }
}
