import SpriteKit

/// Боссы и мини-боссы: выход, победа, гибель
extension GameScene {
    /// `levels` — на сколько волн сильнее нынешней, `spot` — где именно (мини-карта); иначе — у края экрана
    func spawnBoss(_ type: BossType, levels: Int = 0, at spot: CGPoint? = nil) {
        let rect = cameraVisibleRect().insetBy(dx: -120, dy: -120)
        let boss = BossEntity(type: type, wave: waves.wave + levels, target: player)
        // Сверху по центру, а если там препятствие — другая сторона или угол
        let candidates = [CGPoint(x: rect.midX, y: rect.maxY), CGPoint(x: rect.midX, y: rect.minY),
                          CGPoint(x: rect.minX, y: rect.midY), CGPoint(x: rect.maxX, y: rect.midY),
                          CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)]
        boss.position = candidates.first { !props.isBlocked($0, radius: 90) } ?? candidates[0]
        // С кадрами смерти босс выходит в кадре — встаёт из своих останков (`EnemyEmerge.boss`)
        if EnemyAnimatorComponent.frameSet(boss: "\(type.art)_death") != nil {
            let view = cameraVisibleRect()
            let inside = [CGPoint(x: player.position.x, y: player.position.y + view.height * 0.28),
                          CGPoint(x: player.position.x, y: player.position.y - view.height * 0.28),
                          CGPoint(x: player.position.x + view.width * 0.3, y: player.position.y),
                          CGPoint(x: player.position.x - view.width * 0.3, y: player.position.y)]
            if let spot = inside.first(where: { !props.isBlocked($0, radius: 90) }) { boss.position = spot }
        }
        if let spot { boss.position = spot }
        boss.onDamaged = { [weak self] amount, isCrit, point in
            self?.damageNumbers.show(amount, isCrit: isCrit, at: point)
        }
        boss.onSummon = { [weak self, weak boss] enemyType, count in
            guard let self, let bossNode = boss else { return }
            let style = bossNode.type.def.summonStyle
            if let sound = style.sound { SFXManager.shared.play(named: sound, fallback: nil, volume: style.volume) }
            // Предел живых призванных (`summonStyle.cap`): крыс короля не больше 8 — иначе за долгий бой стая
            // заполнила бы экран; щитоносцев капитана — не больше 4, они «прислуга»: 2 монеты, без вещей
            var room = count
            if let cap = style.cap {
                let pool = bossNode.type.def.summonPool
                room = max(0, cap - self.enemies.filter { pool.contains($0.type) && (!style.minions || $0.isMinion) && !$0.isDead }.count)
            }
            for _ in 0..<min(count, room) {
                let minion = EnemyEntity(type: enemyType, wave: self.waves.wave, target: self.player)
                minion.isMinion = style.minions
                minion.position = CGPoint(x: bossNode.position.x + .random(in: -90...90),
                                          y: bossNode.position.y + .random(in: -90...90))
                // Вылупление (матка откладывает яйцо: кокон набухает и лопается, рой вылезает на 4-м кадре)
                if let birth = style.birthEffect,
                   VFX.play(birth, at: minion.position, extent: enemyType.stats.height * 1.6, in: self.worldNode,
                            z: GameConfig.Z.enemies - 1) != nil {
                    self.worldNode.run(.sequence([.wait(forDuration: 4.0 / 14), .run { [weak self] in self?.register(minion) }]))
                    continue
                }
                self.register(minion)
            }
        }
        boss.onDeath = { [weak self] dead in self?.bossDefeated(dead) }
        boss.onShieldBlock = { [weak self] shielded, origin in
            self?.enemyAttacks?.shieldSparks(at: shielded.position, radius: shielded.bodyRadius, from: origin)
        }
        boss.onWisps = { [weak self] origin, count, damage in
            self?.homingWisps(from: origin, count: count, damage: damage, sound: type.def.sounds["wisps"], by: .boss(type.rawValue))
        }
        boss.onPuddle = { [weak self] point, tick in self?.poisonPuddle(at: point, tickDamage: tick, by: .boss(type.rawValue)) }
        boss.onTeleport = { [weak self] caster in self?.blinkPoint(for: caster) }
        boss.onShoot = { [weak self] origin, damage, speed in
            // Свой снаряд и звук (`shot` в пакете; у боссов первой игры — огненный плазменный заряд и голубой лазер)
            let shot = type.def.shot
            self?.enemyShoot(from: origin, damage: damage, speed: speed,
                             color: SKColor(red: 1, green: 0.35, blue: 0.2, alpha: 1), radius: 11, effect: shot.effect,
                             extent: 110, by: .boss(type.rawValue))
            if let sound = shot.sound { SFXManager.shared.play(named: sound, fallback: nil, volume: shot.volume) }
        }
        boss.onAreaAttack = { [weak self] center, radius, damage, status, color in
            guard let self else { return }
            // Вид удара — в цвет босса и его метки (`area.effect`: у боссов первой игры кровавая, оранжевая, электрическая,
            // кристальная волна); иначе — по статусу
            // (яд — облако, огонь — взрыв, холод — ледяная вспышка). Перекраски — scripts/sprites/recolor_effect.py
            let area = type.def.area
            let effect: String
            switch (area.effect, status?.0) {
            case (let own?, _): effect = own
            case (nil, .poison?): effect = "poison_cloud"
            case (nil, .burn?): effect = "explosion"
            case (nil, .slow?), (nil, .frozen?): effect = "ice_burst"
            default: effect = "shockwave"
            }
            self.burst(effect, at: center, radius: radius, color: color)
            if let sound = area.sound {
                SFXManager.shared.play(named: sound, fallback: .explosion, volume: 0.8)
            } else {
                SFXManager.shared.play(.explosion, volume: 0.7)
            }
            if area.splat {
                VFX.play("splat", at: center, extent: radius * 1.2, in: self.worldNode, z: GameConfig.Z.props + 2)
            }
            // Вибрация по силе: под ударом — сильный гул, рядом — слабее, далеко — нет
            let reach = hypot(self.player.position.x - center.x, self.player.position.y - center.y)
            if reach <= radius * 2 {
                Haptics.rumble(pulses: 3, interval: 0.07, start: reach <= radius ? 1 : 0.45)
            }
            if hypot(self.player.position.x - center.x, self.player.position.y - center.y) <= radius {
                self.player.takeDamage(damage, source: .explosion, by: .boss(type.rawValue))
                if let status { self.player.statuses.apply(status.0, duration: status.1) }
            }
        }
        worldNode.addChild(boss)
        bosses.append(boss)
        #if DEBUG
        // -demoWeakBoss: у босса 1 HP — быстрый прогон цепочки «победа → класс → дальше»
        if ProcessInfo.processInfo.arguments.contains("-demoWeakBoss") { boss.takeDamage(boss.maxHP - 1) }
        #endif
        if let entrance = boss.emerge() {
            playScript(entrance, on: boss, height: type.stats.height)
            // Босс встаёт из останков — земля гудит
            Haptics.rumble(pulses: 4, interval: 0.14, start: 0.7)
        }

        if type.isMini {
            #if DEBUG
            if Self.benchSeconds != nil { print("BENCHMINI spawn t=\(Int(elapsed)) type=\(type.rawValue) hp=\(boss.maxHP)") }
            #endif
            // Мини-босс: полоса над ним (`BossEntity`), предупреждение на 1,5 с, без музыки босса
            hud.showBanner(L("MINI-BOSS: %@", type.title), color: SKColor(red: 1, green: 0.55, blue: 0.2, alpha: 1),
                           duration: 1.5)
            Self.playRoar(GameContent.current.bossRoars, volume: 0.6)
            Haptics.medium()
            presentStory("boss_" + type.rawValue)
            return
        }
        hud.showBoss(name: type.title)
        MusicManager.shared.play(.boss)
        Self.playRoar(GameContent.current.bossRoars)
        Haptics.heavy()
        // Комикс перед первой встречей с боссом (мир на паузе, босс уже на месте)
        presentStory("boss_" + type.rawValue)
    }

    /// Награда за босса: `coins.boss` × Greed, вещи (`ItemGenerator.bossDrops`)
    private func bossDefeated(_ boss: BossEntity) {
        bosses.removeAll { $0 === boss }
        if boss.type.isMini { miniBossDefeated(boss); return }
        #if DEBUG
        if Self.benchSeconds != nil { Self.benchLog("BOSSDEAD t=\(Int(elapsed)) type=\(boss.type.rawValue) taken=\(player.benchTakenDamage) src=\(benchSources)") }
        #endif
        kills += 1
        runBosses += 1
        pendingBosses += 1
        if tracksTelemetry { Telemetry.bossDefeated(boss: boss.type.rawValue, wave: waves.wave) }
        pendingBestiary[Bestiary.Entry.boss(boss.type).id, default: 0] += 1
        if run.goal?.kind == .boss { advanceGoal(by: 1) }
        let before = runCoins
        addCoins(GameRules.current.coins.boss)
        lastBossReward = runCoins - before
        if daily == nil, !ProgressionStore.data.defeatedBosses.contains(boss.type.rawValue) {
            ProgressionStore.data.defeatedBosses.append(boss.type.rawValue)
        }
        hud.showBanner(L("BOSS DEFEATED! +%d", lastBossReward), color: DialogOverlay.gold, duration: 2.5)
        hitStop(0.14)
        slow(.bossDeath)
        SFXManager.shared.play(named: "boss_death_" + boss.type.art, fallback: .bossDeath)
        Haptics.heavy()
        hud.hideBoss()
        MusicManager.shared.play(.game)
        bossDeathEffects(boss)

        // Предметы босса сразу в рюкзак: следом открывается выбор «Armory / дальше»,
        // и лежащие на земле вещи пропали бы при выходе из забега
        if case .boss = daily?.goal { advanceDaily(by: 1) }
        for item in daily == nil ? ItemGenerator.bossDrops(playerClassRaw: playerClass?.rawValue) : [] {
            #if DEBUG
            print("BOSSDROP \(item.templateId) \(item.rarity.rawValue) set=\(item.set.map { $0.name } ?? "-")")
            #endif
            if InventoryStore.add(item) {
                hud.showToast(iconCategory: .items, iconName: item.iconName, text: item.displayName)
            } else {
                addDrop(DropEntity(kind: .item(item), position: CGPoint(
                    x: boss.position.x + .random(in: -70...70), y: boss.position.y + .random(in: -70...70))))
            }
        }
        addDrop(DropEntity(kind: .medkit, position: boss.position))
        // Финал истории — после первой победы над последним боссом пакета: когда отыграет его смерть
        if let last = StoryContent.current?.finaleAfter, boss.type.rawValue == last {
            run(.sequence([.wait(forDuration: 2.2), .run { [weak self] in self?.presentStory("finale") }]))
        }
    }

    /// Мини-босс повержен: `coins.miniBoss` монет (с множителями), сундук с баффом и одна вещь (`drops.items.fromMiniBoss`)
    /// на земле. В бестиарий и счёт убийств — как босс; на цели «убить босса» и рекорд боссов не идёт
    private func miniBossDefeated(_ boss: BossEntity) {
        #if DEBUG
        if Self.benchSeconds != nil { print("BENCHMINI dead t=\(Int(elapsed)) type=\(boss.type.rawValue) hp=\(player.hp)") }
        #endif
        kills += 1
        pendingBestiary[Bestiary.Entry.boss(boss.type).id, default: 0] += 1
        if daily == nil, !ProgressionStore.data.defeatedBosses.contains(boss.type.rawValue) {
            ProgressionStore.data.defeatedBosses.append(boss.type.rawValue)
        }
        let reward = addCoins(GameRules.current.coins.miniBoss)
        hud.showBanner(L("MINI-BOSS DEFEATED! +%d", reward), color: DialogOverlay.gold, duration: 2)
        hitStop(0.08)
        SFXManager.shared.play(named: "boss_death_" + boss.type.art, fallback: .bossDeath, volume: 0.7)
        Haptics.heavy()
        bossDeathEffects(boss)
        addDrop(DropEntity(kind: .buffChest, position: CGPoint(x: boss.position.x + 50, y: boss.position.y)))
        if daily == nil {
            addDrop(DropEntity(kind: .item(ItemGenerator.miniBossDrop()),
                               position: CGPoint(x: boss.position.x - 50, y: boss.position.y)))
        }
    }

    /// Гибель босса: цепочка взрывов по телу, затем большой взрыв, ударная волна и лужа,
    /// всё под тряску экрана. Только из готовых эффектов `VFX`.
    private func bossDeathEffects(_ boss: BossEntity) {
        if let script = boss.deathScript {
            playBossDeath(script, at: boss.position, height: boss.type.stats.height)
            return
        }
        let center = boss.position
        let height = boss.type.stats.height
        var actions: [SKAction] = []
        for i in 0..<6 {
            actions.append(.run { [weak self] in
                guard let self else { return }
                let point = CGPoint(x: center.x + .random(in: -0.35...0.35) * height,
                                    y: center.y + .random(in: -0.3...0.4) * height)
                VFX.play("explosion", at: point, extent: height * .random(in: 0.45...0.7), in: self.worldNode)
                if i % 2 == 0 { SFXManager.shared.play(.explosion, volume: 0.6) }
                self.shake(amplitude: 5, duration: 0.15)
            })
            actions.append(.wait(forDuration: 0.18))
        }
        actions.append(.run { [weak self] in
            guard let self else { return }
            VFX.play("splat", at: CGPoint(x: center.x, y: center.y - height * 0.3), extent: height * 1.6,
                     in: self.worldNode, z: GameConfig.Z.enemies - 1)
            VFX.play("explosion", at: center, extent: height * 1.6, in: self.worldNode)
            VFX.play("shockwave", at: center, extent: height * 2.2, in: self.worldNode)
            SFXManager.shared.play(.explosion, volume: 1)
            self.shake(amplitude: 14, duration: 0.45)
        })
        worldNode.run(.sequence(actions))
    }

    /// Своя смерть босса: эффекты постановки в такт его кадрам смерти (`BossDeathScript`).
    /// Таймеры — на worldNode: под паузой стоят вместе с миром.
    private func playBossDeath(_ script: BossDeathScript, at center: CGPoint, height: CGFloat) {
        for beat in script.beats {
            worldNode.run(.sequence([.wait(forDuration: script.time(ofFrame: beat.frame)), .run { [weak self] in
                self?.playBossDeathEffect(beat.effect, at: center, height: height)
            }]))
        }
    }

    /// Та же постановка, но точка — там, где узел в момент эффекта (появление: позицию могут
    /// поменять сразу после спавна)
    func playScript(_ script: BossDeathScript, on node: SKNode, height: CGFloat) {
        for beat in script.beats {
            worldNode.run(.sequence([.wait(forDuration: script.time(ofFrame: beat.frame)), .run { [weak self, weak node] in
                guard let node else { return }
                self?.playBossDeathEffect(beat.effect, at: node.position, height: height)
            }]))
        }
    }

    private func playBossDeathEffect(_ effect: BossDeathScript.Effect, at center: CGPoint, height: CGFloat) {
        func tinted(_ node: SKSpriteNode?, _ tint: SKColor?) {
            guard let node, let tint else { return }
            node.color = tint
            node.colorBlendFactor = 1
        }
        switch effect {
        case let .vfx(name, anim, dx, dy, size, tint, under, speed, alpha):
            let node = VFX.play(name, anim: anim, at: CGPoint(x: center.x + dx * height, y: center.y + dy * height),
                                extent: size * height, in: worldNode, speed: speed,
                                z: under ? GameConfig.Z.enemies - 1 : nil)
            node?.alpha = alpha
            tinted(node, tint)
        case let .scatter(name, anim, count, spread, size, tint, interval):
            var steps: [SKAction] = []
            for _ in 0..<count {
                steps.append(.run { [weak self] in
                    guard let self else { return }
                    let point = CGPoint(x: center.x + .random(in: -spread...spread) * height * 0.6,
                                        y: center.y + .random(in: -spread...spread) * height * 0.6)
                    tinted(VFX.play(name, anim: anim, at: point, extent: size * height * .random(in: 0.8...1.2),
                                    in: self.worldNode), tint)
                })
                steps.append(.wait(forDuration: interval))
            }
            worldNode.run(.sequence(steps))
        case let .debris(colors, count, spread, pieceSize):
            // Обломки летят дугой: вверх-в стороны, падают на землю у ног босса и гаснут
            let ground = center.y - height * 0.45
            for _ in 0..<count {
                let side = pieceSize * height * .random(in: 0.6...1.4)
                let piece = SKSpriteNode(color: colors.randomElement() ?? .gray,
                                         size: CGSize(width: side, height: side * .random(in: 0.5...1)))
                piece.position = CGPoint(x: center.x + .random(in: -0.15...0.15) * height,
                                         y: center.y + .random(in: -0.1...0.25) * height)
                piece.zPosition = GameConfig.Z.enemies + 2
                piece.zRotation = .random(in: 0...(.pi))
                worldNode.addChild(piece)
                let landX = piece.position.x + .random(in: -spread...spread) * height
                let landY = ground + .random(in: -0.12...0.08) * height
                let up = SKAction.moveTo(y: piece.position.y + .random(in: 0.15...0.4) * height, duration: 0.18)
                up.timingMode = .easeOut
                let down = SKAction.moveTo(y: landY, duration: 0.3)
                down.timingMode = .easeIn
                piece.run(.sequence([
                    .group([.moveTo(x: landX, duration: 0.48), .sequence([up, down]),
                            .rotate(byAngle: .random(in: -6...6), duration: 0.48)]),
                    .wait(forDuration: .random(in: 1.2...2.2)),
                    .fadeOut(withDuration: 0.5),
                    .removeFromParent(),
                ]))
            }
        case let .wisps(color, count, spread, rise, duration):
            for i in 0..<count {
                let wisp = SKSpriteNode(texture: MenuAmbience.dotTexture)
                wisp.color = color
                wisp.colorBlendFactor = 1
                wisp.setScale(height / 16 * .random(in: 0.06...0.14))
                wisp.alpha = 0
                wisp.position = CGPoint(x: center.x + .random(in: -spread...spread) * height * 0.6,
                                        y: center.y + .random(in: -0.4...0.2) * height)
                wisp.zPosition = GameConfig.Z.effects
                worldNode.addChild(wisp)
                let life = duration * .random(in: 0.7...1.1)
                wisp.run(.sequence([
                    .wait(forDuration: Double(i) * duration / Double(count) * 0.5),
                    .group([
                        .moveBy(x: .random(in: -0.15...0.15) * height, y: rise * height * .random(in: 0.7...1.2),
                                duration: life),
                        .sequence([.fadeAlpha(to: 0.85, duration: life * 0.2), .fadeOut(withDuration: life * 0.8)]),
                        .scale(by: 1.6, duration: life),
                    ]),
                    .removeFromParent(),
                ]))
            }
        case let .flash(color, alpha):
            guard !UIAccessibility.isReduceMotionEnabled else { return }
            let flash = SKSpriteNode(color: color, size: CGSize(width: size.width * 3, height: size.height * 3))
            flash.alpha = alpha
            flash.zPosition = GameConfig.Z.effects + 50
            flash.blendMode = .add
            (camera ?? self).addChild(flash)
            flash.run(.sequence([.fadeOut(withDuration: 0.35), .removeFromParent()]))
        case let .shake(amplitude, duration):
            shake(amplitude: amplitude, duration: duration)
        case let .sound(sound, volume):
            SFXManager.shared.play(sound, volume: volume)
        }
    }
}
