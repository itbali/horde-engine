import SpriteKit

/// Смерть, итоги, выход из забега, реклама за награду
extension GameScene {
    // MARK: Смерть и выход

    /// `retry` — заново с волны, на которой погиб; `armory(wave:)` — в оружейную с этой волной в выборе
    /// restart — «RESTART WAVE» из паузы: та же волна, тот же забег (перки, цель, счёт для недельных заданий)
    enum Exit { case menu, armory(wave: Int?), retry(wave: Int), restart(wave: Int), retryDaily }

    /// Пишется ли забег в аналитику (`Telemetry`): полигон и задания из DEV-панели — нет
    var tracksTelemetry: Bool {
        #if DEBUG
        return !Sandbox.isActive && !devSandbox
        #else
        return true
        #endif
    }

    /// record — в историю забегов (`RunHistory`); пустой отрезок перед «Волна заново» не пишется
    func finishRunStats(died: Bool, record: Bool = true) {
        flushMeta()
        let week = WeeklyTasks.weekKey(Date())
        // «Продолжить» после босса — тот же забег: засчитываем его один раз, волны — от его начала
        if daily == nil {
            if !run.countedForWeekly {
                run.countedForWeekly = true
                WeeklyTasks.record(.runs, amount: 1, state: &ProgressionStore.data.weekly, week: week)
            }
            WeeklyTasks.record(.reachWave, amount: waves.wave - (run.firstWave ?? startWave), state: &ProgressionStore.data.weekly, week: week)
        }
        // История забегов и рекорды (`RunHistory`) — до обнуления счётчиков
        if record { RunHistory.add(RunRecord(date: Date(), startWave: startWave, endWave: waves.wave, kills: kills, coins: runCoins,
                                 seconds: Int(elapsed), bosses: runBosses, playerClass: playerClass?.rawValue,
                                 weapons: weaponLoadout.map(\.baseID), died: died, daily: daily != nil),
                       dailyWin: dailyWon) }
        // Итоги сцены — в итоги забега (`run_end` аналитики): «Продолжить» после босса — тот же забег
        run.kills += kills
        run.coins += runCoins
        run.bosses += runBosses
        run.seconds += Int(elapsed)
        // Неподобранные вещи с земли — в рюкзак, пока есть место (иначе пропали бы с забегом)
        for drop in drops {
            if case .item(let item) = drop.kind { InventoryStore.add(item) }
        }
        drops.removeAll()
        ProgressionStore.data.totalKills += kills
        kills = 0
        ProgressionStore.saveNow()
    }

    func endRun(to exit: Exit) {
        guard !isExiting, let view else { return }
        isExiting = true
        let died = state == .gameOver && player.hp <= 0
        state = .gameOver
        BarricadeEffect.active.removeAll()
        var record = true
        if case .restart = exit, kills == 0 { record = false }
        finishRunStats(died: died, record: record)
        if tracksTelemetry {
            let result: Telemetry.RunResult
            if dailyWon { result = .dailyWon } else if died { result = .died } else if case .restart = exit { result = .restart } else { result = .quit }
            Telemetry.runEnd(result: result, startWave: run.firstWave ?? startWave, endWave: waves.wave,
                             seconds: run.seconds, kills: run.kills, coins: run.coins, bosses: run.bosses,
                             classID: playerClass?.rawValue, daily: daily != nil)
            Telemetry.updatePlayer(bestWave: RunHistory.records.bestWave, runs: RunHistory.records.runs)
            sendResults(daily: daily, won: dailyWon, progress: dailyProgress, seconds: Int(elapsed))
        }
        #if DEBUG
        keepSandboxHold()
        // Из полигона в меню или оружейную — сохранение как до входа (до того, как они его прочтут)
        var leftSandbox = false
        switch exit {
        case .menu, .armory:
            leftSandbox = Sandbox.isActive
            Sandbox.exit()
        default: break
        }
        #endif
        let next: SKScene
        switch exit {
        case .menu:
            next = MenuScene(size: view.bounds.size)
        case .armory(var wave):
            // Волна смерти — сразу выбранной в оружейной (и при следующем входе из меню); волна полигона — нет
            #if DEBUG
            if leftSandbox { wave = nil }
            #endif
            if let wave { ProgressionStore.data.lastSelectedWave = wave }
            let armory = ArmoryScene(size: view.bounds.size)
            armory.preselectWave = wave
            next = armory
        case .retry(let wave):
            ProgressionStore.data.lastSelectedWave = wave
            next = GameScene(size: view.bounds.size, startWave: wave)
        case .restart(let wave):
            // Как повтор после смерти: новый забег — усиления, цель и её прогресс пропадают
            ProgressionStore.data.lastSelectedWave = wave
            next = GameScene(size: view.bounds.size, startWave: wave)
        case .retryDaily:
            let retry = daily.map { GameScene(size: view.bounds.size, startWave: $0.startWave, daily: $0) }
            #if DEBUG
            retry?.devSandbox = devSandbox
            #endif
            next = retry ?? MenuScene(size: view.bounds.size)
        }
        next.scaleMode = .resizeFill
        Ads.onChange = nil
        // Межстраничная — только между забегами и по правилам свода (`AdPolicy`); переход — после неё
        var adsAllowed = true
        #if DEBUG
        adsAllowed = !leftSandbox && !devSandbox
        #endif
        if adsAllowed, record {
            Ads.runFinished(from: self) { [weak view] in view?.presentScene(next, transition: .fade(withDuration: 0.5)) }
        } else {
            view.presentScene(next, transition: .fade(withDuration: 0.5))
        }
    }

    func gameOver() {
        guard state != .gameOver, state != .dying, !dailyWon else { return }
        #if DEBUG
        if Self.benchSeconds != nil {
            Self.benchLog("BENCHDEATH t=\(Int(Bench.time)) wave=\(waves.wave) killed=\(waves.hostilesKilled)/\(waves.total) kills=\(run.kills + kills) screams=\(benchScreams) src=\(benchSources) wall=\(BarricadeEffect.benchAbsorbed)/\(BarricadeEffect.benchBroken) dealt=\(Bench.dealt) \(benchBuild)")
        }
        #endif
        // Сначала герой падает (кадры смерти), потом — экран поражения
        if state == .playing, player.hp <= 0, let duration = player.playDeath() {
            state = .dying
            joystick.cancel()
            player.movement.input = .zero
            player.physicsBody?.velocity = .zero
            for enemy in enemies { enemy.physicsBody?.velocity = .zero }
            Haptics.heavy()
            run(.sequence([.wait(forDuration: duration + 0.7), .run { [weak self] in self?.showGameOver() }]))
            return
        }
        Haptics.heavy()
        showGameOver()
    }

    #if DEBUG
    func devVictory() { showBossVictory(boss: BossType.rotation[0], reward: GameRules.current.coins.boss) }
    func devGameOver() { showGameOver() }
    #endif

    private func showGameOver() {
        let dead = GameOverOverlay(sceneSize: size, wave: waves.wave, coins: runCoins, kills: kills,
                                   retryTitle: daily != nil ? L("TRY AGAIN") : nil)
        let wave = waves.wave
        // Волна задания дня — не волна прогресса: в оружейную без выбора волны
        dead.onArmory = { [weak self] in self?.endRun(to: .armory(wave: self?.daily == nil ? wave : nil)) }
        dead.onMenu = { [weak self] in self?.endRun(to: .menu) }
        // Задание дня — заново с начала, а не обычный забег с этой волны
        dead.onRetry = { [weak self] in self?.endRun(to: self?.daily != nil ? .retryDaily : .retry(wave: wave)) }
        dead.onRevive = { [weak self] in self?.watchRevive() }
        dead.onDoubleCoins = { [weak self] in self?.watchDoubleCoins() }
        addShare(to: dead)
        presentOverlay(dead)
        state = .gameOver
        refreshAdOffers()
        // Ролик догрузился, пока открыт экран гибели, — кнопка появляется
        Ads.onChange = { [weak self] in self?.refreshAdOffers() }
    }

    // MARK: Реклама за награду (возрождение, ×2 монеты)

    private func refreshAdOffers() {
        guard state == .gameOver, let dead = overlay as? GameOverOverlay else { return }
        var revive = Ads.canRevive(revivedThisRun: run.revived, daily: daily != nil)
        var double = Ads.canDoubleCoins(runCoins: runCoins, doubled: coinsDoubled)
        #if DEBUG
        if Sandbox.isActive || devSandbox { revive = false; double = false }
        #endif
        dead.setAdOffers(revive: revive, doubleCoins: double)
    }

    private func watchRevive() {
        guard state == .gameOver else { return }
        Ads.showRewarded(.revive, from: self, reward: { [weak self] in
            self?.run.revived = true
            self?.reviveHero()
        }, closed: { [weak self] in self?.refreshAdOffers() })
    }

    /// Снова в бой: здоровье и неуязвимость по настройкам рекламы, враги рядом оглушены — чтобы не погибнуть сразу
    private func reviveHero() {
        guard state == .gameOver else { return }
        Ads.onChange = nil
        overlay?.removeFromParent()
        overlay = nil
        player.revive(health: Ads.policy.config.reviveHealth, shield: Ads.policy.config.reviveShield)
        for target in allTargets where !target.isDeadTarget {
            let dx = target.targetPosition.x - player.position.x, dy = target.targetPosition.y - player.position.y
            if dx * dx + dy * dy <= 280 * 280 { target.receiveStatus(.stun, duration: 2) }
        }
        burst("shockwave", at: player.position, radius: 280, color: SKColor(red: 0.6, green: 0.9, blue: 1, alpha: 1))
        state = .playing
        setWorldFrozen(false)
        hud.showBanner(L("SECOND CHANCE!"), color: DialogOverlay.gold, duration: 1.5)
        Haptics.success()
    }

    private func watchDoubleCoins() {
        guard state == .gameOver, !coinsDoubled else { return }
        Ads.showRewarded(.doubleCoins, from: self, reward: { [weak self] in
            guard let self else { return }
            // Ещё столько же монет забега — сразу в сохранение
            self.coinsDoubled = true
            ProgressionStore.data.coins += self.runCoins
            self.runCoins *= 2
            ProgressionStore.saveNow()
            (self.overlay as? GameOverOverlay)?.showCoins(self.runCoins, kills: self.kills)
        }, closed: { [weak self] in self?.refreshAdOffers() })
    }
}
