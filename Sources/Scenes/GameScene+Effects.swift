import SpriteKit

/// Удары по площади, упавшие деревья, тряска экрана
extension GameScene {
    /// Накал боя → слои музыки
    func updateMusic(_ dt: TimeInterval) {
        guard MusicManager.shared.hasLayers else { return }
        MusicManager.shared.update(target: battleIntensity, deltaTime: dt)
    }

    var battleIntensity: Double {
        let rules = GameRules.current.music
        let radius = CGFloat(rules?.radius ?? 700)
        let hero = player.position
        var near = 0, elite = bosses.contains { $0.type.isMini }
        for enemy in enemies where !enemy.isDead {
            let dx = enemy.position.x - hero.x, dy = enemy.position.y - hero.y
            guard dx * dx + dy * dy < radius * radius else { continue }
            near += 1
            if enemy.isElite { elite = true }
        }
        return MusicMood.intensity(near: near, crowd: rules?.crowd ?? 14, elite: elite, boss: bosses.contains { !$0.type.isMini },
                                   health: Double(player.hp) / Double(max(1, player.maxHP)), resting: waves.phase == .breakTime)
    }

    // MARK: Замедление (`rules.json` → `slowMotion`)

    /// Замедлить время мира. Выключено в настройках, при «Уменьшении движения» и в замерах
    func slow(_ moment: SlowMotion.Moment) {
        guard let rules = GameRules.current.slowMotion, MetaStore.slowMotion, !UIAccessibility.isReduceMotionEnabled else { return }
        #if DEBUG
        if Bench.bot != nil || Self.benchSeconds != nil || BalanceSweep.isRunning { return }
        #endif
        switch moment {
        case .lastEnemy: if let m = rules.lastEnemy { slowMotion.start(scale: m.scale, seconds: m.seconds) }
        case .bossDeath: if let m = rules.bossDeath { slowMotion.start(scale: m.scale, seconds: m.seconds) }
        case .nearDeath: if let m = rules.nearDeath { slowMotion.start(scale: m.scale, seconds: m.seconds) }
        }
    }

    /// Последний враг волны убит — волна закроется
    func slowOnLastEnemy() {
        guard dungeon == nil, waves.phase == .spawning, waves.spawned >= waves.total, bosses.isEmpty, !waves.isBossWave,
              !enemies.contains(where: { !$0.isBonus && !$0.isDead }) else { return }
        slow(.lastEnemy)
    }

    /// Здоровье упало к краю: мир на миг замедляется — успеть отскочить
    func slowNearDeath() {
        guard let rule = GameRules.current.slowMotion?.nearDeath else { return }
        guard player.hp > 0, Double(player.hp) < Double(player.maxHP) * rule.below else { nearDeathArmed = true; return }
        guard nearDeathArmed, elapsed - lastNearDeath >= rule.everySeconds else { return }
        nearDeathArmed = false
        lastNearDeath = elapsed
        slow(.nearDeath)
    }

    /// Тряска экрана: сдвигаем мир, камера при этом остаётся на герое
    /// Срубленное дерево легло (`crush` у препятствия биома): все враги под стволом получают урон, экран дрожит
    func treeFell(from: CGPoint, to: CGPoint, halfWidth: CGFloat, damage: Int) {
        let dx = to.x - from.x, dy = to.y - from.y
        let lengthSq = max(1, dx * dx + dy * dy)
        let targets: [DamageableTarget] = enemies + bosses
        let damage = Int((CGFloat(damage) * player.extras.crushMult).rounded())
        var crushed = 0
        for target in targets where !target.isDeadTarget {
            let p = target.targetPosition
            let t = max(0, min(1, ((p.x - from.x) * dx + (p.y - from.y) * dy) / lengthSq))
            let near = CGPoint(x: from.x + dx * t, y: from.y + dy * t)
            guard hypot(p.x - near.x, p.y - near.y) <= halfWidth + target.bodyRadius else { continue }
            target.receiveDamage(damage, isCrit: true)
            crushed += 1
        }
        shake(amplitude: crushed > 0 ? 7 : 4, duration: 0.25)
        // Свой звук пакета (`sfx/tree_fall`), иначе глухой удар взрыва потише
        SFXManager.shared.play(named: "tree_fall", fallback: .explosion, volume: 0.6)
        floatText(L("TIMBER!"), at: CGPoint(x: (from.x + to.x) / 2, y: from.y + 40), color: DialogOverlay.gold)
        // Придавило двоих и больше — премия монетами, растёт с числом зверей: 2 → 30, 3 → 90, 4 → 180
        if crushed >= 2 {
            let coins = addCoins(Self.crushBonus(crushed))
            floatText(L("Crushed ×%d · +%d coins", crushed, coins),
                      at: CGPoint(x: (from.x + to.x) / 2, y: from.y - 16), color: DialogOverlay.gold)
        }
    }

    /// Премия за придавленных деревом (до множителей жадности и престижа)
    static func crushBonus(_ crushed: Int) -> Int { crushed < 2 ? 0 : 15 * crushed * (crushed - 1) }

    func shake(amplitude: CGFloat, duration: TimeInterval) {
        guard !UIAccessibility.isReduceMotionEnabled, MetaStore.isOn(.screenShake) else { return }
        worldNode.removeAction(forKey: "shake")
        let steps = max(2, Int(duration / 0.04))
        var moves: [SKAction] = []
        for i in 0..<steps {
            let fade = amplitude * CGFloat(steps - i) / CGFloat(steps)
            moves.append(.move(to: CGPoint(x: .random(in: -fade...fade), y: .random(in: -fade...fade)), duration: 0.04))
        }
        moves.append(.move(to: .zero, duration: 0.04))
        worldNode.run(.sequence(moves), withKey: "shake")
    }

    func forEachTarget(within radius: CGFloat, of point: CGPoint, _ action: (DamageableTarget) -> Void) {
        for target in allTargets where !target.isDeadTarget {
            let dx = target.targetPosition.x - point.x
            let dy = target.targetPosition.y - point.y
            if dx * dx + dy * dy <= radius * radius { action(target) }
        }
    }

    /// Покадровый эффект удара по площади (`VFX`) и тонкое кольцо его радиуса;
    /// без кадров эффекта — прежнее кольцо с заливкой
    func burst(_ effect: String, at point: CGPoint, radius: CGFloat, color: SKColor) {
        guard VFX.play(effect, at: point, extent: radius * 2.3, in: worldNode) != nil else {
            ring(at: point, radius: radius, color: color)
            return
        }
        let edge = SKShapeNode(circleOfRadius: radius)
        edge.strokeColor = color.withAlphaComponent(0.7)
        edge.lineWidth = 2
        edge.fillColor = .clear
        edge.position = point
        edge.zPosition = GameConfig.Z.effects - 1
        edge.setScale(0.3)
        worldNode.addChild(edge)
        edge.run(.sequence([.group([.scale(to: 1, duration: 0.25), .fadeOut(withDuration: 0.4)]), .removeFromParent()]))
    }

    func ring(at point: CGPoint, radius: CGFloat, color: SKColor) {
        let ring = SKShapeNode(circleOfRadius: radius)
        ring.strokeColor = color
        ring.lineWidth = 4
        ring.fillColor = color.withAlphaComponent(0.15)
        ring.position = point
        ring.zPosition = GameConfig.Z.effects
        ring.setScale(0.3)
        worldNode.addChild(ring)
        ring.run(.sequence([.group([.scale(to: 1, duration: 0.25), .fadeOut(withDuration: 0.35)]), .removeFromParent()]))
    }

    /// АоЕ-взрыв фиксированного урона (гранаты 2.0.1 не растут от Ballistics)
    func explosion(at point: CGPoint, damage: Int, radius: CGFloat) {
        SFXManager.shared.play(.explosion, volume: 0.9)
        forEachTarget(within: radius, of: point) { $0.receiveDamage(damage, isCrit: false) }
        for crate in breakables where hypot(crate.targetPosition.x - point.x, crate.targetPosition.y - point.y) <= radius {
            crate.receiveDamage(damage, isCrit: false)
        }

        if VFX.play("explosion", at: point, extent: radius * 2.4, in: worldNode) != nil { return }
        let flash = SKShapeNode(circleOfRadius: radius)
        flash.fillColor = SKColor(red: 1, green: 0.65, blue: 0.2, alpha: 0.5)
        flash.strokeColor = SKColor(red: 1, green: 0.8, blue: 0.3, alpha: 0.9)
        flash.zPosition = GameConfig.Z.effects
        flash.position = point
        flash.setScale(0.5)
        worldNode.addChild(flash)
        flash.run(.sequence([.group([.scale(to: 1, duration: 0.2), .fadeOut(withDuration: 0.25)]), .removeFromParent()]))
    }
}
