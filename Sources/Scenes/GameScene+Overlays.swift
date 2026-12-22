import SpriteKit

/// Окна поверх боя: пауза, инвентарь, победа, выбор класса, комиксы
extension GameScene {
    // MARK: Оверлеи


    /// Комикс пакета (`story/story.json`), если сцену `id` ещё не показывали: мир на паузе, пока игрок листает;
    /// `then` — после закрытия. В задании дня и забеге недели комиксов нет
    @discardableResult
    func presentStory(_ id: String, then: (() -> Void)? = nil) -> Bool {
        guard isOwnRun, state == .playing, let story = StoryStore.unseen(id) else { return false }
        StoryStore.markSeen(id)
        joystick.cancel()
        let comic = ComicOverlay(sceneSize: size, story: story, insets: viewInsets)
        comic.onFinish = { [weak self] in
            self?.dismissOverlay()
            then?()
        }
        presentOverlay(comic)
        return true
    }

    func presentOverlay(_ node: SKNode) {
        state = .overlay
        setWorldFrozen(true)
        MusicManager.shared.calm()
        joystick.cancel()
        overlay?.removeFromParent()
        node.zPosition = GameConfig.Z.hud + 20
        cameraNode.addChild(node)
        overlay = node
    }

    func dismissOverlay() {
        overlay?.removeFromParent()
        overlay = nil
        guard state == .overlay else { return }
        reloadHUD()
        state = .playing
        setWorldFrozen(false)
    }

    /// returning — возврат в паузу из настроек / DEV-меню (оверлей уже открыт)
    func presentPause(returning: Bool = false) {
        // Поверх победы над боссом, выбора класса и смерти пауза не открывается —
        // иначе RESUME закрыл бы их и забег завис бы между волнами
        guard state == .playing || (returning && state == .overlay) else { return }
        let pause = PauseOverlay(sceneSize: size, restartTitle: weekly == nil ? nil : L("TRY AGAIN"))
        pause.onResume = { [weak self] in self?.dismissOverlay() }
        pause.onSettings = { [weak self] in self?.presentSettings() }
        pause.onRestart = { [weak self] in self?.confirmRestart() }
        pause.onMainMenu = { [weak self] in
            // Забег сохраняется — усиления не пропадут, спрашивать не о чем
            if self?.savesRun == true { self?.suspendRun(); return }
            self?.confirmLosingBoosts(title: L("MAIN MENU"), confirmTitle: L("CONFIRM"),
                                      back: { [weak self] in self?.presentPause(returning: true) },
                                      leave: { [weak self] in self?.endRun(to: .menu) })
        }
        #if DEBUG
        pause.onDev = { [weak self] in self?.presentDevPanel(fromPause: true) }
        #endif
        presentOverlay(pause)
    }

    /// «Волна заново» — с полным здоровьем и патронами (как пауза веб-версии), задание дня — с начала.
    /// Как повтор после смерти, усиления забега пропадают (иначе пауза при малом здоровье спасала бы
    /// от смерти со всеми усилениями) — если они есть, сначала окно с их значками
    private func confirmRestart() {
        let exit: Exit = daily != nil ? .retryDaily : weekly != nil ? .retryWeekly : .restart(wave: waves.wave)
        confirmLosingBoosts(title: weekly == nil ? L("RESTART WAVE") : L("TRY AGAIN"), confirmTitle: L("RESTART"),
                            back: { [weak self] in self?.presentPause(returning: true) },
                            leave: { [weak self] in self?.endRun(to: exit) })
    }

    /// Уход из забега, после которого усиления пропадут («Волна заново», Арсенал после босса, главное меню
    /// из паузы): если они есть — сначала окно с их значками (одинаковые — одним значком с «×N»);
    /// `back` — вернуть окно, из которого пришли. Без усилений — сразу `leave`
    private func confirmLosingBoosts(title: String, confirmTitle: String,
                                     back: @escaping () -> Void, leave: @escaping () -> Void) {
        guard !run.perks.isEmpty else { leave(); return }
        var icons: [(name: String, count: Int)] = []
        for perk in run.perks where !icons.contains(where: { $0.name == perk.icon }) {
            icons.append((perk.icon, run.perks.filter { $0 == perk }.count))
        }
        let confirm = ConfirmOverlay(sceneSize: size, title: title,
                                     message: L("Boosts of this run will be lost"),
                                     confirmTitle: confirmTitle, icons: icons)
        confirm.onCancel = back
        confirm.onConfirm = leave
        presentOverlay(confirm)
    }

    func presentSettings() {
        let settings = SettingsOverlay(sceneSize: size)
        settings.onBack = { [weak self] in self?.presentPause(returning: true) }
        presentOverlay(settings)
    }

    func presentInventory(tab: InventoryOverlay.Tab = .backpack) {
        guard state == .playing else { return }
        let inventory = InventoryOverlay(sceneSize: size, playerClass: playerClass, tab: tab, effects: player.heroEffects,
                                         perks: run.perks, notes: runNotes, companion: companionNote, borrowed: kit, stats: { [weak self] in self?.stats(equipped: $0) ?? PlayerStats() })
        inventory.onClose = { [weak self] in
            self?.recomputeStats()
            self?.dismissOverlay()
        }
        presentOverlay(inventory)
    }

    /// «Арсенал или дальше?» после босса. Арсенал заканчивает забег и усиления пропадают — если они есть,
    /// сначала предупреждение (19.12.2026), «Отмена» возвращает это окно. `onContinue` — своё «дальше»
    /// (после выбора класса — новая сцена), иначе волны продолжаются в этой
    func showBossVictory(boss: BossType, reward: Int, onContinue: (() -> Void)? = nil) {
        #if DEBUG
        if Bench.bot != nil {
            if let onContinue { onContinue() } else { run.afterBoss = nil; dismissOverlay(); waves.continueAfterBoss() }
            return
        }
        #endif
        // Забег недели: в Арсенал идти незачем — герой не свой, а результат и так записан
        if weekly != nil {
            run.afterBoss = nil
            dismissOverlay()
            waves.continueAfterBoss()
            return
        }
        let victory = BossVictoryOverlay(sceneSize: size, bossName: boss.title, reward: reward)
        victory.onArmory = { [weak self] in
            self?.confirmLosingBoosts(
                title: L("GO TO ARMORY"), confirmTitle: L("ARMORY"),
                back: { [weak self] in self?.showBossVictory(boss: boss, reward: reward, onContinue: onContinue) },
                leave: { [weak self] in
                    guard let self else { return }
                    // Босс побеждён — следующая волна считается достигнутой (QUICK PLAY и выбор волны)
                    ProgressionStore.reachWave(self.waves.wave + 1)
                    self.endRun(to: .armory(wave: nil))
                })
        }
        victory.onContinue = onContinue ?? { [weak self] in
            self?.run.afterBoss = nil
            self?.dismissOverlay()
            self?.waves.continueAfterBoss()
        }
        presentOverlay(victory)
        askForReview(on: victory)
    }

    /// Выбор класса после первого босса — навсегда для сохранения.
    /// Новый класс меняет героя, поэтому следующая волна начинается новой сценой.
    /// `resumed` — забег продолжен из записи: босс позади, эта сцена уже на следующей волне
    func showClassChoice(resumed: Bool = false) {
        let select: (PlayerClass) -> Void = { [weak self] playerClass in
            guard let self else { return }
            ProgressionStore.data.selectedClass = playerClass.rawValue
            ProgressionStore.data.classSelected = true
            if self.tracksTelemetry { Telemetry.classSelected(playerClass.rawValue, wave: self.waves.wave) }
            // Навык класса при выборе (`startSkill`; инженер 2.0.1/TS начинает с турелью)
            if let skill = playerClass.def.startSkill {
                if ProgressionStore.skillCount(skill) == 0 { ProgressionStore.data.activeSkillCounts[skill] = 1 }
                if !ProgressionStore.data.skillLoadout.contains(skill) {
                    if ProgressionStore.data.skillLoadout.count >= 4 { ProgressionStore.data.skillLoadout.removeLast() }
                    ProgressionStore.data.skillLoadout.append(skill)
                }
            }
            let start: () -> Void = { [weak self] in
                guard let self, !self.isExiting, let view = self.view else { return }
                self.isExiting = true
                self.run.afterBoss = nil
                var next = self.waves.wave + (resumed ? 0 : 1)
                #if DEBUG
                // Полигон: REPEAT и STOP — та же волна; STOP — и стоит, как после любой волны
                if Sandbox.isActive {
                    if self.waves.repeatWave { next = self.waves.wave }
                    if self.waves.holdNextWave { Sandbox.enemies = false } else { self.keepSandboxHold() }
                }
                #endif
                ProgressionStore.reachWave(next)
                self.finishRunStats(died: false, record: !resumed || self.kills > 0)
                #if DEBUG
                self.closeBenchScene()
                let instant = BenchDriver.steps != nil
                #else
                let instant = false
                #endif
                let scene = GameScene(size: view.bounds.size, startWave: next, run: self.run)
                scene.scaleMode = .resizeFill
                if instant { view.presentScene(scene) } else { view.presentScene(scene, transition: .fade(withDuration: 0.4)) }
            }
            if resumed {
                start()
            } else {
                self.showBossVictory(boss: BossType.forWave(self.waves.wave), reward: self.lastBossReward, onContinue: start)
            }
        }
        #if DEBUG
        if Bench.bot != nil, let first = PlayerClass.allCases.first { select(first); return }
        #endif
        let choice = ClassChoiceOverlay(sceneSize: size)
        choice.onSelect = select
        presentOverlay(choice)
    }
}
