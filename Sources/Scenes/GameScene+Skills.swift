import SpriteKit

/// Навыки, рывок, смена оружия
extension GameScene {
    /// Кнопки навыков: лоадаут из Armory (до трёх в HUD 2.0.1), счётчики — из сохранения
    func installAbilities() {
        let cdr = player.stats.cooldownReduction
        abilitySlots = ProgressionStore.data.skillLoadout.prefix(4).compactMap { id in
            guard let type = AbilityType(rawValue: id) else { return nil }
            return AbilitySlot(type: type, skillId: id, cooldown: Self.abilityCooldown(type, skillId: id, reduction: cdr))
        }
        hud.installAbilities(abilitySlots)
        refreshSkillCounts()
    }

    func refreshSkillCounts() {
        for button in hud.abilityButtons {
            button.setCount(ProgressionStore.skillCount(button.slot.skillId))
        }
    }

    // MARK: Навыки и рывок

    func activate(_ slot: AbilitySlot) {
        guard slot.isReady, player.statuses.canAct else { return }
        // Баррикаде нужно свободное место перед героем — проверка до траты заряда и кулдауна
        var barricadeSpot: (point: CGPoint, angle: CGFloat)?
        if slot.type == .barricade {
            guard let spot = barricadePlacement() else {
                floatText(L("No room!"), at: player.position, color: DialogOverlay.red)
                return
            }
            barricadeSpot = spot
        }
        guard ProgressionStore.consumeSkill(slot.skillId) else {
            floatText(L("No %@!", SkillDef.named(slot.skillId).map { L($0.name) } ?? L("charges")), at: player.position, color: DialogOverlay.red)
            return
        }
        slot.trigger()
        refreshSkillCounts()
        SFXManager.shared.play(.ability, volume: 0.7)
        Haptics.light()

        let k = EnemyType.worldScale
        let aimPoint = nearestTargetPosition(within: 420 * k) ?? player.position
        switch slot.type {
        case .medkit:
            player.heal(50)
            VFX.play("heal", at: .zero, extent: 130, in: player, z: 5)
            floatText(L("+%d HP", 50), at: player.position, color: SKColor(red: 0.4, green: 1, blue: 0.4, alpha: 1))
        case .grenade:
            explosion(at: aimPoint, damage: 60, radius: 200 * k)
        case .cluster_grenade:
            for _ in 0..<5 {
                explosion(at: CGPoint(x: aimPoint.x + .random(in: -100...100), y: aimPoint.y + .random(in: -100...100)),
                          damage: 25, radius: 90 * k)
            }
        case .airstrike:
            // Метка цели во весь радиус удара (`Telegraph`), под ракетой
            let marker = Telegraph.make(style: "airstrike", radius: 300 * k, duration: 1,
                                        color: SKColor(red: 1, green: 0.3, blue: 0.2, alpha: 1))
            marker.position = aimPoint
            marker.zPosition = GameConfig.Z.props + 1
            worldNode.addChild(marker)
            // Ракета падает сверху на метку за ту же секунду
            if let missile = VFX.looping("missile", extent: 280) {
                missile.position = CGPoint(x: aimPoint.x, y: aimPoint.y + 900)
                missile.zPosition = GameConfig.Z.effects + 1
                missile.setScale(0.8)
                worldNode.addChild(missile)
                let fall = SKAction.move(to: aimPoint, duration: 1)
                fall.timingMode = .easeIn
                missile.run(.sequence([.group([fall, .scale(to: 1.1, duration: 1)]), .removeFromParent()]))
            }
            worldNode.run(.sequence([.wait(forDuration: 1), .run { [weak self] in
                self?.explosion(at: aimPoint, damage: 300, radius: 300 * k)
            }]))
        case .emp:
            forEachTarget(within: 220 * k, of: player.position) { $0.receiveStatus(.stun, duration: 3) }
            burst("emp", at: player.position, radius: 220 * k, color: SKColor(red: 0.5, green: 0.8, blue: 1, alpha: 1))
        case .freeze:
            forEachTarget(within: 250 * k, of: player.position) { $0.receiveStatus(.frozen, duration: 5) }
            burst("ice_burst", at: player.position, radius: 250 * k, color: SKColor(red: 0.6, green: 0.9, blue: 1, alpha: 1))
        case .ground_slam:
            // Прокачка навыка класса (`ClassSkillUpgrade`): радиус, оглушение, урон; специализации (`SkillMod`)
            let slam = ClassSkillUpgrade.slam(ClassSkillUpgrade.level("ground_slam"))
            let mod = ClassSpecs.skillMod(playerClass)
            let radius = 200 * k * slam.radius * (1 + mod.slamRadius)
            let damage = Int((CGFloat(slam.damage) * (1 + mod.slamDamage)).rounded())
            groundSlam(radius: radius, damage: damage, stun: slam.stun, mod: mod)
            // Авангард: второй удар через 0,6 с, чуть меньше
            if mod.slamAftershock {
                worldNode.run(.sequence([.wait(forDuration: 0.6), .run { [weak self] in
                    self?.groundSlam(radius: radius * 0.8, damage: damage, stun: slam.stun * 0.5, mod: mod)
                }]))
            }
            if mod.slamReload { player.weapon.instantReload() }
            if mod.slamFrenzy > 0 { player.adrenalineRemaining = max(player.adrenalineRemaining, mod.slamFrenzy) }
            if mod.slamGuard > 0 { player.guardRemaining = max(player.guardRemaining, mod.slamGuard) }
        case .turret:
            let turret = TurretEffect(durationMult: player.stats.minionDurationMult)
            turret.position = player.position
            worldNode.addChild(turret)
            worldEffects.append(turret)
        case .trap_mine:
            let upgrade = ClassSkillUpgrade.mine(ClassSkillUpgrade.level("trap_mine"))
            let mod = ClassSpecs.skillMod(playerClass)
            let mine = MineEffect(damage: upgrade.damage * (1 + mod.mineDamage), radius: upgrade.radius,
                                  rearm: mod.mineRearm, freeze: mod.mineFreeze, cluster: mod.mineCluster)
            mine.position = player.position
            worldNode.addChild(mine)
            worldEffects.append(mine)
        case .barricade:
            guard let spot = barricadeSpot else { break }
            // Новая заменяет прежнюю: стоит одна, иначе босс за стеной из баррикад застрял бы до конца волны
            BarricadeEffect.active.forEach { $0.crumble() }
            let mod = ClassSpecs.skillMod(playerClass)
            let wall = BarricadeEffect(wave: waves.wave, classMult: playerClass?.def.barricadeMult ?? 1, angle: spot.angle,
                                       durability: ClassSkillUpgrade.barricade(ClassSkillUpgrade.level("barricade"))
                                           * (1 + mod.wallDurability),
                                       mod: mod)
            wall.position = spot.point
            worldNode.addChild(wall)
            worldEffects.append(wall)
            BarricadeEffect.active.append(wall)
        case .poison_cloud:
            let upgrade = ClassSkillUpgrade.cloud(ClassSkillUpgrade.level("poison_cloud"))
            let mod = ClassSpecs.skillMod(playerClass)
            let cloud = PoisonCloudEffect(radius: upgrade.radius, duration: upgrade.duration, mod: mod)
            // Чумной: облако идёт за героем — ставится сразу на него
            cloud.position = mod.cloudFollow ? player.position : aimPoint
            worldNode.addChild(cloud)
            worldEffects.append(cloud)
        case .stimulation_vial:
            player.adrenalineRemaining = max(player.adrenalineRemaining, playerClass?.def.stimSeconds ?? 8)
            // Укол: красная вспышка на герое
            if let burst = VFX.play("hits", anim: "impact", at: .zero, extent: 90, in: player, z: 5) {
                burst.color = SKColor(red: 1, green: 0.15, blue: 0.1, alpha: 1)
                burst.colorBlendFactor = 0.7
            }
        case .battle_shout:
            player.shoutRemaining = max(player.shoutRemaining, 10)
            // Клич: золотая ударная волна от героя
            VFX.play("shockwave", at: player.position, extent: 170, in: worldNode)
        case .dash:
            dash()
        }
    }

    /// Удар оземь вокруг героя. Палач добивает обычных врагов ниже доли здоровья, Стрелок делает задетых уязвимыми
    private func groundSlam(radius: CGFloat, damage: Int, stun: TimeInterval, mod: SkillMod) {
        guard state == .playing else { return }
        Self.slam(allTargets, at: player.position, radius: radius, damage: damage, stun: stun, mod: mod)
        burst("shockwave", at: player.position, radius: radius, color: SKColor(red: 0.9, green: 0.7, blue: 0.4, alpha: 1))
    }

    /// Удар по целям в радиусе (отдельно от сцены — для теста)
    static func slam(_ targets: [DamageableTarget], at center: CGPoint, radius: CGFloat, damage: Int,
                     stun: TimeInterval, mod: SkillMod) {
        for target in targets where !target.isDeadTarget {
            let dx = target.targetPosition.x - center.x, dy = target.targetPosition.y - center.y
            guard dx * dx + dy * dy <= radius * radius else { continue }
            if mod.slamExecute > 0, let enemy = target as? EnemyEntity, !enemy.isDead,
               CGFloat(enemy.hp) < CGFloat(enemy.maxHP) * mod.slamExecute {
                enemy.receiveDamage(enemy.hp, isCrit: true)
                continue
            }
            target.receiveDamage(damage, isCrit: false)
            target.receiveStatus(.stun, duration: stun)
            if mod.slamExpose > 0 { target.expose(mod.slamExpose, for: 5) }
        }
    }

    /// Рывок 2.0.1: 100 px (×1.32) в сторону движения, КД по Endurance и экипировке,
    /// короткая неуязвимость («Dash makes you invulnerable for a short time»)
    func dash(towards aim: CGVector? = nil) {
        guard state == .playing, dashCooldownRemaining <= 0, player.statuses.canAct else { return }
        var direction = aim ?? joystick.velocity
        if direction == .zero { direction = CGVector(dx: player.sprite.xScale < 0 ? -1 : 1, dy: 0) }
        let length = max(0.001, hypot(direction.dx, direction.dy))
        let distance = player.stats.dashDistance
        let from = player.position
        // Путь проверяется шагами: рывок кончается перед препятствием, а не внутри него (раньше герой
        // мог оказаться в стене, куда враги не доставали) и не проскакивает сквозь тонкие стены
        let ux = direction.dx / length, uy = direction.dy / length
        let radius = GameConfig.playerHeight * GameConfig.playerBodyAspect * 0.4
        var reached: CGFloat = 0
        var travelled: CGFloat = 6
        while travelled <= distance {
            let p = CGPoint(x: from.x + ux * travelled, y: from.y + uy * travelled)
            guard NavField.isFree(p, radius: radius, world: physicsWorld) else { break }
            reached = travelled
            travelled += 6
        }
        if reached < distance, distance - reached < 6,
           NavField.isFree(CGPoint(x: from.x + ux * distance, y: from.y + uy * distance), radius: radius, world: physicsWorld) {
            reached = distance
        }
        player.position = CGPoint(x: from.x + ux * reached, y: from.y + uy * reached)
        player.invulnerableRemaining = PlayerStats.dashInvulnerability
        dashCooldownRemaining = player.stats.dashCooldown
        dashStrike(from: from, to: player.position)
        // Усиление «Мина при рывке»: на месте старта остаётся мина
        if player.stats.dashMine {
            let mine = MineEffect()
            mine.position = from
            worldNode.addChild(mine)
            worldEffects.append(mine)
        }
        Haptics.light()

        // След рывка: три голубых силуэта по пути и пыль на старте
        let to = player.position
        for i in 0..<3 {
            let t = CGFloat(i) / 3
            let trail = SKSpriteNode(texture: player.sprite.texture)
            trail.size = player.sprite.size
            trail.xScale = player.sprite.xScale
            trail.anchorPoint = player.sprite.anchorPoint
            trail.position = CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t + player.sprite.position.y)
            trail.color = SKColor(red: 0.4, green: 0.85, blue: 1, alpha: 1)
            trail.colorBlendFactor = 0.8
            trail.alpha = 0.25 + 0.15 * CGFloat(i)
            trail.zPosition = GameConfig.Z.player - 1
            worldNode.addChild(trail)
            trail.run(.sequence([.wait(forDuration: 0.03 * Double(i)), .fadeOut(withDuration: 0.3), .removeFromParent()]))
        }
        if let dust = VFX.play("shockwave", at: CGPoint(x: from.x, y: from.y - GameConfig.playerHeight * 0.45),
                               extent: 60, in: worldNode, speed: 1.5) {
            dust.alpha = 0.7
            dust.yScale = 0.5
        }
    }

    /// Место стенки-баррикады: центр в 80 px TS от героя к ближайшему врагу (нет врага — куда ведёт джойстик
    /// или смотрит герой), три ящика поперёк. Где-то занято стеной — пробует повернуть на ±20° и ±40°;
    /// нигде нет места — nil
    private func barricadePlacement() -> (point: CGPoint, angle: CGFloat)? {
        let k = EnemyType.worldScale
        var angle: CGFloat = player.isFacingLeft ? .pi : 0
        if let target = nearestTargetPosition(within: 420 * k),
           hypot(target.x - player.position.x, target.y - player.position.y) > 1 {
            angle = atan2(target.y - player.position.y, target.x - player.position.x)
        } else if hypot(joystick.velocity.dx, joystick.velocity.dy) > 0.1 {
            angle = atan2(joystick.velocity.dy, joystick.velocity.dx)
        }
        for turn: CGFloat in [0, 0.35, -0.35, 0.7, -0.7] {
            let a = angle + turn
            let spot = CGPoint(x: player.position.x + cos(a) * BarricadeEffect.distance,
                               y: player.position.y + sin(a) * BarricadeEffect.distance)
            let boxes = BarricadeEffect.segmentOffsets(angle: a).map { CGPoint(x: spot.x + $0.x, y: spot.y + $0.y) }
            if boxes.allSatisfy({ NavField.isFree($0, radius: 30, world: physicsWorld) && !props.isBlocked($0, radius: 26) }) {
                return (spot, a)
            }
        }
        return nil
    }

    private func nearestTargetPosition(within range: CGFloat) -> CGPoint? {
        var best: CGPoint?
        var bestDistSq = range * range
        for target in allTargets where !target.isDeadTarget {
            let dx = target.targetPosition.x - player.position.x
            let dy = target.targetPosition.y - player.position.y
            let distSq = dx * dx + dy * dy
            if distSq < bestDistSq {
                bestDistSq = distSq
                best = target.targetPosition
            }
        }
        return best
    }

    /// Смена ствола: `index` — конкретная ячейка, nil — следующий по кругу (тап по полосе патронов).
    /// Можно и посреди перезарядки: убранный ствол перезарядится, когда его снова достанут.
    func switchWeapon(to index: Int? = nil) {
        guard weaponLoadout.count > 1, elapsed - lastWeaponSwitch >= 0.3 else { return }
        let next = index ?? (weaponIndex + 1) % weaponLoadout.count
        guard next != weaponIndex, weaponLoadout.indices.contains(next) else { return }
        lastWeaponSwitch = elapsed
        weaponIndex = next
        let weapon = weaponLoadout[weaponIndex]
        player.weapon.equip(weapon)
        hud.setCurrentWeaponSlot(weaponIndex)
        hud.showToast(iconCategory: .weapons, iconName: weapon.iconName, text: weapon.title)
        Haptics.light()
    }
}
