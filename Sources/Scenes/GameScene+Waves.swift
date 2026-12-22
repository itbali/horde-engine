import SpriteKit

/// Волны, карты и случайные события волны
extension GameScene {
    // MARK: Волны

    func waveStarted(_ wave: Int) {
        // Волну сменила отладка, пока герой в мини-карте
        leaveDungeon(quiet: true)
        // Задание дня и забег недели на достигнутую волну не влияют
        if isOwnRun { ProgressionStore.reachWave(wave) }
        if tracksTelemetry { Telemetry.waveStart(wave: wave, classID: playerClass?.rawValue, daily: daily != nil, weekly: weekly != nil) }
        prewarm.schedule(wave: wave)
        let newMap = switchBiome(to: Self.biome(wave: wave, daily: daily))
        hud.showBanner(L("Wave %d", wave), duration: 1.5)
        // Название карты — при входе в неё (если пакет его задал)
        if newMap, let title = biome.title {
            hud.showBanner(L(title), color: DialogOverlay.gold, duration: 2)
        }
        if run.goal?.kind == .reachWave { advanceGoal(by: 0, setTo: wave) }
        updateField()
        startWaveEvents(wave)
        saveRun()
    }

    /// Карта волны: задание дня — на своей карте до конца; полигон — на выбранной (`Sandbox.map`)
    static func biome(wave: Int, daily: DailyChallenge?) -> Biome {
        if let daily { return Biome.forDaily(daily.goal) }
        #if DEBUG
        if Sandbox.isActive, let map = Sandbox.map { return map }
        #endif
        return Biome.forWave(wave)
    }

    /// Ловушки декора (`Biome.Item.hazard`): раз в 0,25 с, пока герой стоит на луже, статус продлевается
    func checkHazard(_ dt: TimeInterval) {
        guard state == .playing else { return }
        hazardTimer -= dt
        guard hazardTimer <= 0 else { return }
        hazardTimer = 0.25
        if let hazard = props.hazard(at: player.position) {
            player.statuses.apply(hazard.kind, duration: hazard.duration)
        }
    }

    /// Другая карта на месте: фон, препятствия (новая раскладка не ставит их на героя), туман и частицы
    @discardableResult
    func switchBiome(to newBiome: Biome) -> Bool {
        guard dungeon == nil, newBiome.name != biome.name else { return false }
        biome = newBiome
        waves.enemyWeights = newBiome.enemies ?? [:]
        background.setBiome(newBiome.name)
        props.removeAll()
        props = PropsManager(biome: newBiome, worldNode: worldNode, clearPoint: player.position)
        wire(props)
        ambience.apply(biome: newBiome.name)
        return true
    }

    /// Разбитый ящик даёт добычу, упавшее дерево давит врагов
    func wire(_ props: PropsManager) {
        props.onCrateBroken = { [weak self] point in self?.crateLoot(at: point) }
        props.onTreeFell = { [weak self] from, to, half, damage in self?.treeFell(from: from, to: to, halfWidth: half, damage: damage) }
    }

    // MARK: События волны

    /// На волне — что-то одно: встреча из пакета (`encounters.json`) или событие движка
    func startWaveEvents(_ wave: Int) {
        if !maybeStartEncounter(wave) { maybeStartEvent(wave) }
    }

    private enum WaveEvent: String { case golden, ambush, chest }

    /// Редкое событие волны (25% с волны 3; не на боссе и не в испытании дня): золотой враг,
    /// засада или сундук под охраной. Через 2 с после начала волны
    func maybeStartEvent(_ wave: Int) {
        var forced: WaveEvent?
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        // Замеры и проверки без случайных событий; `-demoEvent golden|ambush|chest` — нужное сразу
        if let i = args.firstIndex(of: "-demoEvent"), i + 1 < args.count { forced = WaveEvent(rawValue: args[i + 1]) }
        if forced == nil, ["-demoBench", "-demoZoo", "-demoNavTest", "-demoStand", "-demoScreen", "-demoBoss"].contains(where: args.contains) { return }
        // В полигоне случайных событий нет (засада на пустой карте мешала бы) — они во вкладке EVENTS DEV-панели
        if forced == nil, Sandbox.isActive { return }
        #endif
        var rng = run.dice("surprise", wave: wave)
        guard forced != nil || (daily == nil && !waves.isBossWave && wave >= 3 && rng.unit() < 0.25) else { return }
        let event = forced ?? [WaveEvent.golden, .ambush, .chest][rng.index(3)]
        worldNode.run(.sequence([.wait(forDuration: 2), .run { [weak self] in
            guard let self, self.state == .playing else { return }
            switch event {
            case .golden: self.spawnGoldenEnemy()
            case .ambush: self.spawnAmbush()
            case .chest: self.spawnGuardedChest()
            }
        }]))
    }

    /// Золотой враг: убегает от героя, через 15 с исчезает; убит — горсть монет (вид — `golden` в пакете)
    func spawnGoldenEnemy() {
        let enemy = EnemyEntity(type: EnemyType.golden, wave: waves.wave, target: player)
        enemy.isBonus = true
        enemy.sprite.color = SKColor(red: 1, green: 0.82, blue: 0.2, alpha: 1)
        enemy.sprite.colorBlendFactor = 0.65
        if let chase = enemy.component(ofType: ChaseComponent.self) {
            chase.retreatDistance = 10_000
            chase.speed = player.stats.moveSpeed * 0.8
        }
        if let ring = VFX.groundRing("loot_glow", radius: 26, squash: 0.36, tint: SKColor(red: 1, green: 0.85, blue: 0.2, alpha: 1)) {
            ring.position = CGPoint(x: 0, y: -enemy.type.stats.height * 0.46)
            ring.zPosition = -1
            enemy.addChild(ring)
        }
        // У края экрана: за ним надо побегать (вблизи автоприцел снимал его за секунду)
        enemy.position = eventSpot(radiusX: 420, radiusY: 260)
        enemy.wantsEmerge = true
        register(enemy)
        hud.showBanner(L("GOLDEN ENEMY!"), color: DialogOverlay.gold, duration: 2)
        enemy.run(.sequence([.wait(forDuration: 15), .run { [weak self, weak enemy] in
            guard let self, let enemy, !enemy.isDead else { return }
            self.enemies.removeAll { $0 === enemy }
            enemy.despawn()
        }]))
    }

    func goldenEnemyKilled(_ enemy: EnemyEntity) {
        let credited = addCoins(GameRules.current.coins.golden.int(waves.wave))
        floatText("+\(credited)", at: enemy.position, color: DialogOverlay.gold)
        for _ in 0..<6 {
            addDrop(DropEntity(kind: .coin(groundCoins(10)), position: CGPoint(x: enemy.position.x + .random(in: -40...40),
                                                                  y: enemy.position.y + .random(in: -40...40))))
        }
        SFXManager.shared.play(.pickupCoin)
        Haptics.success()
    }

    /// Точка на эллипсе вокруг героя не внутри препятствия: перебор углов от заданного (иначе враги
    /// застрял бы в стене и держал волну открытой)
    func eventSpot(radiusX: CGFloat, radiusY: CGFloat, angle: CGFloat = .random(in: 0..<(2 * .pi)), clear: CGFloat = 40) -> CGPoint {
        for step in 0..<16 {
            for scale in [CGFloat(1), 0.75, 0.5] {
                let a = angle + CGFloat(step) * .pi / 8
                let point = CGPoint(x: player.position.x + cos(a) * radiusX * scale, y: player.position.y + sin(a) * radiusY * scale)
                if !props.isBlocked(point, radius: clear) { return point }
            }
        }
        return player.position
    }

    /// Засада: 8 врагов вылезают из земли кольцом вокруг героя
    func spawnAmbush() {
        hud.showBanner(L("AMBUSH!"), color: SKColor(red: 1, green: 0.35, blue: 0.3, alpha: 1), duration: 2)
        for i in 0..<8 {
            guard let enemy = waves.extraEnemy(target: player) else { continue }
            enemy.position = eventSpot(radiusX: 300, radiusY: 220, angle: CGFloat(i) / 8 * 2 * .pi)
            enemy.wantsEmerge = true
            register(enemy)
        }
    }

    /// Сундук с баффом в стороне под охраной двух элит
    func spawnGuardedChest() {
        let spot = eventSpot(radiusX: 280, radiusY: 200)
        addDrop(DropEntity(kind: .buffChest, position: spot))
        for k in 0..<2 {
            guard let enemy = waves.extraEnemy(target: player, elite: true) else { continue }
            let guardPoint = CGPoint(x: spot.x + (k == 0 ? -60 : 60), y: spot.y + 30)
            enemy.position = props.isBlocked(guardPoint, radius: 30) ? spot : guardPoint
            enemy.wantsEmerge = true
            register(enemy)
        }
        hud.showBanner(L("GUARDED CHEST!"), color: DialogOverlay.gold, duration: 2)
    }

    func waveCompleted(_ wave: Int, wasBoss: Bool) {
        #if DEBUG
        if Self.benchSeconds != nil { logBenchWave(wave) }
        #endif
        flushMeta()
        if let daily {
            if case .survive = daily.goal, !wasBoss { advanceDaily(by: 1) }
            return
        }
        weeklyWaveCleared(wave)
        if run.waveCleared() { runChanged(healing: false) }
        if wasBoss { checkAchievements() }
        guard wasBoss else {
            offerAfterWave(wave)
            saveRun()
            return
        }
        run.afterBoss = wave
        if GameRules.current.perkChoice?.isDue(after: wave, boss: true) ?? true { preparePerks(source: "boss") }
        saveRun()
        // Победа над боссом: через 2 с (видно «BOSS DEFEATED!» и можно собрать лут) — сначала
        // (один раз) выбор класса, затем «Armory или дальше?»
        // Таймер на worldNode: под паузой/рюкзаком он стоит вместе с миром и не «проскакивает»
        worldNode.run(.sequence([.wait(forDuration: 2), .run { [weak self] in
            guard let self, self.state == .playing else { return }
            self.showAfterBoss(wave)
        }]))
    }

    /// Всё, что после босса: усиление, класс или ветка, «Armory или дальше?»
    func showAfterBoss(_ wave: Int) {
        showBossChoices(wave: wave) { [weak self] in
            guard let self else { return }
            self.showBossVictory(boss: BossType.forWave(wave), reward: self.lastBossReward)
        }
    }

    /// После босса: сначала усиление (1 из 3), потом (один раз) класс или развилка специализации (после 30-й и 100-й
    /// волны), потом `next`. `resumed` — забег продолжен из записи, усиление могло быть уже взято
    func showBossChoices(wave: Int, resumed: Bool = false, then next: @escaping () -> Void) {
        let rest: () -> Void = { [weak self] in
            guard let self else { return }
            // Герой недели уже собран: ни класс, ни ветку в чужом забеге не выбирают
            guard self.isOwnRun else { next(); return }
            if !ProgressionStore.data.classSelected {
                self.showClassChoice(resumed: resumed)
            } else {
                self.showSpecChoiceIfNeeded(completedWave: wave, then: next)
            }
        }
        if resumed, run.pending == nil { rest() } else { showPerkChoice(afterBoss: wave, then: rest) }
    }

    /// Окно развилки (`SpecChoiceOverlay`): первая открытая и не выбранная; в задании дня — нет
    private func showSpecChoiceIfNeeded(completedWave: Int, then next: @escaping () -> Void) {
        guard isOwnRun, let playerClass,
              let tier = ClassSpecs.pendingTiers(playerClass, completedWave: completedWave).first else { next(); return }
        let choice = SpecChoiceOverlay(sceneSize: size, options: ClassSpecs.options(playerClass, tier: tier), tier: tier)
        #if DEBUG
        // Бот замера берёт первую ветку
        if Bench.bot != nil, let spec = ClassSpecs.options(playerClass, tier: tier).first {
            var data = ProgressionStore.data
            let chose = ClassSpecs.choose(spec, &data, completedWave: completedWave)
            ProgressionStore.data = data
            runChanged(healing: true)
            if chose { showSpecChoiceIfNeeded(completedWave: completedWave, then: next) } else { next() }
            return
        }
        #endif
        choice.onSelect = { [weak self, weak choice] spec in
            guard let self else { return }
            var data = ProgressionStore.data
            let chose = ClassSpecs.choose(spec, &data, completedWave: completedWave)
            ProgressionStore.data = data
            if chose, self.tracksTelemetry { Telemetry.specSelected(spec.id, classID: spec.classID, tier: spec.tier) }
            let hpBefore = self.player.maxHP
            self.recomputeStats()
            if self.player.maxHP > hpBefore { self.player.heal(self.player.maxHP - hpBefore) }
            choice?.removeFromParent()
            // На сотой без выбора 30-й: сначала 30-я, затем сразу 100-я её ветки
            if chose { self.showSpecChoiceIfNeeded(completedWave: completedWave, then: next) } else { next() }
        }
        presentOverlay(choice)
    }
}
