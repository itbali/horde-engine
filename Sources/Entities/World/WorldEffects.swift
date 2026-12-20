import SpriteKit

/// Долгоживущие боевые объекты в мире (турель, мина, ядовитое облако).
/// Сцена тикает их каждый кадр; false — объект отработал, убрать.
protocol WorldEffect: SKNode {
    func tick(deltaTime dt: TimeInterval,
              targets: [DamageableTarget],
              player: PlayerEntity,
              fireProjectile: (CGPoint, CGFloat, ShotSpec) -> Void) -> Bool
}

/// Турель инженера: стоит на месте, стреляет по ближайшей цели.
final class TurretEffect: SKNode, WorldEffect {
    /// 2.0.1/TS: r280, 6 урона каждые 350 мс, живёт 20 с × minionDuration
    private var lifetime: TimeInterval
    private var fireTimer: TimeInterval = 0
    private let fireInterval: TimeInterval = 0.35
    private let range: CGFloat = 280 * EnemyType.worldScale
    private let baseDamage = 6

    init(durationMult: CGFloat = 1) {
        lifetime = 20 * TimeInterval(durationMult)
        super.init()
        zPosition = GameConfig.Z.player
        // В мире турель — своя иконка из assets/abilities (профиль, стволы вправо):
        // падает с отскоком, разворачивается к цели, дёргается от отдачи, мигает огоньком
        sprite.size = CGSize(width: 52, height: 52)
        addChild(sprite)
        light.fillColor = SKColor(red: 1, green: 0.2, blue: 0.15, alpha: 1)
        light.strokeColor = .clear
        light.position = CGPoint(x: -6, y: -4)
        light.zPosition = 1
        sprite.addChild(light)
        light.run(.repeatForever(.sequence([.fadeAlpha(to: 0.2, duration: 0.4), .fadeAlpha(to: 1, duration: 0.4)])))
        sprite.position = CGPoint(x: 0, y: 60)
        sprite.alpha = 0
        let drop = SKAction.move(to: .zero, duration: 0.22)
        drop.timingMode = .easeIn
        sprite.run(.sequence([
            .group([drop, .fadeIn(withDuration: 0.12)]),
            .scaleX(to: 1.15, y: 0.85, duration: 0.06), .scale(to: 1, duration: 0.1),
        ]))
    }

    private let sprite = SKSpriteNode(texture: AssetStore.texture(.abilities, "turret"))
    private let light = SKShapeNode(circleOfRadius: 2.5)
    /// Дуло относительно центра (стволы смотрят вправо на иконке)
    private let barrelTip = CGPoint(x: 24, y: 5)

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func tick(deltaTime dt: TimeInterval,
              targets: [DamageableTarget],
              player: PlayerEntity,
              fireProjectile: (CGPoint, CGFloat, ShotSpec) -> Void) -> Bool {
        lifetime -= dt
        guard lifetime > 0 else {
            shutDown()
            return false
        }

        fireTimer -= dt
        guard fireTimer <= 0 else { return true }

        var best: DamageableTarget?
        var bestDistSq = range * range
        for target in targets where !target.isDeadTarget {
            let dx = target.targetPosition.x - position.x
            let dy = target.targetPosition.y - position.y
            let distSq = dx * dx + dy * dy
            if distSq < bestDistSq {
                bestDistSq = distSq
                best = target
            }
        }
        guard let best else { return true }

        fireTimer = fireInterval
        let angle = atan2(best.targetPosition.y - position.y, best.targetPosition.x - position.x)
        // Разворот к цели и отдача; пуля и вспышка — из стволов
        let left = cos(angle) < 0
        sprite.xScale = left ? -abs(sprite.xScale) : abs(sprite.xScale)
        let tip = CGPoint(x: position.x + barrelTip.x * (left ? -1 : 1), y: position.y + barrelTip.y)
        sprite.removeAction(forKey: "recoil")
        sprite.position = CGPoint(x: left ? 3 : -3, y: 0)
        sprite.run(.move(to: .zero, duration: 0.08), withKey: "recoil")
        if let parent { VFX.play("hits", anim: "muzzle", at: tip, extent: 26, in: parent, rotation: angle) }
        // Урон турели: база × (1 + minionDamage); крит — по шансу и урону крита игрока
        let isCrit = CGFloat.random(in: 0..<1) < player.stats.critChance
        let raw = CGFloat(baseDamage) * (1 + player.stats.minionDamage) * (isCrit ? 1 + player.stats.critDamage : 1)
        let spec = ShotSpec(damage: max(1, Int(raw.rounded())), speed: 900, range: range, pierce: 0, aoeRadius: 0,
                            color: SKColor(red: 0.4, green: 0.85, blue: 1, alpha: 1),
                            isCrit: isCrit, status: nil, bonusFrozenChance: 0)
        fireProjectile(tip, angle, spec)
        SFXManager.shared.play(.shotLight, volume: 0.35)
        ejectCasing(left: left)
        return true
    }

    /// Гильза: вылетает из короба назад-вверх, падает у основания, блестит и гаснет
    private func ejectCasing(left: Bool) {
        guard let parent else { return }
        let casing = SKSpriteNode(color: SKColor(red: 0.95, green: 0.75, blue: 0.3, alpha: 1),
                                  size: CGSize(width: 4, height: 2))
        let back: CGFloat = left ? 1 : -1
        casing.position = CGPoint(x: position.x + back * 4, y: position.y + 6)
        casing.zPosition = zPosition + 1
        casing.zRotation = .random(in: 0...(.pi))
        parent.addChild(casing)
        let up = SKAction.moveBy(x: 0, y: .random(in: 10...18), duration: 0.12)
        up.timingMode = .easeOut
        let down = SKAction.moveBy(x: 0, y: -.random(in: 22...30), duration: 0.2)
        down.timingMode = .easeIn
        casing.run(.sequence([
            .group([.moveBy(x: back * .random(in: 12...22), y: 0, duration: 0.32), .sequence([up, down]),
                    .rotate(byAngle: .random(in: 8...14) * back, duration: 0.32)]),
            .wait(forDuration: 0.6),
            .fadeOut(withDuration: 0.4),
            .removeFromParent(),
        ]))
    }

    /// Конец работы: огонёк гаснет, из корпуса бьют искры, турель оседает и тает
    private func shutDown() {
        light.removeAllActions()
        light.alpha = 0
        if let parent {
            VFX.play("tesla_bolt", anim: "impact", at: CGPoint(x: position.x, y: position.y + 8), extent: 30, in: parent)
        }
        sprite.removeAllActions()
        sprite.run(.sequence([
            .moveBy(x: 2, y: 0, duration: 0.04), .moveBy(x: -4, y: 0, duration: 0.06), .moveBy(x: 2, y: 0, duration: 0.04),
            .group([.scaleX(to: sprite.xScale * 1.05, y: 0.8, duration: 0.25), .moveBy(x: 0, y: -5, duration: 0.25)]),
        ]))
        run(.sequence([.wait(forDuration: 0.3), .fadeOut(withDuration: 0.35), .removeFromParent()]))
    }
}

/// Мина: взрывается, когда цель подходит вплотную.
final class MineEffect: SKNode, WorldEffect {
    private var lifetime: TimeInterval = 30
    private let triggerRadius: CGFloat = 50 * EnemyType.worldScale
    private let blastRadius: CGFloat
    private let baseDamage: CGFloat
    /// Специализации инженера (`SkillMod`): сколько раз ещё взвестись, заморозка задетых, малые взрывы вокруг
    private var rearmsLeft: Int
    private let freeze: TimeInterval
    private let cluster: Int
    /// Перезавод после взрыва, с (огонёк не горит, мина не срабатывает)
    private var armDelay: TimeInterval = 0
    /// Малые взрывы «Разгонщика»: где и через сколько
    private var pendingBlasts: [(point: CGPoint, delay: TimeInterval)] = []
    private var spent = false
    private let body: SKSpriteNode

    /// `damage`, `radius` — множители прокачки навыка (`ClassSkillUpgrade.mine`) и специализации
    init(damage: CGFloat = 1, radius: CGFloat = 1, rearm: Int = 0, freeze: TimeInterval = 0, cluster: Int = 0) {
        baseDamage = 150 * damage
        blastRadius = 180 * EnemyType.worldScale * radius
        rearmsLeft = rearm
        self.freeze = freeze
        self.cluster = cluster
        body = SKSpriteNode(texture: AssetStore.texture(.abilities, "landmine"))
        super.init()
        zPosition = GameConfig.Z.props
        let sprite = body
        sprite.size = CGSize(width: 36, height: 36)
        addChild(sprite)
        // Красный огонёк: мигает, а когда цель рядом — чаще (см. tick)
        light.fillColor = SKColor(red: 1, green: 0.15, blue: 0.1, alpha: 1)
        light.strokeColor = .clear
        light.glowWidth = 2
        light.zPosition = 1
        addChild(light)
        blink(interval: 0.5)
        sprite.setScale(1.4)
        sprite.alpha = 0
        sprite.run(.group([.scale(to: 1, duration: 0.15), .fadeIn(withDuration: 0.15)]))
        // Встала на землю: облачко пыли по кругу
        let dust = SKShapeNode(circleOfRadius: 14)
        dust.strokeColor = SKColor(red: 0.75, green: 0.68, blue: 0.55, alpha: 0.7)
        dust.lineWidth = 3
        dust.fillColor = .clear
        dust.zPosition = -1
        dust.setScale(0.6)
        dust.alpha = 0
        addChild(dust)
        dust.run(.sequence([.wait(forDuration: 0.13), .fadeIn(withDuration: 0.01),
                            .group([.scale(to: 1.6, duration: 0.35), .fadeOut(withDuration: 0.35)]),
                            .removeFromParent()]))
    }

    private let light = SKShapeNode(circleOfRadius: 3)
    private var alarmed = false

    private func blink(interval: TimeInterval) {
        light.removeAction(forKey: "blink")
        light.run(.repeatForever(.sequence([.fadeAlpha(to: 1, duration: 0.03), .wait(forDuration: interval * 0.3),
                                            .fadeAlpha(to: 0.15, duration: 0.05), .wait(forDuration: interval * 0.7)])),
                  withKey: "blink")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func tick(deltaTime dt: TimeInterval,
              targets: [DamageableTarget],
              player: PlayerEntity,
              fireProjectile: (CGPoint, CGFloat, ShotSpec) -> Void) -> Bool {
        // Малые взрывы после главного: мина уже отработала, ждём их
        if !pendingBlasts.isEmpty {
            for i in pendingBlasts.indices { pendingBlasts[i].delay -= dt }
            for blast in pendingBlasts where blast.delay <= 0 {
                detonate(at: blast.point, radius: blastRadius * 0.45, damageScale: 0.4, targets: targets, player: player)
            }
            pendingBlasts.removeAll { $0.delay <= 0 }
        }
        if spent {
            guard pendingBlasts.isEmpty else { return true }
            removeFromParent()
            return false
        }
        lifetime -= dt
        guard lifetime > 0 else {
            removeFromParent()
            return false
        }
        if armDelay > 0 {
            armDelay -= dt
            if armDelay <= 0 {
                body.run(.fadeAlpha(to: 1, duration: 0.15))
                light.isHidden = false
                blink(interval: 0.5)
            }
            return true
        }

        let triggered = targets.contains { target in
            guard !target.isDeadTarget else { return false }
            let dx = target.targetPosition.x - position.x
            let dy = target.targetPosition.y - position.y
            return dx * dx + dy * dy <= triggerRadius * triggerRadius
        }
        guard triggered else {
            // Цель в радиусе взрыва — огонёк мигает тревожно часто
            let near = targets.contains { target in
                guard !target.isDeadTarget else { return false }
                let dx = target.targetPosition.x - position.x, dy = target.targetPosition.y - position.y
                return dx * dx + dy * dy <= blastRadius * blastRadius
            }
            if near != alarmed {
                alarmed = near
                blink(interval: near ? 0.15 : 0.5)
            }
            return true
        }

        detonate(at: position, radius: blastRadius, damageScale: 1, targets: targets, player: player)
        // Разгонщик: ещё малые взрывы по кругу, один за другим
        for i in 0..<cluster {
            let angle = CGFloat(i) / CGFloat(max(1, cluster)) * 2 * .pi + .random(in: 0..<0.6)
            let point = CGPoint(x: position.x + cos(angle) * blastRadius * 0.7, y: position.y + sin(angle) * blastRadius * 0.7)
            pendingBlasts.append((point, 0.2 + 0.12 * TimeInterval(i)))
        }
        // Механик, Минёр: мина взводится снова через 1,5 с
        if rearmsLeft > 0 {
            rearmsLeft -= 1
            armDelay = 1.5
            alarmed = false
            light.removeAction(forKey: "blink")
            light.isHidden = true
            body.alpha = 0.45
            return true
        }
        spent = true
        body.isHidden = true
        light.isHidden = true
        if pendingBlasts.isEmpty {
            removeFromParent()
            return false
        }
        return true
    }

    private func detonate(at point: CGPoint, radius: CGFloat, damageScale: CGFloat, targets: [DamageableTarget],
                          player: PlayerEntity) {
        let damage = max(1, Int((baseDamage * damageScale * (1 + player.stats.minionDamage)).rounded()))
        for target in targets where !target.isDeadTarget {
            let dx = target.targetPosition.x - point.x
            let dy = target.targetPosition.y - point.y
            if dx * dx + dy * dy <= radius * radius {
                target.receiveDamage(damage, isCrit: false)
                // Минёр: задетые замерзают
                if freeze > 0 { target.receiveStatus(.frozen, duration: freeze) }
            }
        }

        SFXManager.shared.play(.explosion, volume: damageScale < 1 ? 0.5 : 0.9)
        if let parent, VFX.play("explosion", at: point, extent: radius * 2.4, in: parent) == nil {
            let flash = SKShapeNode(circleOfRadius: radius)
            flash.fillColor = SKColor(red: 1, green: 0.6, blue: 0.15, alpha: 0.55)
            flash.strokeColor = .clear
            flash.zPosition = GameConfig.Z.effects
            flash.position = point
            parent.addChild(flash)
            flash.run(.sequence([.group([.scale(to: 1.5, duration: 0.2), .fadeOut(withDuration: 0.2)]), .removeFromParent()]))
        }
        if freeze > 0, let parent {
            VFX.play("ice_burst", at: point, extent: radius * 1.6, in: parent)
        }
    }
}

/// Ядовитое облако экспериментатора: травит всех внутри.
final class PoisonCloudEffect: SKNode, WorldEffect {
    private var lifetime: TimeInterval
    private var applyTimer: TimeInterval = 0
    private let radius: CGFloat
    /// Специализации экспериментатора (`SkillMod`): замедление, лечение, облако за героем, уязвимость, ярость, стойкость
    private let mod: SkillMod
    private var healCarry: CGFloat = 0

    /// `radius` — множитель, `duration` — секунды (прокачка навыка, `ClassSkillUpgrade.cloud`)
    init(radius: CGFloat = 1, duration: TimeInterval = 15, mod: SkillMod = SkillMod()) {
        self.radius = 180 * EnemyType.worldScale * radius
        lifetime = duration
        self.mod = mod
        super.init()
        zPosition = GameConfig.Z.enemies - 2  // газ стелется по земле: врагов внутри видно
        // Клубящийся газ; граница зоны — тонкий круг, чтобы радиус читался
        // self.radius: параметр `radius` — множитель прокачки (с ним круг и газ выходили размером в 1 pt)
        let cloud = SKShapeNode(circleOfRadius: self.radius)
        cloud.fillColor = SKColor(red: 0.4, green: 0.85, blue: 0.25, alpha: VFX.frames("poison_cloud") == nil ? 0.25 : 0.06)
        cloud.strokeColor = SKColor(red: 0.4, green: 0.85, blue: 0.25, alpha: 0.6)
        addChild(cloud)
        if let gas = VFX.looping("poison_cloud", extent: self.radius * 2.3) {
            gas.zPosition = 0
            gas.alpha = 0.6
            addChild(gas)
        } else {
            let icon = SKSpriteNode(texture: AssetStore.texture(.abilities, "poison_cloud"))
            icon.size = CGSize(width: 40, height: 40)
            icon.alpha = 0.7
            addChild(icon)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func tick(deltaTime dt: TimeInterval,
              targets: [DamageableTarget],
              player: PlayerEntity,
              fireProjectile: (CGPoint, CGFloat, ShotSpec) -> Void) -> Bool {
        lifetime -= dt
        guard lifetime > 0 else {
            run(.sequence([.fadeOut(withDuration: 0.4), .removeFromParent()]))
            return false
        }

        // Чумной: облако плывёт за героем (чуть отстаёт, 260 pt/с)
        if mod.cloudFollow {
            let dx = player.position.x - position.x, dy = player.position.y - position.y
            let d = hypot(dx, dy), step = min(d, 260 * CGFloat(dt))
            if d > 1 { position = CGPoint(x: position.x + dx / d * step, y: position.y + dy / d * step) }
        }
        // Герой в своём облаке: лечение (Мутант), ярость (Адреналин), стойкость (Симбиот)
        let px = player.position.x - position.x, py = player.position.y - position.y
        if px * px + py * py <= radius * radius {
            if mod.cloudHeal > 0 {
                healCarry += CGFloat(player.maxHP) * mod.cloudHeal * CGFloat(dt)
                if healCarry >= 1 {
                    player.heal(Int(healCarry))
                    healCarry -= CGFloat(Int(healCarry))
                }
            }
            if mod.cloudFrenzy { player.adrenalineRemaining = max(player.adrenalineRemaining, 0.3) }
            if mod.cloudGuard { player.guardRemaining = max(player.guardRemaining, 0.3) }
        }

        applyTimer -= dt
        guard applyTimer <= 0 else { return true }
        applyTimer = 0.5

        for target in targets where !target.isDeadTarget {
            let dx = target.targetPosition.x - position.x
            let dy = target.targetPosition.y - position.y
            if dx * dx + dy * dy <= radius * radius {
                target.receiveStatus(.poison, duration: 3.0)
                // Токсиколог: замедляет; Алхимик: уязвимость, пока внутри
                if mod.cloudSlow { target.receiveStatus(.slow, duration: 1.0) }
                if mod.cloudExpose > 0 { target.expose(mod.cloudExpose, for: 0.6) }
            }
        }
        return true
    }
}
