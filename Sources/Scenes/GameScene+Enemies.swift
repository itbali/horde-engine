import SpriteKit

/// Враги: регистрация, награда, особые виды, их снаряды
extension GameScene {
    // MARK: Враги и боссы

    func register(_ enemy: EnemyEntity) {
        // Вылупился там, откуда герой ушёл (мини-карта): здесь он держал бы волну вечно
        guard !isElsewhere(enemy.position) else { return }
        if let dungeon {
            enemy.isExtra = true
            enemy.position = dungeon.hold(enemy.position, inset: 40)
        }
        enemy.onDamaged = { [weak self, weak enemy] amount, isCrit, point in
            self?.damageNumbers.show(amount, isCrit: isCrit, at: point)
            // Сильный крит (треть здоровья и больше) — короткая заморозка
            if isCrit, let enemy, amount * 3 >= enemy.maxHP { self?.hitStop(0.035, minor: true) }
        }
        enemy.onShootRequest = { [weak self] spitter in self?.spit(from: spitter) }
        enemy.onScreamRequest = { [weak self] screamer in self?.scream(from: screamer) }
        enemy.onFlameRequest = { [weak self] imp in self?.enemyAttacks?.flame(from: imp) }
        enemy.onLaserRequest = { [weak self] crystal in self?.enemyAttacks?.laser(from: crystal) }
        enemy.onGrenadeRequest = { [weak self] bot in self?.enemyAttacks?.grenade(from: bot) }
        enemy.onLeapRequest = { [weak self] leaper in self?.enemyAttacks?.leap(from: leaper) }
        enemy.onBurrowEvent = { [weak self] digger, phase in self?.enemyAttacks?.burrow(digger, phase: phase) }
        enemy.onShieldBlock = { [weak self] riot, origin in self?.enemyAttacks?.shieldBlock(riot, from: origin) }
        enemy.onRaiseRequest = { [weak self] necromancer in self?.raiseDead(near: necromancer) ?? 0 }
        enemy.onDeath = { [weak self] dead, killedByPlayer in
            guard let self else { return }
            self.enemies.removeAll { $0 === dead }
            // Бонусный (золотой) враг в волне не считается
            if dead.isBonus {
                if killedByPlayer { self.goldenEnemyKilled(dead) }
                return
            }
            if !dead.isExtra { self.waves.registerKill() }
            self.slowOnLastEnemy()
            self.rememberCorpse(dead)
            // Брызги на земле — под трупом, над фоном; труп теперь падает сам, брызги — скромнее
            if let splat = VFX.play("splat", at: dead.position, extent: dead.type.stats.height * 1.1, in: self.worldNode,
                                    z: GameConfig.Z.enemies - 1) {
                splat.alpha = 0.8
            }
            // Пятно остаётся на полу и выцветает — чем жарче бой, тем больше крови
            self.ambience.addStain(at: CGPoint(x: dead.position.x, y: dead.position.y - dead.type.stats.height * 0.3),
                                   extent: dead.type.stats.height * 0.9)
            self.deathEffect(of: dead)
            if killedByPlayer {
                self.kills += 1
                self.countKill(elite: dead.isElite, type: dead.type)
                self.reward(from: dead)
                self.rollKillBlast(at: dead.position)
                if dead.isElite { self.hitStop(0.06) }
            }
        }
        worldNode.addChild(enemy)
        enemies.append(enemy)
        #if DEBUG
        applyDemoStatuses(to: enemy)
        #endif
        if enemy.wantsEmerge {
            playScript(enemy.emerge(), on: enemy, height: enemy.sprite.size.height)
        }
    }

    /// С убитого падает ящик монет (10 / tank 30 / spitter, screamer 20; × Greed при подборе —
    /// на IMG_0313 ящики support/credit_crate лежат на земле, при подборе «+coin»),
    /// иногда аптечка или патроны (`drops.onKill`; зомби-игра: 5% и 10%), и шанс экипировки
    func reward(from enemy: EnemyEntity) {
        let point = enemy.position
        let rules = GameRules.current
        // Призванные и поднятые (2.1) — монеты `coins.minion` и без вещей, половинки делящегося — `coins.split`, иначе фарм
        let base = enemy.isMinion ? rules.coins.minion : enemy.generation > 0 ? rules.coins.split : groundCoins(enemy.type.coinReward)
        let coins = DropEntity(kind: .coin(base * (enemy.isElite ? Difficulty.eliteCoins : 1)), position: point)
        coins.comboMultiplier = CoinMath.comboMultiplier(combo)
        addDrop(coins)
        let roll = Double.random(in: 0..<1)
        let side = CGPoint(x: point.x + .random(in: -24...24), y: point.y + .random(in: -24...24))
        switch rules.drops.onKill(roll: roll) {
        case "medkit": addDrop(DropEntity(kind: .medkit, position: side))
        case "ammo" where ammoDrop?.gives != .nothing: addDrop(DropEntity(kind: .ammoBox, position: side))
        default: break
        }
        if isOwnRun, !enemy.isMinion, enemy.generation == 0, let item = ItemGenerator.enemyDrop(wave: waves.wave, mult: player.field.loot) {
            addDrop(DropEntity(kind: .item(item), position: CGPoint(x: point.x + 20, y: point.y)))
        }
    }

    // MARK: Особые враги

    /// Что вид делает при смерти — блоки `onDeath` пакета: распад на других врагов (танк → 3 стайных),
    /// взрыв (подрывник: 30 урона + замедление), ядовитое облако, деление, наледь
    private func deathEffect(of enemy: EnemyEntity) {
        for effect in enemy.type.def.onDeath {
            switch effect {
            case .spawn(let kindID, let count, let radius):
                guard let kind = EnemyType(rawValue: kindID) else { continue }
                for index in 0..<count {
                    let angle = CGFloat(index) / CGFloat(count) * 2 * .pi
                    let r = radius * .random(in: 0.5...1)
                    let minion = EnemyEntity(type: kind, wave: waves.wave, target: player)
                    minion.position = CGPoint(x: enemy.position.x + cos(angle) * r, y: enemy.position.y + sin(angle) * r)
                    if enemy.isExtra { (minion.isExtra, minion.isMinion) = (true, enemy.isMinion) }
                    register(minion)
                }
            case .blast(let radius, let damage, let status, let effect, let color, let sound):
                if let sound { SFXManager.shared.play(named: sound, fallback: nil, volume: 0.8) }
                // Подрывник: тот же взрыв, что у гранат, перекрашенный в кислотно-зелёный (scripts/sprites/recolor_effect.py)
                burst(effect, at: enemy.position, radius: radius, color: color?.color ?? .orange)
                if hypot(player.position.x - enemy.position.x, player.position.y - enemy.position.y) < radius {
                    player.takeDamage(damage, source: .explosion, by: .of(enemy))
                    if let status { player.statuses.apply(status.kind, duration: status.duration) }
                }
            case .toxicCloud(let baseTick):
                // Ядовитое облако на месте смерти (`ToxicCloudHazard`): урон тика растёт с волной
                let tick = enemyAttacks?.damage(CGFloat(baseTick), from: enemy) ?? baseTick
                let cloud = ToxicCloudHazard(tickDamage: tick)
                cloud.position = enemy.position
                cloud.origin = .of(enemy)
                worldNode.addChild(cloud)
                worldEffects.append(cloud)
            case .split(let sound):
                split(enemy, sound: sound)
            case .iceSlick:
                // Наледь на месте смерти (`IceSlickHazard`): по ней герой скользит
                VFX.play("ice_shatter", at: enemy.position, extent: enemy.sprite.size.height * 1.3, in: worldNode)
                let ice = IceSlickHazard()
                ice.position = CGPoint(x: enemy.position.x, y: enemy.position.y - enemy.sprite.size.height * 0.3)
                worldNode.addChild(ice)
                worldEffects.append(ice)
                iceSlicks.removeAll { $0.parent == nil }
                iceSlicks.append(ice)
                if iceSlicks.count > 6 { iceSlicks.removeFirst().run(.sequence([.fadeOut(withDuration: 0.3), .removeFromParent()])) }
            }
        }
    }

    // MARK: Версия 2.1: делящийся, некромант, ведьма, капитан

    /// Подпись кнопки DEV-панели из id: слова через пробел, заглавными; длиннее 13 знаков — без первых слов
    /// (`factory_machine` → MACHINE), одно длинное слово — обрезано
    static func devLabel(_ raw: String) -> String {
        var words = raw.uppercased().split(separator: "_").map(String.init)
        while words.count > 1, words.joined(separator: " ").count > 13 { words.removeFirst() }
        return String(words.joined(separator: " ").prefix(13))
    }

    /// Случайный рык из списка пакета (`roars`); пустой — тишина
    static func playRoar(_ roars: [String], volume: Float = 1) {
        if let name = roars.randomElement() { SFXManager.shared.play(named: name, fallback: nil, volume: volume) }
    }

    /// Делящийся лопается на двух меньших себя (поколение +1): целый → 2 половинки → по 2 четвертинки.
    /// Разлетаются в стороны от места смерти, по ним сразу можно стрелять
    func split(_ enemy: EnemyEntity, sound: String?) {
        let count = EnemyEntity.Split.children(of: enemy.generation)
        guard count > 0 else { return }
        if let sound { SFXManager.shared.play(named: sound, fallback: nil, volume: 0.35) }
        if let splash = VFX.play("acid", anim: "splash", at: enemy.position, extent: enemy.sprite.size.height * 1.2,
                                 in: worldNode) {
            splash.alpha = 0.9
        }
        let base = CGFloat.random(in: 0..<(.pi))
        for i in 0..<count {
            let child = EnemyEntity(type: enemy.type, wave: waves.wave, target: player, generation: enemy.generation + 1)
            child.isMinion = enemy.isMinion
            child.isExtra = enemy.isExtra
            let angle = base + CGFloat(i) * .pi
            let from = enemy.position
            let to = CGPoint(x: from.x + cos(angle) * 40, y: from.y + sin(angle) * 40)
            child.position = props.isBlocked(to, radius: 20) ? from : to
            child.setScale(0.4)
            child.run(.scale(to: 1, duration: 0.2))
            register(child)
        }
    }

    /// Запомнить тело для некроманта: не поднятых раньше, не призванных, целых делящихся нет (они делятся),
    /// без взрывающихся, крыс, золотых и самих некромантов
    private func rememberCorpse(_ dead: EnemyEntity) {
        guard !dead.isRaised, !dead.isMinion, !dead.isBonus, dead.generation == 0,
              dead.type.def.raisable else { return }
        corpses.removeAll { elapsed - $0.time > 15 }
        corpses.append((dead.type, dead.position, elapsed))
        if corpses.count > 40 { corpses.removeFirst(corpses.count - 40) }
    }

    /// Некромант поднимает до двух свежих тел в 420 pt от себя: встают из останков (`EnemyEmerge`).
    /// Поднятый — второй раз не встаёт, 2 монеты, без вещей; волна ждёт и его
    @discardableResult
    func raiseDead(near necromancer: EnemyEntity) -> Int {
        corpses.removeAll { elapsed - $0.time > 15 }
        let near = corpses.enumerated()
            .filter { hypot($0.element.position.x - necromancer.position.x, $0.element.position.y - necromancer.position.y) < 420 }
            .sorted { $0.element.time > $1.element.time }
            .prefix(2)
        guard !near.isEmpty else { return 0 }
        let indices = Set(near.map(\.offset))
        for (_, corpse) in near {
            let raised = EnemyEntity(type: corpse.type, wave: waves.wave, target: player)
            raised.isRaised = true
            raised.isMinion = true
            raised.wantsEmerge = true
            raised.position = corpse.position
            // Свечение над телом — `special.effect` некроманта с оттенком `special.color`
            if let special = necromancer.type.def.special, let effect = special.effect,
               let glow = VFX.play(effect, anim: "burst", at: corpse.position, extent: 110, in: worldNode) {
                if let tint = special.color?.color {
                    glow.color = tint
                    glow.colorBlendFactor = 0.7
                }
            }
            register(raised)
        }
        corpses = corpses.enumerated().filter { !indices.contains($0.offset) }.map(\.element)
        if let sound = necromancer.type.def.special?.sound { SFXManager.shared.play(named: sound, fallback: nil, volume: 0.45) }
        return near.count
    }

    /// Огоньки ведьмы: летят от неё веером медленнее героя и доворачивают к нему (`enemyShots.homing`), живут 4 с
    func homingWisps(from origin: CGPoint, count: Int, damage: Int, sound: String?, by attacker: DamageOrigin? = nil) {
        let base = atan2(player.position.y - origin.y, player.position.x - origin.x)
        let speed = player.stats.moveSpeed * 0.8
        for i in 0..<count {
            let angle = base + (CGFloat(i) - CGFloat(count - 1) / 2) * 0.9
            let orb = SKShapeNode(circleOfRadius: 8)
            orb.fillColor = SKColor(red: 0.6, green: 1, blue: 0.35, alpha: 1)
            orb.strokeColor = SKColor(red: 0.85, green: 1, blue: 0.7, alpha: 0.8)
            orb.lineWidth = 2
            orb.glowWidth = 4
            orb.position = origin
            orb.zPosition = GameConfig.Z.projectiles
            orb.run(.repeatForever(.sequence([.scale(to: 1.25, duration: 0.15), .scale(to: 0.9, duration: 0.15)])))
            worldNode.addChild(orb)
            enemyShots.append((orb, CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed), 4, damage, nil, 1.6, attacker))
        }
        if let sound { SFXManager.shared.play(named: sound, fallback: nil, volume: 0.35) }
    }

    /// Лужа ведьмы — болотная версия облака радиоактивного (`ToxicCloudHazard`): 7 с, живых не больше 4
    func poisonPuddle(at point: CGPoint, tickDamage: Int, by attacker: DamageOrigin? = nil) {
        let puddle = ToxicCloudHazard(tickDamage: tickDamage, radius: BossEntity.puddleRadius, lifetime: 7,
                                      tint: SKColor(red: 0.35, green: 0.7, blue: 0.2, alpha: 1))
        puddle.position = point
        puddle.origin = attacker
        worldNode.addChild(puddle)
        worldEffects.append(puddle)
        poisonPuddles.removeAll { $0.parent == nil }
        poisonPuddles.append(puddle)
        if poisonPuddles.count > 4 {
            let old = poisonPuddles.removeFirst()
            worldEffects.removeAll { $0 === old }
            old.run(.sequence([.fadeOut(withDuration: 0.3), .removeFromParent()]))
        }
    }

    /// Куда перенестись ведьме: место в кадре в 130–190 pt от героя, не в препятствии и не ближе 150 к ней самой;
    /// из 16 случайных — то, где на линии до героя меньше всего врагов: иначе пули упирались в орду перед ней
    func blinkPoint(for caster: BossEntity) -> CGPoint? {
        let view = cameraVisibleRect().insetBy(dx: 60, dy: 60)
        let hero = player.position
        var best: (point: CGPoint, blockers: Int)?
        for _ in 0..<16 {
            let angle = CGFloat.random(in: 0..<(2 * .pi))
            let r = CGFloat.random(in: 130...190)
            let point = CGPoint(x: hero.x + cos(angle) * r, y: hero.y + sin(angle) * r)
            guard view.contains(point), !props.isBlocked(point, radius: 60),
                  hypot(point.x - caster.position.x, point.y - caster.position.y) > 150 else { continue }
            let blockers = enemies.filter { !$0.isDead && Self.distance($0.position, toSegment: hero, point) < 30 }.count
            if best == nil || blockers < best!.blockers { best = (point, blockers) }
            if blockers == 0 { break }
        }
        return best?.point
    }

    static func distance(_ p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / max(1, dx * dx + dy * dy)))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    /// Spitter: снаряд 420 px/s (×1.32), 15 урона, живёт 5 с; вид — `special.effect` (кислота, иглы…)
    private func spit(from enemy: EnemyEntity) {
        let damage = Int((15 * Difficulty.damageMod(wave: waves.wave) * (enemy.isElite ? Difficulty.eliteDamage : 1)).rounded())
        let special = enemy.type.def.special
        enemyShoot(from: enemy.position, damage: damage, speed: 420 * EnemyType.worldScale,
                   color: special?.color?.color ?? SKColor(red: 0.6, green: 0.85, blue: 0.15, alpha: 1),
                   effect: special?.effect ?? "acid", by: .of(enemy))
    }

    /// Вражеский снаряд; `effect` — покадровый вид (кислота: ряд fly в полёте, splash при попадании)
    func enemyShoot(from origin: CGPoint, damage: Int, speed: CGFloat, color: SKColor, radius: CGFloat = 8,
                            effect: String? = nil, extent: CGFloat? = nil, by attacker: DamageOrigin? = nil) {
        let dx = player.position.x - origin.x, dy = player.position.y - origin.y
        let length = max(0.001, hypot(dx, dy))
        let shot: SKNode
        if let effect, let animated = VFX.looping(effect, anim: "fly", extent: extent ?? radius * 6) {
            animated.zRotation = atan2(dy, dx)
            shot = animated
        } else {
            let circle = SKShapeNode(circleOfRadius: radius)
            circle.fillColor = color
            circle.strokeColor = color.withAlphaComponent(0.5)
            circle.glowWidth = 2
            shot = circle
        }
        shot.position = origin
        shot.zPosition = GameConfig.Z.projectiles
        worldNode.addChild(shot)
        enemyShots.append((shot, CGVector(dx: dx / length * speed, dy: dy / length * speed), 5, damage,
                           effect != nil ? effect : nil, 0, attacker))
    }

    /// Screamer: оглушает игрока на 0.5 с, волна от крика
    private func scream(from enemy: EnemyEntity) {
        burst("shockwave", at: enemy.position, radius: 150 * EnemyType.worldScale, color: SKColor(red: 0.98, green: 0.8, blue: 0.1, alpha: 1))
        player.statuses.apply(.stun, duration: 0.5)
        #if DEBUG
        benchScreams += 1
        #endif
        // Свой крик пакета (`special.sound`: уханье совы) или случайный рык врагов
        if let sound = enemy.type.def.special?.sound {
            SFXManager.shared.play(named: sound, fallback: nil, volume: 0.6)
        } else {
            Self.playRoar(GameContent.current.enemyRoars, volume: 0.6)
        }
    }

    func updateEnemyShots(_ dt: TimeInterval) {
        let hitRadius: CGFloat = 28
        // Сначала все летят, потом попавшие бьют: удар по герою зовёт чужой код (щит, гибель), и всё, что он сделал бы
        // со списком посреди прохода, пропало бы
        var hits: [(node: SKNode, damage: Int, splash: String?, origin: DamageOrigin?)] = []
        enemyShots = enemyShots.compactMap { shot in
            var shot = shot
            shot.life -= dt
            if shot.homing > 0 {
                // Огонёк ведьмы поворачивает к герою не круче `homing` рад/с — от него уходят вбок или рывком
                let want = atan2(player.position.y - shot.node.position.y, player.position.x - shot.node.position.x)
                let now = atan2(shot.velocity.dy, shot.velocity.dx)
                var diff = want - now
                while diff > .pi { diff -= 2 * .pi }
                while diff < -.pi { diff += 2 * .pi }
                let step = shot.homing * CGFloat(dt)
                let angle = now + max(-step, min(step, diff))
                let speed = hypot(shot.velocity.dx, shot.velocity.dy)
                shot.velocity = CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed)
                if shot.life < 0.4 { shot.node.alpha = CGFloat(max(0, shot.life / 0.4)) }
            }
            shot.node.position.x += shot.velocity.dx * CGFloat(dt)
            shot.node.position.y += shot.velocity.dy * CGFloat(dt)
            let dx = player.position.x - shot.node.position.x, dy = player.position.y - shot.node.position.y
            if dx * dx + dy * dy < hitRadius * hitRadius {
                hits.append((shot.node, shot.damage, shot.splash, shot.origin))
                return nil
            }
            if shot.life <= 0 {
                shot.node.removeFromParent()
                return nil
            }
            return shot
        }
        for hit in hits {
            player.takeDamage(hit.damage, source: .projectile, by: hit.origin)
            if let splash = hit.splash { VFX.play(splash, anim: "splash", at: hit.node.position, extent: 70, in: worldNode) }
            hit.node.removeFromParent()
        }
    }
}
