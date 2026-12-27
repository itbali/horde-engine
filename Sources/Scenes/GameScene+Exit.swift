import SpriteKit

/// Смерть, итоги, выход из забега, реклама за награду
extension GameScene {
    // MARK: Смерть и выход

    /// `retry` — заново с волны, на которой погиб; `armory(wave:)` — в оружейную с этой волной в выборе
    /// restart — «RESTART WAVE» из паузы: та же волна, тот же забег (перки, цель, счёт для недельных заданий)
    enum Exit { case menu, armory(wave: Int?), retry(wave: Int), restart(wave: Int), retryDaily, retryWeekly }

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
        run.close(segment, died: died, daily: daily != nil, dailyWon: dailyWon, record: record, weekly: weekly != nil)
        // Неподобранные вещи с земли — в рюкзак, пока есть место (иначе пропали бы с забегом); из мини-карты — и те, что ждут наверху
        for drop in drops + (dungeon?.surface.drops ?? []) {
            if case .item(let item) = drop.kind { InventoryStore.add(item) }
        }
        drops.removeAll()
        dungeon?.surface.drops = []
        kills = 0
        ProgressionStore.saveNow()
    }

    func endRun(to exit: Exit) {
        guard !isExiting, let view else { return }
        isExiting = true
        if savesRun { RunSaveStore.clear() }
        let died = state == .gameOver && player.hp <= 0
        state = .gameOver
        Siege.clear()
        var record = true
        if case .restart = exit, kills == 0 { record = false }
        finishRunStats(died: died, record: record)
        if tracksTelemetry {
            let result: Telemetry.RunResult
            if dailyWon { result = .dailyWon } else if died { result = .died } else if case .restart = exit { result = .restart } else { result = .quit }
            Telemetry.runEnd(result: result, startWave: run.firstWave ?? startWave, endWave: waves.wave,
                             seconds: run.seconds, kills: run.kills, coins: run.coins, bosses: run.bosses,
                             classID: playerClass?.rawValue, daily: daily != nil, weekly: weekly != nil)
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
        case .retryWeekly:
            // Неделя могла смениться — тогда уже новый
            next = WeeklyRun.current.map { GameScene(size: view.bounds.size, weekly: $0) } ?? MenuScene(size: view.bounds.size)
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
        // Гибель — сразу: закрыть игру на экране поражения и продолжить не выйдет
        if savesRun { RunSaveStore.clear() }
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
        // Игру могут закрыть прямо с этого экрана — результат уже записан
        recordWeekly()
        let dead = GameOverOverlay(sceneSize: size, wave: waves.wave, coins: runCoins, kills: kills,
                                   retryTitle: isOwnRun ? nil : L("TRY AGAIN"), death: player.damageLog.report, summary: weeklySummary,
                                   bottomInset: viewInsets.bottom)
        let wave = waves.wave
        // Волна задания дня и забега недели — не волна прогресса: в оружейную без выбора волны
        dead.onArmory = { [weak self] in self?.endRun(to: .armory(wave: self?.isOwnRun == true ? wave : nil)) }
        dead.onMenu = { [weak self] in self?.endRun(to: .menu) }
        // Задание дня и забег недели — заново с начала, а не обычный забег с этой волны
        let retry: Exit = daily != nil ? .retryDaily : weekly != nil ? .retryWeekly : .retry(wave: wave)
        dead.onRetry = { [weak self] in self?.endRun(to: retry) }
        dead.onRevive = { [weak self] in self?.watchRevive() }
        dead.onDoubleCoins = { [weak self] in self?.watchDoubleCoins() }
        addShare(to: dead)
        presentOverlay(dead)
        state = .gameOver
        refreshAdOffers()
        // После кнопок рекламы: они пересобирают ряды
        dead.enter(dead.children.filter { $0 is GameButton })
        // Ролик догрузился, пока открыт экран гибели, — кнопка появляется
        Ads.onChange = { [weak self] in self?.refreshAdOffers() }
    }

    // MARK: Реклама за награду (возрождение, ×2 монеты)

    private func refreshAdOffers() {
        guard state == .gameOver, let dead = overlay as? GameOverOverlay else { return }
        // Забег недели — в общую таблицу: второй шанс там, только если его разрешила игра
        var revive = (weekly == nil || weekly?.rules.revive == true) && Ads.canRevive(revivedThisRun: run.revived, daily: daily != nil)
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

    /// Герой снова на ногах, и забег пишется уже с ним, но бой стоит: награда приходит, пока ролик ещё на экране,
    /// а телефон за это время могли отложить. Дальше — только когда игрок сам нажмёт кнопку
    private func reviveHero() {
        guard state == .gameOver else { return }
        Ads.onChange = nil
        let config = Ads.policy.config
        player.revive(health: config.reviveHealth, shield: config.reviveShield)
        let ready = SecondChanceOverlay(sceneSize: size, shield: config.reviveShield)
        ready.onContinue = { [weak self] in self?.returnToFight() }
        presentOverlay(ready)
        // Кадры HUD стоят вместе с боем: здоровье — уже новое, а строки под плашкой волны не спорят с заголовком
        refreshHUD()
        hud.isUnderTitle = true
        saveRun()
        Haptics.success()
    }

    /// Снова в бой: неуязвимость пошла только сейчас, враги рядом оглушены — чтобы не погибнуть сразу
    private func returnToFight() {
        guard state == .overlay, overlay is SecondChanceOverlay else { return }
        for target in allTargets where !target.isDeadTarget {
            let dx = target.targetPosition.x - player.position.x, dy = target.targetPosition.y - player.position.y
            if dx * dx + dy * dy <= 280 * 280 { target.receiveStatus(.stun, duration: 2) }
        }
        dismissOverlay()
        burst("shockwave", at: player.position, radius: 280, color: SKColor(red: 0.6, green: 0.9, blue: 1, alpha: 1))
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
