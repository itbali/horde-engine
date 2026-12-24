import SpriteKit

/// Незаконченный забег (`RunSave`, `rules.json` → `resumeRun`): когда пишется, что в записи и как продолжается
extension GameScene {
    /// Пишется ли этот забег: задание дня, полигон, задания DEV-панели и замеры — нет. Забег недели — тоже: закрыть игру перед гибелью
    /// и начать волну заново в общей таблице было бы нечестно
    var savesRun: Bool {
        guard RunSaveStore.isEnabled, isOwnRun else { return false }
        #if DEBUG
        if Sandbox.isActive || devSandbox || Bench.bot != nil || Self.benchSeconds != nil || BalanceSweep.isRunning { return false }
        #endif
        return true
    }

    /// Есть что продолжать: пройдена хотя бы волна, взято усиление или идёт выбор на старте (закрыть игру — не новые карточки).
    /// Иначе новый забег ничем не хуже
    private var isWorthResuming: Bool { nextWave > (run.firstWave ?? startWave) || !run.perks.isEmpty || run.catchUp != nil }

    /// Волна, с которой продолжать: пройденная уже позади, начатая — заново
    private var nextWave: Int {
        switch waves.phase {
        case .awaitingContinue, .breakTime: return waves.wave + 1
        case .spawning, .bossIntro, .bossFight: return waves.wave
        }
    }

    func saveRun() {
        guard savesRun, !isExiting, state == .playing || state == .overlay, player.hp > 0, isWorthResuming else { return }
        RunSaveStore.write(snapshot())
    }

    /// `closed` — отрезок уже в истории (`finishRunStats`)
    func snapshot(closed: Bool = false) -> RunSave {
        let progress = ProgressionStore.data
        return RunSave(pack: Skin.current.id, date: Date(), playerClass: progress.selectedClass, prestige: progress.prestige,
                       weapons: weaponLoadout.map(\.baseID), weaponIndex: weaponIndex, wave: nextWave, hp: player.hp, maxHP: player.maxHP,
                       perks: run.perks.map(\.rawValue), evolved: run.evolved,
                       curses: run.curses.compactMap { c in c.source.map { .init(source: $0, wavesLeft: c.wavesLeft) } },
                       lastEvent: run.lastEvent, announced: run.announced.sorted(), goal: run.goal, goalProgress: run.goalProgress,
                       goalDone: run.goalDone, firstWave: run.firstWave ?? startWave, countedForWeekly: run.countedForWeekly,
                       revived: run.revived, pending: run.pending, afterBoss: run.afterBoss, tools: run.tools,
                       kills: run.kills, coins: run.coins, bosses: run.bosses, seconds: run.seconds, segment: closed ? nil : segment,
                       seed: run.seed, encounterWave: run.encounterWave, catchUp: run.catchUp)
    }

    /// Что эта сцена добавит в историю
    var segment: RunSegment {
        RunSegment(startWave: startWave, endWave: waves.wave, kills: kills, coins: runCoins, bosses: runBosses, seconds: Int(elapsed),
                   weapons: weaponLoadout.map(\.baseID), playerClass: playerClass?.rawValue)
    }

    /// Из паузы в меню, забег ждёт: усиления не пропадают. Не конец забега — ни рекламы, ни итогов
    func suspendRun() {
        guard isWorthResuming else { endRun(to: .menu); return }
        guard !isExiting, let view else { return }
        finishRunStats(died: false, record: kills > 0)
        RunSaveStore.write(snapshot(closed: true))
        isExiting = true
        state = .gameOver
        Siege.clear()
        if tracksTelemetry { Telemetry.runSuspended(wave: waves.wave) }
        MenuScene.resumeOffered = true
        let menu = MenuScene(size: view.bounds.size)
        menu.scaleMode = .resizeFill
        view.presentScene(menu, transition: .fade(withDuration: 0.5))
    }

    /// Сцена, которая продолжит забег из записи; nil — продолжать нечего
    static func resuming(size: CGSize) -> GameScene? {
        guard let (save, run) = RunSaveStore.take() else { return nil }
        Telemetry.runResumed(wave: save.wave, hours: Int(Date().timeIntervalSince(save.date) / 3600))
        let scene = GameScene(size: size, startWave: save.wave, run: run)
        scene.scaleMode = .resizeFill
        return scene
    }

    /// Недобранный выбор (усиление, класс, ветка) и усиления за пропущенные волны — до первой волны
    func finishPendingChoices() {
        if let boss = run.afterBoss {
            showBossChoices(wave: boss, resumed: true) { [weak self] in
                self?.run.afterBoss = nil
                self?.dismissOverlay()
                self?.saveRun()
            }
        } else if run.catchUp != nil {
            showCatchUp()
        } else if let pending = run.pending {
            showPerkChoice(source: pending.source) { [weak self] in self?.dismissOverlay() }
        }
    }
}
