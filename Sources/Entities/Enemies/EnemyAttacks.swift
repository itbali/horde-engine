import SpriteKit

/// Особые атаки врагов по герою (плевок и крик — в сцене, с 2.0.1):
/// - бес (`inferno`) дышит огнём перед собой — маленький огнемёт: конус, урон и поджог;
/// - кристальный (`crystal`) бьёт лучом, как Кристальный голем, только слабее: 0,8 с прицела, потом луч;
/// - механический (`construct`) кидает гранату издалека: метка на земле, пока летит, взрыв без уворота;
/// - радиоактивный (`radiocative`) после смерти оставляет ядовитое облако (`ToxicCloudHazard`).
/// Направление и точка удара берутся в начале замаха — от атаки можно уйти. Урон растёт с волной
/// (`Difficulty.damageMod`), у элиты больше. Таймеры — на мировом узле: на паузе стоят вместе с миром.
final class EnemyAttacks {
    private weak var world: SKNode?
    private weak var player: PlayerEntity?
    private let wave: () -> Int
    /// Покадровая вспышка удара по площади и кольцо радиуса — у сцены (`GameScene.burst`)
    private let burst: (String, CGPoint, CGFloat, SKColor) -> Void

    init(world: SKNode, player: PlayerEntity, wave: @escaping () -> Int,
         burst: @escaping (String, CGPoint, CGFloat, SKColor) -> Void) {
        self.world = world
        self.player = player
        self.wave = wave
        self.burst = burst
    }

    private static let k = EnemyType.worldScale

    /// Урон особой атаки: база × рост волны, элита больнее
    func damage(_ base: CGFloat, from enemy: EnemyEntity) -> Int {
        max(1, Int((base * Difficulty.damageMod(wave: wave()) * (enemy.isElite ? Difficulty.eliteDamage : 1)).rounded()))
    }

    // MARK: Бес — огонь перед собой

    static let flameRange: CGFloat = 140
    static let flameHalfAngle: CGFloat = .pi / 7
    static let flameBreath: TimeInterval = 0.7

    /// Точка в конусе пламени: не дальше `flameRange` от пасти и не дальше `flameHalfAngle` от оси
    static func inFlame(_ point: CGPoint, origin: CGPoint, angle: CGFloat) -> Bool {
        let dx = point.x - origin.x, dy = point.y - origin.y
        let distance = hypot(dx, dy)
        guard distance <= flameRange else { return false }
        guard distance > 12 else { return true }
        var delta = atan2(dy, dx) - angle
        while delta > .pi { delta -= 2 * .pi }
        while delta < -.pi { delta += 2 * .pi }
        return abs(delta) <= flameHalfAngle
    }

    func flame(from imp: EnemyEntity) {
        guard let world, let player else { return }
        let angle = atan2(player.position.y - imp.position.y, player.position.x - imp.position.x)
        let mouth = CGPoint(x: imp.position.x + cos(angle) * 14, y: imp.position.y + sin(angle) * 14 + imp.sprite.size.height * 0.12)
        imp.holdStill(for: Self.flameBreath + 0.15)
        imp.playAttackAnimation()
        SFXManager.shared.play(.shotFlame, volume: 0.45)
        // Пламя огнемёта, только короче: язык начинается у пасти и тянется к герою
        if let fire = VFX.stretched("flame", extent: Self.flameRange, duration: Self.flameBreath) {
            fire.anchorPoint = CGPoint(x: 0.03, y: 0.5)
            fire.position = mouth
            fire.zRotation = angle
            fire.zPosition = GameConfig.Z.effects
            world.addChild(fire)
            fire.run(.sequence([.wait(forDuration: Self.flameBreath), .removeFromParent()]))
        }
        let hit = damage(12, from: imp)
        // Урон — когда язык дотянулся, один раз за выдох
        world.run(.sequence([.wait(forDuration: 0.25), .run { [weak imp, weak player] in
            guard let imp, !imp.isDead, let player else { return }
            guard Self.inFlame(player.position, origin: mouth, angle: angle) else { return }
            player.takeDamage(hit, source: .projectile, by: .of(imp))
            player.statuses.apply(.burn, duration: 2)
        }]))
    }

    // MARK: Кристальный — луч

    static let laserLength: CGFloat = 560
    static let laserHalfWidth: CGFloat = 20
    static let laserCharge: TimeInterval = 0.8

    /// Расстояние от точки до отрезка луча
    static func distance(_ point: CGPoint, toBeamFrom origin: CGPoint, angle: CGFloat, length: CGFloat) -> CGFloat {
        let ux = cos(angle), uy = sin(angle)
        let px = point.x - origin.x, py = point.y - origin.y
        let t = max(0, min(length, px * ux + py * uy))
        return hypot(px - ux * t, py - uy * t)
    }

    func laser(from crystal: EnemyEntity) {
        guard let world, let player else { return }
        let origin = CGPoint(x: crystal.position.x, y: crystal.position.y + crystal.sprite.size.height * 0.15)
        let angle = atan2(player.position.y - origin.y, player.position.x - origin.x)
        let color = SKColor(red: 0.8, green: 0.45, blue: 1, alpha: 1)
        crystal.holdStill(for: Self.laserCharge + 0.35)

        // Прицел: тонкая мигающая линия по будущему лучу
        let aim = Self.beam(length: Self.laserLength, width: 1.5, color: color.withAlphaComponent(0.55))
        aim.position = origin
        aim.zRotation = angle
        world.addChild(aim)
        aim.run(.sequence([
            .repeat(.sequence([.fadeAlpha(to: 0.25, duration: 0.1), .fadeAlpha(to: 1, duration: 0.1)]),
                    count: Int(Self.laserCharge / 0.2)),
            .removeFromParent(),
        ]))

        let hit = damage(18, from: crystal)
        world.run(.sequence([.wait(forDuration: Self.laserCharge), .run { [weak self, weak crystal, weak player] in
            guard let self, let world = self.world, let crystal, !crystal.isDead, crystal.statuses.canAct else { return }
            crystal.playAttackAnimation()
            if let sound = crystal.type.def.special?.sound {
                SFXManager.shared.play(named: sound, fallback: .shotEnergy, volume: 0.4)
            } else {
                SFXManager.shared.play(.shotEnergy, volume: 0.4)
            }
            // Луч: широкое свечение и белая сердцевина, гаснет за четверть секунды
            let glow = Self.beam(length: Self.laserLength, width: Self.laserHalfWidth * 1.4, color: color.withAlphaComponent(0.45))
            let core = Self.beam(length: Self.laserLength, width: 4, color: .white)
            for line in [glow, core] {
                line.position = origin
                line.zRotation = angle
                world.addChild(line)
                line.run(.sequence([.fadeOut(withDuration: 0.25), .removeFromParent()]))
            }
            if let flash = crystal.type.def.special?.effect { VFX.play(flash, at: origin, extent: 70, in: world) }
            guard let player,
                  Self.distance(player.position, toBeamFrom: origin, angle: angle, length: Self.laserLength) <= Self.laserHalfWidth
            else { return }
            player.takeDamage(hit, source: .projectile, by: .of(crystal))
            player.statuses.apply(.slow, duration: 1.5)
        }]))
    }

    private static func beam(length: CGFloat, width: CGFloat, color: SKColor) -> SKShapeNode {
        let path = CGMutablePath()
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: length, y: 0))
        let line = SKShapeNode(path: path)
        line.strokeColor = color
        line.lineWidth = width
        line.lineCap = .round
        line.zPosition = GameConfig.Z.effects
        return line
    }

    // MARK: Механический — граната

    static let grenadeRadius: CGFloat = 70 * k
    static let grenadeFlight: TimeInterval = 0.9

    func grenade(from bot: EnemyEntity) {
        guard let world, let player else { return }
        let start = CGPoint(x: bot.position.x, y: bot.position.y + bot.sprite.size.height * 0.2)
        let landing = player.position
        let orange = SKColor(red: 1, green: 0.55, blue: 0.15, alpha: 1)
        bot.holdStill(for: 0.35)
        bot.playAttackAnimation()
        SFXManager.shared.play(.shotLauncher, volume: 0.4)

        // Метка падения на весь радиус взрыва: пока граната летит, из круга можно выйти
        let marker = Telegraph.make(style: bot.type.def.special?.telegraph, radius: Self.grenadeRadius, duration: Self.grenadeFlight, color: orange)
        marker.position = landing
        marker.zPosition = GameConfig.Z.props + 1
        world.addChild(marker)

        // Граната летит дугой: узел — по прямой, сама граната — вверх и вниз
        let carrier = SKNode()
        carrier.position = start
        carrier.zPosition = GameConfig.Z.effects
        world.addChild(carrier)
        // Снаряд — эффект пакета (`special.effect`, ряд `fly`: шишка белки) или граната движка
        let own = bot.type.def.special?.effect.flatMap { VFX.looping($0, anim: "fly", extent: 34) }
        let shell: SKNode = own ?? VFX.looping("ordnance", anim: "grenade", extent: 34) ?? {
            let ball = SKShapeNode(circleOfRadius: 6)
            ball.fillColor = SKColor(white: 0.25, alpha: 1)
            ball.strokeColor = orange
            return ball
        }()
        carrier.addChild(shell)
        let up = SKAction.moveBy(x: 0, y: 70, duration: Self.grenadeFlight / 2)
        up.timingMode = .easeOut
        let down = SKAction.moveBy(x: 0, y: -70, duration: Self.grenadeFlight / 2)
        down.timingMode = .easeIn
        shell.run(.group([.sequence([up, down]), .rotate(byAngle: -.pi * 3, duration: Self.grenadeFlight)]))
        carrier.run(.sequence([.move(to: landing, duration: Self.grenadeFlight), .removeFromParent()]))

        let hit = damage(22, from: bot), origin = DamageOrigin.of(bot)
        world.run(.sequence([.wait(forDuration: Self.grenadeFlight), .run { [weak self, weak player] in
            guard let self else { return }
            self.burst("explosion", landing, Self.grenadeRadius, orange)
            SFXManager.shared.play(.explosion, volume: 0.6)
            guard let player, hypot(player.position.x - landing.x, player.position.y - landing.y) <= Self.grenadeRadius else { return }
            player.takeDamage(hit, source: .explosion, by: origin)
            Haptics.medium()
        }]))
    }

    // MARK: Новые (18.12.2026): прыгун, землерой, щитоносец

    static let leapRadius: CGFloat = 60 * k
    static let leapCrouch: TimeInterval = 0.55
    static let leapFlight: TimeInterval = 0.45
    static let leapReach: CGFloat = 280 * k

    /// Прыгун: приседает 0,55 с (на земле — метка приземления), летит 0,45 с, при приземлении бьёт по
    /// кругу r60 — 18 × рост волны. Точка берётся в начале приседа — из метки можно уйти
    func leap(from leaper: EnemyEntity) {
        guard let world, let player else { return }
        let dx = player.position.x - leaper.position.x, dy = player.position.y - leaper.position.y
        let distance = max(1, hypot(dx, dy))
        let jump = min(distance, Self.leapReach)
        let landing = CGPoint(x: leaper.position.x + dx / distance * jump, y: leaper.position.y + dy / distance * jump)
        leaper.holdStill(for: Self.leapCrouch + Self.leapFlight + 0.25)
        leaper.playAttackAnimation()
        let marker = Telegraph.make(style: leaper.type.def.special?.telegraph, radius: Self.leapRadius, duration: Self.leapCrouch + Self.leapFlight,
                                    color: SKColor(red: 1, green: 0.3, blue: 0.2, alpha: 1))
        marker.position = landing
        marker.zPosition = GameConfig.Z.props + 1
        world.addChild(marker)
        let hit = damage(18, from: leaper)
        let flight = SKAction.move(to: landing, duration: Self.leapFlight)
        flight.timingMode = .easeInEaseOut
        leaper.run(.sequence([
            .wait(forDuration: Self.leapCrouch),
            .group([flight, .run { leaper.sprite.run(.sequence([.scale(by: 1.25, duration: Self.leapFlight / 2),
                                                               .scale(by: 1 / 1.25, duration: Self.leapFlight / 2)])) }]),
            .run { [weak self, weak player, weak leaper] in
                guard let self, let leaper, !leaper.isDead else { return }
                self.burst("shockwave", landing, Self.leapRadius, SKColor(red: 0.75, green: 0.65, blue: 0.5, alpha: 1))
                if let sound = leaper.type.def.special?.sound { SFXManager.shared.play(named: sound, fallback: nil, volume: 0.35) }
                guard let player, hypot(player.position.x - landing.x, player.position.y - landing.y) <= Self.leapRadius else { return }
                player.takeDamage(hit, source: .melee, by: .of(leaper))
                Haptics.medium()
            },
        ]), withKey: "leap")
    }

    static let burrowRadius: CGFloat = 65 * k

    /// Землерой: ушёл — комья земли; вылезает — метка 0,5 с; вылез — удар по кругу r65 (24 × рост волны)
    func burrow(_ digger: EnemyEntity, phase: EnemyEntity.BurrowPhase) {
        guard let world, let player else { return }
        let dirt = SKColor(red: 0.45, green: 0.34, blue: 0.22, alpha: 1)
        switch phase {
        case .down:
            burst("shockwave", digger.position, 40 * Self.k, dirt)
        case .warning:
            let marker = Telegraph.make(style: digger.type.def.special?.telegraph, radius: Self.burrowRadius, duration: 0.5,
                                        color: SKColor(red: 0.85, green: 0.5, blue: 0.2, alpha: 1))
            marker.position = digger.position
            marker.zPosition = GameConfig.Z.props + 1
            world.addChild(marker)
        case .up:
            burst("shockwave", digger.position, Self.burrowRadius, dirt)
            SFXManager.shared.play(.explosion, volume: 0.35)
            guard hypot(player.position.x - digger.position.x, player.position.y - digger.position.y) <= Self.burrowRadius else { return }
            player.takeDamage(damage(24, from: digger), source: .melee, by: .of(digger))
            Haptics.medium()
        }
    }

    /// Пуля в щит: искры с той стороны, откуда стреляли
    func shieldBlock(_ riot: EnemyEntity, from origin: CGPoint) {
        shieldSparks(at: riot.position, radius: riot.type.stats.height * 0.3, from: origin)
    }

    /// Искры щита (щитоносец, капитан ОМОНа) на краю тела со стороны стрелка
    func shieldSparks(at center: CGPoint, radius r: CGFloat, from origin: CGPoint) {
        guard let world else { return }
        let dx = origin.x - center.x, dy = origin.y - center.y
        let d = max(1, hypot(dx, dy))
        let point = CGPoint(x: center.x + dx / d * r, y: center.y + dy / d * r)
        if let spark = VFX.play("hits", anim: "impact", at: point, extent: 30, in: world) {
            spark.color = SKColor(red: 0.8, green: 0.9, blue: 1, alpha: 1)
            spark.colorBlendFactor = 0.6
        }
    }
}

/// Ядовитое облако радиоактивного врага: стелется по земле 5 с, герой внутри отравлен и теряет HP
/// (тики яда — без уворота и брони: из облака уходят). Тот же газ, что у навыка «Ядовитое облако»,
/// но жёлто-зелёный, цвета радиации, — чтобы не путать своё облако с чужим
final class ToxicCloudHazard: SKNode, WorldEffect {
    static let radius: CGFloat = 75 * EnemyType.worldScale
    static let lifetime: TimeInterval = 5
    static let radiationTint = SKColor(red: 0.75, green: 0.95, blue: 0.15, alpha: 1)
    private var remaining: TimeInterval
    private var tickTimer: TimeInterval = 0
    /// Урон за тик (раз в 0,5 с) — от волны, на которой умер враг
    private let tickDamage: Int
    /// Чьё облако — для экрана гибели
    var origin: DamageOrigin?
    let radius: CGFloat

    /// Лужа болотной ведьмы (2.1) — то же облако, но своего радиуса, срока и болотного цвета
    init(tickDamage: Int, radius: CGFloat = ToxicCloudHazard.radius, lifetime: TimeInterval = ToxicCloudHazard.lifetime,
         tint: SKColor = ToxicCloudHazard.radiationTint) {
        self.tickDamage = tickDamage
        self.radius = radius
        remaining = lifetime
        super.init()
        zPosition = GameConfig.Z.enemies - 2  // газ по земле: врагов внутри видно
        let edge = SKShapeNode(circleOfRadius: radius)
        edge.fillColor = tint.withAlphaComponent(VFX.frames("poison_cloud") == nil ? 0.25 : 0.08)
        edge.strokeColor = tint.withAlphaComponent(0.55)
        edge.lineWidth = 1.5
        addChild(edge)
        if let gas = VFX.looping("poison_cloud", extent: radius * 2.3) {
            gas.color = tint
            gas.colorBlendFactor = 0.35
            gas.alpha = 0.75
            addChild(gas)
        }
        setScale(0.4)
        run(.scale(to: 1, duration: 0.35))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func tick(deltaTime dt: TimeInterval,
              targets: [DamageableTarget],
              player: PlayerEntity,
              fireProjectile: (CGPoint, CGFloat, ShotSpec) -> Void) -> Bool {
        remaining -= dt
        guard remaining > 0 else {
            run(.sequence([.fadeOut(withDuration: 0.5), .removeFromParent()]))
            return false
        }
        tickTimer -= dt
        guard tickTimer <= 0 else { return true }
        tickTimer = 0.5
        if hypot(player.position.x - position.x, player.position.y - position.y) <= radius {
            player.statuses.apply(.poison, duration: 2)
            player.takeDoTDamage(tickDamage, by: origin)
        }
        return true
    }
}


/// Лёд ледяного врага (2.1): на месте смерти 6 с лежит скользкая наледь. Урона нет — герой на ней скользит
/// (`MovementComponent.grip`): скорость догоняет джойстик за ~0,4 с, а не сразу, и разворот в толпе запаздывает
final class IceSlickHazard: SKNode, WorldEffect {
    static let radius: CGFloat = 68 * EnemyType.worldScale
    static let lifetime: TimeInterval = 6
    /// Сцепление на льду, 1/с (`MovementComponent.grip`)
    static let grip: CGFloat = 2.5
    private var remaining = IceSlickHazard.lifetime

    override init() {
        super.init()
        zPosition = GameConfig.Z.enemies - 2
        let r = Self.radius
        let ice = SKShapeNode(ellipseOf: CGSize(width: r * 2, height: r * 1.3))
        ice.fillColor = SKColor(red: 0.72, green: 0.9, blue: 1, alpha: 0.42)
        ice.strokeColor = SKColor(red: 0.9, green: 0.97, blue: 1, alpha: 0.8)
        ice.lineWidth = 2
        addChild(ice)
        // Блики и трещины — чтобы читалось как лёд, а не как лужа
        for i in 0..<5 {
            let crack = SKShapeNode(rectOf: CGSize(width: r * CGFloat.random(in: 0.25...0.5), height: 2))
            crack.fillColor = SKColor(white: 1, alpha: 0.7)
            crack.strokeColor = .clear
            crack.position = CGPoint(x: CGFloat.random(in: -0.5...0.5) * r, y: CGFloat.random(in: -0.3...0.3) * r)
            crack.zRotation = CGFloat(i) * 0.7 + .random(in: -0.3...0.3)
            ice.addChild(crack)
        }
        setScale(0.3)
        run(.scale(to: 1, duration: 0.25))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Герой на льду (лёд сплюснут, как и рисунок)
    func holds(_ point: CGPoint) -> Bool {
        let dx = (point.x - position.x) / Self.radius, dy = (point.y - position.y) / (Self.radius * 0.65)
        return remaining > 0 && dx * dx + dy * dy <= 1
    }

    func tick(deltaTime dt: TimeInterval,
              targets: [DamageableTarget],
              player: PlayerEntity,
              fireProjectile: (CGPoint, CGFloat, ShotSpec) -> Void) -> Bool {
        remaining -= dt
        guard remaining > 0 else {
            run(.sequence([.fadeOut(withDuration: 0.5), .removeFromParent()]))
            return false
        }
        return true
    }
}
