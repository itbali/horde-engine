import SpriteKit

/// Оружие игрока: автоприцел в ближайшую цель, стрельба, магазин, перезарядка.
/// Все множители (скиллы, экипировка, баффы) читаются из PlayerEntity.
final class WeaponComponent: Component {
    weak var entity: Entity?

    private(set) var type: WeaponType
    private(set) var ammo: Int
    private(set) var isReloading = false

    private var fireTimer: TimeInterval = 0
    /// Номер выстрела в очереди (burst_rifle); после перезарядки и смены ствола очередь с начала
    private var burstIndex = 0
    private var reloadTimer: TimeInterval = 0
    /// Полная длительность текущей перезарядки (для полоски в HUD)
    private var reloadDuration: TimeInterval = 1

    /// Доля пройденной перезарядки 0…1 (оранжевая полоска под патронами в HUD 2.0.1)
    var reloadProgress: CGFloat {
        guard isReloading else { return 0 }
        return CGFloat(max(0, min(1, 1 - reloadTimer / reloadDuration)))
    }

    /// Живые цели для автоприцела — враги и боссы (ставит сцена)
    var targetProvider: () -> [DamageableTarget] = { [] }
    /// Запасные цели — ящики: по ним стреляем, только когда в радиусе нет ни одного врага
    var fallbackTargetProvider: () -> [DamageableTarget] = { [] }
    /// Запуск снаряда через пул сцены (позиция, угол, спека)
    var fireProjectile: (CGPoint, CGFloat, ShotSpec) -> Void = { _, _, _ in }

    private var player: PlayerEntity? { entity as? PlayerEntity }

    /// Эффективный размер магазина с учётом deep_pockets и модов
    var effectiveMagazine: Int {
        let mult = player?.stats.magazineMult ?? 1
        return max(1, Int((CGFloat(type.stats.magazine) * mult).rounded()))
    }

    init(type: WeaponType) {
        self.type = type
        self.ammo = type.stats.magazine
    }

    /// Патроны в магазинах неактивных стволов лоадаута (в 2.0.1 у каждого свой магазин)
    private var storedAmmo: [WeaponType: Int] = [:]

    /// Смена ствола из лоадаута: магазин прежнего запоминается
    func equip(_ newType: WeaponType) {
        guard newType != type else { return }
        storedAmmo[type] = isReloading ? 0 : ammo
        type = newType
        ammo = min(storedAmmo[newType] ?? Int.max, effectiveMagazine)
        isReloading = false
        fireTimer = 0
        burstIndex = 0
        // Ствол убрали пустым или посреди перезарядки — достали и сразу перезаряжаем,
        // а не ждём следующей цели
        if ammo <= 0 { startReload() }
    }

    private func startReload() {
        isReloading = true
        burstIndex = 0
        reloadTimer = type.stats.reload / TimeInterval(player?.stats.reloadMult ?? 1)
        reloadDuration = max(0.01, reloadTimer)
        // Перезарядка не должна оставлять накопленный долг выстрелов
        fireTimer = max(fireTimer, 0)
        SFXManager.shared.play(.reload, volume: 0.8)
    }

    /// Мгновенная перезарядка (ammo_box)
    func instantReload() {
        ammo = effectiveMagazine
        isReloading = false
    }

    func update(deltaTime dt: TimeInterval) {
        let stats = type.stats
        let player = player

        if isReloading {
            // На перезарядке герой продолжает смотреть на цель, а не разворачивается по ходу бега
            if let entity, let player, let target = pickTarget(from: entity.position, range: type.stats.range * player.stats.rangeMult) {
                player.weaponHold.keepAim(angle: atan2(target.targetPosition.y - entity.position.y,
                                                       target.targetPosition.x - entity.position.x), holdFor: 0.3)
            }
            reloadTimer -= dt
            if reloadTimer <= 0 {
                isReloading = false
                ammo = effectiveMagazine
            }
            return
        }

        // Оглушённый / замороженный игрок не стреляет (крик врага, удар оземь механики shooter_slam);
        // таймер при этом стоит, чтобы после оглушения не было очереди «долга»
        if let player, !player.statuses.canAct { return }
        fireTimer -= dt
        guard fireTimer <= 0, let entity else { return }

        let range = stats.range * (player?.stats.rangeMult ?? 1)
        guard let target = pickTarget(from: entity.position, range: range)
                ?? nearest(fallbackTargetProvider(), from: entity.position, range: range) else {
            // Простой без цели не копит «долг» выстрелов на очередь потом
            fireTimer = 0
            return
        }

        // Перелёт таймера переносим на следующий выстрел и разрешаем
        // несколько выстрелов за кадр. Раньше fireTimer = interval отбрасывал
        // остаток, и темп округлялся вверх до целых кадров: миниган стрелял
        // на 25% медленнее заявленного, огнемёт — на 20%, а «Шквальный огонь»
        // у скорострельных стволов почти ничего не давал.
        let interval = stats.fireInterval / TimeInterval(player?.effectiveFireRateMult ?? 1)
        var shots = 0
        // Ствол в руках поворачивается к цели и дёргается от отдачи — раз на очередь, не на каждую пулю;
        // оружие ближнего боя — взмах дугой
        let aimAngle = atan2(target.targetPosition.y - entity.position.y, target.targetPosition.x - entity.position.x)
        if let melee = type.def.melee {
            // Нарисованный замах героя (кадры рубки), иначе взмах оружием в руках
            if player?.playAttack(weapon: type, angle: aimAngle, duration: min(0.42, max(0.24, interval * 0.8))) != true {
                player?.weaponHold.swing(angle: aimAngle, arc: min(360, melee.arc * (player?.extras.arcMult ?? 1)), duration: min(0.2, interval * 0.6),
                                         holdFor: max(0.45, interval + 0.25))
            }
        } else {
            player?.weaponHold.fire(angle: aimAngle, holdFor: max(0.45, interval + 0.25))
        }
        while fireTimer <= 0, ammo > 0, shots < 8 {
            fire(from: entity.position, at: target.targetPosition, stats: stats)
            // Очередь (burst_rifle): внутри очереди пауза 0.4 интервала, после последнего — добор до
            // того же среднего темпа (3 выстрела за 3 интервала)
            let burst = type.burst
            if burst > 1 {
                burstIndex = (burstIndex + 1) % burst
                fireTimer += burstIndex == 0 ? interval * (CGFloat(burst) - 0.4 * CGFloat(burst - 1)) : interval * 0.4
            } else {
                fireTimer += interval
            }
            // Бафф «Infinite ammo»: магазин не тратится; оружие ближнего боя магазина не имеет вовсе
            if player?.has(.infiniteAmmo) != true, type.def.melee == nil { ammo -= 1 }
            shots += 1
        }
        // Звук выстрела 2.0.1 — один на все стволы; у оружия ближнего боя свой звук взмаха (в `strike`)
        if shots > 0, type.def.melee == nil { SFXManager.shared.playShot() }

        if ammo <= 0 { startReload() }
    }

    /// Текущая цель: держим её, пока жива и в радиусе и пока новая ближайшая не ближе заметно
    /// (×0.8 по расстоянию). Иначе при толпе с двух сторон ближайший менялся каждый выстрел,
    /// и героя с оружием разворачивало туда-сюда.
    private(set) weak var currentTarget: DamageableTarget?

    /// Ближайшая цель без «липкости» (для ящиков: враги в радиусе всегда важнее)
    private func nearest(_ targets: [DamageableTarget], from origin: CGPoint, range: CGFloat) -> DamageableTarget? {
        var best: DamageableTarget?
        var bestDist = range * range
        for target in targets where !target.isDeadTarget {
            let dx = target.targetPosition.x - origin.x, dy = target.targetPosition.y - origin.y
            let d = dx * dx + dy * dy
            if d < bestDist { bestDist = d; best = target }
        }
        return best
    }

    func pickTarget(from origin: CGPoint, range: CGFloat) -> DamageableTarget? {
        guard let nearest = nearestTarget(from: origin, range: range) else {
            currentTarget = nil
            return nil
        }
        if let current = currentTarget, current !== nearest, !current.isDeadTarget {
            let d = hypot(current.targetPosition.x - origin.x, current.targetPosition.y - origin.y)
            // «Держать цель» (настройка AIM): прежняя, пока жива и в радиусе
            if MetaStore.aimLock, d <= range { return current }
            // «Слабейшая»: держим прежнюю, пока новая не слабее
            if MetaStore.aimPriority == .weakest, d <= range, nearest.aimHP >= current.aimHP { return current }
            let n = hypot(nearest.targetPosition.x - origin.x, nearest.targetPosition.y - origin.y)
            // «Сначала мини-боссы»: сравнение с тем же весом, что и выбор цели (2.1) — иначе враги вплотную
            // держал прицел, пока не умрёт, и мини-босс поодаль его не перехватывал
            let weighted = MetaStore.aimPriority == .bosses
            let nw = weighted ? nearest.aimWeight : 1, dw = weighted ? current.aimWeight : 1
            if MetaStore.aimPriority != .weakest, d <= range, n * nw > d * dw * 0.8 { return current }
        }
        currentTarget = nearest
        return nearest
    }

    /// Цель в радиусе по настройке автоприцела (`MetaStore.aimPriority`):
    /// - «сначала мини-боссы» (по умолчанию): расстояние до мини-босса (`aimWeight`) вдвое меньше — мини-босс в паре
    ///   шагов важнее врагов рядом, иначе посреди орды в него почти не стреляли (замер 18.12.2026: ~1 HP/с на любой волне);
    /// - «ближайшая»: просто ближайшая, как в 2.0.1;
    /// - «слабейшая»: меньше всего здоровья, при равенстве — ближе.
    func nearestTarget(from origin: CGPoint, range: CGFloat) -> DamageableTarget? {
        let priority = MetaStore.aimPriority
        var best: DamageableTarget?
        var bestScore = CGFloat.infinity
        var bestHP = Int.max
        for target in targetProvider() where !target.isDeadTarget {
            let dx = target.targetPosition.x - origin.x
            let dy = target.targetPosition.y - origin.y
            let distSq = dx * dx + dy * dy
            guard distSq < range * range else { continue }
            switch priority {
            case .weakest:
                let hp = target.aimHP
                if hp < bestHP || (hp == bestHP && distSq < bestScore) {
                    bestHP = hp
                    bestScore = distSq
                    best = target
                }
            case .bosses, .nearest:
                let weight = priority == .bosses ? target.aimWeight : 1
                let score = distSq * weight * weight
                if score < bestScore {
                    bestScore = score
                    best = target
                }
            }
        }
        return best
    }

    private func fire(from origin: CGPoint, at targetPoint: CGPoint, stats: WeaponType.Stats) {
        let baseAngle = atan2(targetPoint.y - origin.y, targetPoint.x - origin.x)
        if let melee = type.def.melee {
            strike(from: origin, angle: baseAngle, melee: melee, stats: stats)
            return
        }
        let halfSpread = stats.spread * .pi / 180 / 2
        // Снаряды вылетают из дула ствола в руках, а не из центра героя
        var muzzle = origin
        if let hold = player?.weaponHold, hold.hasWeapon {
            let tip = hold.muzzlePoint(angle: baseAngle)
            muzzle = CGPoint(x: origin.x + tip.x, y: origin.y + tip.y)
        }

        for _ in 0..<stats.pellets {
            let angle = baseAngle + (halfSpread > 0 ? .random(in: -halfSpread...halfSpread) : 0)
            fireProjectile(muzzle, angle, makeSpec(stats: stats))
        }
    }

    /// Удар ближнего боя: все живые цели (и ящики) в дуге `melee.arc` перед героем на дальности оружия.
    /// Попадание — как у пули: щит спереди держит, статусы и заморозка с тем же шансом, урон в «Вампиризм»
    @discardableResult
    func strike(from origin: CGPoint, angle: CGFloat, melee: WeaponDef.Melee, stats: WeaponType.Stats) -> Int {
        let spec = makeSpec(stats: stats)
        // «Широкий замах» (`arcMult` усилений) — не больше полного круга
        let half = min(360, melee.arc * (player?.extras.arcMult ?? 1)) * .pi / 360
        var struck = 0
        let targets = targetProvider() + fallbackTargetProvider()
        // Цепь (`extraChain`) — одна на взмах, от ближайшего задетого врага
        var hit = Set<ObjectIdentifier>()
        var nearest: (target: DamageableTarget, distance: CGFloat)?
        for target in targets where !target.isDeadTarget {
            let dx = target.targetPosition.x - origin.x, dy = target.targetPosition.y - origin.y
            let distance = hypot(dx, dy)
            guard distance <= spec.range + target.bodyRadius else { continue }
            var diff = atan2(dy, dx) - angle
            while diff > .pi { diff -= 2 * .pi }
            while diff < -.pi { diff += 2 * .pi }
            // Вплотную (цель накрывает героя) попадает при любом угле
            guard abs(diff) <= half || distance < target.bodyRadius else { continue }
            let amount = spec.extras.damage(spec.damage, to: target)
            target.receiveShot(amount, isCrit: spec.isCrit, from: origin)
            if !(target is CrateNode) { ProjectileEntity.onDamageDealt?(amount) }
            if let status = spec.status, Double.random(in: 0..<1) < status.chance {
                target.receiveStatus(status.kind, duration: status.duration)
            }
            if spec.bonusFrozenChance > 0, Double.random(in: 0..<1) < spec.bonusFrozenChance {
                target.receiveStatus(.frozen, duration: 1.0)
            }
            spec.extras.inflict(on: target)
            if let world = entity?.parent {
                if !melee.chips.isEmpty {
                    VFX.chips(at: target.targetPosition, away: atan2(dy, dx), colors: melee.chips,
                              count: melee.chipCount * (spec.isCrit ? 2 : 1), in: world)
                }
                VFX.play("hits", anim: "impact", at: target.targetPosition, extent: spec.isCrit ? 54 : 38, in: world,
                         rotation: atan2(dy, dx) + .pi)
            }
            struck += 1
            hit.insert(ObjectIdentifier(target))
            if !(target is CrateNode), distance < nearest?.distance ?? .infinity { nearest = (target, distance) }
        }
        if spec.chain > 0, let first = nearest?.target {
            ProjectileEntity.chain(spec, from: first, struck: hit, targets: targets, in: entity?.parent)
        }
        if let world = entity?.parent {
            Self.drawSwing(at: origin, angle: angle, reach: spec.range, half: half, size: spec.range * melee.swing, spec: spec, in: world)
        }
        SFXManager.shared.play(named: type.shotSound, fallback: nil, volume: 0.6)
        return struck
    }

    /// Взмах: кадры эффекта оружия (`look.effect`), иначе шлейф — серп цвета оружия пробегает дугу
    /// от края к краю (по часовой), толще всего посередине; каждый кусок вспыхивает и тает чуть позже
    /// предыдущего, поэтому за лезвием тянется хвост
    private static func drawSwing(at origin: CGPoint, angle: CGFloat, reach: CGFloat, half: CGFloat, size: CGFloat, spec: ShotSpec,
                                  in parent: SKNode) {
        let mid = CGPoint(x: origin.x + cos(angle) * reach * 0.55, y: origin.y + sin(angle) * reach * 0.55)
        if let look = spec.look,
           VFX.play(look.effect, anim: look.fly, at: mid, extent: size, in: parent, rotation: angle) != nil { return }
        let trail = SKNode()
        trail.position = origin
        trail.zPosition = GameConfig.Z.effects
        parent.addChild(trail)
        let steps = 8
        let step = 0.014
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        spec.color.getRed(&r, green: &g, blue: &b, alpha: &a)
        let edge = SKColor(red: r + (1 - r) * 0.55, green: g + (1 - g) * 0.55, blue: b + (1 - b) * 0.55, alpha: 1)
        for i in 0..<steps {
            let t0 = CGFloat(i) / CGFloat(steps), t1 = CGFloat(i + 1) / CGFloat(steps)
            let a0 = angle + half - 2 * half * t0, a1 = angle + half - 2 * half * t1
            let thick = reach * (0.06 + (spec.isCrit ? 0.26 : 0.2) * sin(.pi * (t0 + t1) / 2))
            let path = CGMutablePath()
            path.addArc(center: .zero, radius: reach, startAngle: a0, endAngle: a1, clockwise: true)
            path.addArc(center: .zero, radius: reach - thick, startAngle: a1, endAngle: a0, clockwise: false)
            path.closeSubpath()
            let piece = SKShapeNode(path: path)
            piece.fillColor = i == steps - 1 ? .white : edge
            piece.strokeColor = .clear
            piece.alpha = 0
            trail.addChild(piece)
            piece.run(.sequence([
                .wait(forDuration: step * Double(i)),
                .fadeAlpha(to: spec.isCrit ? 0.95 : 0.8, duration: 0.02),
                .fadeOut(withDuration: 0.16),
            ]))
        }
        trail.run(.sequence([.wait(forDuration: step * Double(steps) + 0.2), .removeFromParent()]))
    }

    /// Обычный (не критический) удар героя этим оружием целиком, со всеми дробинами: от него считаются взрывы убитых и
    /// реакции сочетаний (`damageShare`)
    var strikeDamage: CGFloat {
        CGFloat(type.stats.damage * type.stats.pellets) * (player?.effectiveDamageMult ?? 1) * masteryMult
    }

    /// Урон в секунду с учётом перезарядки, без критов: от него считается сила спутника
    var sustainedDPS: CGFloat {
        let interval = CGFloat(type.stats.fireInterval) / max(0.01, player?.effectiveFireRateMult ?? 1)
        guard type.def.melee == nil else { return strikeDamage / max(0.01, interval) }
        let magazine = CGFloat(effectiveMagazine)
        let cycle = magazine * interval + CGFloat(type.stats.reload) / max(0.01, player?.stats.reloadMult ?? 1)
        return strikeDamage * magazine / max(0.01, cycle)
    }

    /// Убийства оружием, из которых считается мастерство; nil — из сохранения игрока
    var masteryKills: [String: Int]?

    /// Мастерство ствола (у эволюции — исходного)
    private var masteryMult: CGFloat {
        let kills = (masteryKills ?? ProgressionStore.data.weaponKills)[type.baseID] ?? 0
        return 1 + CGFloat(WeaponMastery.damageBonus(level: WeaponMastery.level(kills: kills)))
    }

    /// Снаряд с учётом всех множителей игрока и броска крита
    private func makeSpec(stats: WeaponType.Stats) -> ShotSpec {
        let damageMult = player?.effectiveDamageMult ?? 1
        let critChance = player?.stats.critChance ?? 0
        let isCrit = critChance > 0 && CGFloat.random(in: 0..<1) < critChance
        let critMult = 1 + (player?.stats.critDamage ?? 0.5)
        // Мастерство ствола: +2% урона за уровень (`WeaponMastery`)
        let mastery = masteryMult
        let damage = max(1, Int((CGFloat(stats.damage) * damageMult * mastery * (isCrit ? critMult : 1)).rounded()))

        return ShotSpec(
            damage: max(1, damage),
            speed: stats.projectileSpeed * (player?.stats.projSpeedMult ?? 1),
            range: stats.range * (player?.stats.rangeMult ?? 1),
            pierce: stats.pierce + (player?.stats.extraPierce ?? 0),
            aoeRadius: stats.aoeRadius,
            color: stats.color,
            isCrit: isCrit,
            status: type.statusEffect.map {
                (kind: $0.kind, chance: $0.chance,
                 duration: $0.duration * TimeInterval(player?.stats.statusDurationMult ?? 1))
            },
            bonusFrozenChance: type.bonusFrozenChance,
            look: type.projectileLook,
            chain: type.chain + (player?.stats.extraChain ?? 0),
            extras: player.flatMap { $0.extras.changesHits ? HitExtras(combat: $0.extras, durationMult: $0.stats.statusDurationMult) : nil }
        )
    }
}
