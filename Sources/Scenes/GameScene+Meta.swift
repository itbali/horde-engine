import SpriteKit

/// Серия убийств, цель забега, мастерство, недельные задания и задание дня
extension GameScene {
    // MARK: Серия, цель забега, мастерство, недельные задания

    /// Убийство игроком: серия, «Жажда крови», счётчики мастерства и заданий, цель забега
    func countKill(elite: Bool, type: EnemyType) {
        combo += 1
        comboTimer = Self.comboWindow
        pendingKills += 1
        pendingBestiary[type.rawValue, default: 0] += 1
        // Мастерство — исходному оружию, даже если в руках уже эволюция
        pendingWeaponKills[player.weapon.type.baseID, default: 0] += 1
        player.didKill()
        if elite { pendingElites += 1 }
        if player.stats.bloodlust {
            bloodlustCounter += 1
            if bloodlustCounter >= 5 { bloodlustCounter = 0; player.heal(1) }
        }
        if let goal = run.goal, !run.goalDone {
            switch goal.kind {
            case .kills: advanceGoal(by: 1)
            case .elites where elite: advanceGoal(by: 1)
            default: break
            }
        }
        if let daily {
            switch daily.goal {
            case .kill: advanceDaily(by: 1)
            case .elites where elite: advanceDaily(by: 1)
            default: break
            }
        }
    }

    func advanceGoal(by amount: Int, setTo value: Int? = nil) {
        guard let goal = run.goal, !run.goalDone else { return }
        run.goalProgress = value.map { max(run.goalProgress, $0) } ?? run.goalProgress + amount
        guard run.goalProgress >= goal.target else { return }
        run.goalDone = true
        let credited = addCoins(goal.reward)
        hud.showBanner(L("GOAL COMPLETE! +%d", credited), color: DialogOverlay.gold, duration: 2.5)
        SFXManager.shared.play(.levelup)
        Haptics.success()
    }

    func refreshGoalHUD() {
        if let daily {
            let goal = daily.goal
            var text = goal.hudTitle
            if case .boss = goal {} else { text += "  \(min(dailyProgress, goal.target))/\(goal.target)" }
            if goal.timeLimit != nil, !dailyWon { text += "  " + DailyChallenge.Goal.clock(dailyTimeLeft) }
            hud.setGoal(text, done: dailyWon)
            return
        }
        // Зелёная — уже лучше прежнего результата недели
        if weekly != nil {
            hud.setGoal(L("Weekly run: %d points", weeklyPoints), done: weeklyPoints > weeklyBestAtStart && weeklyBestAtStart > 0)
            return
        }
        guard let goal = run.goal else { hud.setGoal(nil, done: false); return }
        let progress = goal.kind == .reachWave ? "" : "  \(min(run.goalProgress, goal.target))/\(goal.target)"
        hud.setGoal(goal.title + progress, done: run.goalDone)
    }

    /// Записать накопленное в сохранение: мастерство ствола и класса (с тостом нового уровня) и
    /// недельные задания. В конце каждой волны и забега
    func flushMeta() {
        guard !pendingWeaponKills.isEmpty || pendingKills > 0 || pendingBosses > 0 || pendingCoins > 0 else { return }
        // Задание дня и забег недели на прогресс не влияют: ни мастерства ствола и класса, ни недельных заданий, ни бестиария
        if !isOwnRun {
            pendingWeaponKills.removeAll()
            pendingBestiary.removeAll()
            pendingKills = 0; pendingElites = 0; pendingBosses = 0; pendingCoins = 0
            return
        }
        var data = ProgressionStore.data
        var levelUps: [(String, Int)] = []
        for (weapon, n) in pendingWeaponKills {
            let before = WeaponMastery.level(kills: data.weaponKills[weapon] ?? 0)
            data.weaponKills[weapon, default: 0] += n
            let after = WeaponMastery.level(kills: data.weaponKills[weapon] ?? 0)
            if after > before, let type = WeaponType(rawValue: weapon) { levelUps.append((type.title, after)) }
        }
        var classUp: Int?
        if let playerClass {
            let before = ClassMastery.level(kills: data.classKills[playerClass.rawValue] ?? 0)
            data.classKills[playerClass.rawValue, default: 0] += pendingKills
            let after = ClassMastery.level(kills: data.classKills[playerClass.rawValue] ?? 0)
            if after > before { classUp = after }
        }
        let week = WeeklyTasks.weekKey(Date())
        WeeklyTasks.record(.killEnemies, amount: pendingKills, state: &data.weekly, week: week)
        WeeklyTasks.record(.killElites, amount: pendingElites, state: &data.weekly, week: week)
        WeeklyTasks.record(.killBosses, amount: pendingBosses, state: &data.weekly, week: week)
        WeeklyTasks.record(.earnCoins, amount: pendingCoins, state: &data.weekly, week: week)
        for (id, n) in pendingBestiary { data.enemyKills[id, default: 0] += n }
        let companionUp = companion == nil ? nil : Companions.grow(kills: pendingKills, &data)
        ProgressionStore.data = data
        pendingWeaponKills.removeAll()
        pendingBestiary.removeAll()
        pendingKills = 0; pendingElites = 0; pendingBosses = 0; pendingCoins = 0
        if let companionUp { companionGrew(to: companionUp) }
        for (name, level) in levelUps {
            let bonus = Int((WeaponMastery.damageBonus(level: level) * 100).rounded())
            hud.showToast(texture: UIIcon.texture("medal"), text: L("MASTERY: %@ %d · +%d%% damage", name, level, bonus))
        }
        if let classUp, let playerClass {
            hud.showToast(iconCategory: .classes, iconName: "\(playerClass.rawValue)_icon",
                          text: L("%@ LEVEL %d · +%d%% damage", playerClass.title, classUp, ClassMastery.damageBonusPercent(level: classUp)))
            // На 3, 6 и 9 — навык класса: какой именно
            if let perk = ClassMastery.perks(playerClass).first(where: { $0.level == classUp }) {
                hud.showToast(texture: UIIcon.texture("medal"), text: L("New skill: %@ — %@", perk.title, perk.details))
            }
            recomputeStats()
        }
    }

    /// Задача дня продвинулась (волна, убийство, элита, босс); набрано — награда раз в день и итог
    func advanceDaily(by amount: Int) {
        guard let daily, !dailyWon, state == .playing || state == .overlay else { return }
        dailyProgress += amount
        guard dailyProgress >= daily.goal.target else { return }
        dailyWon = true
        // Задание выполнено — до окна итога герой не гибнет (иначе «Вы погибли» закрыло бы победу)
        player.invulnerableRemaining = .greatestFiniteMagnitude
        var data = ProgressionStore.data
        #if DEBUG
        if devSandbox {
            SFXManager.shared.play(.levelup)
            let shown = daily.reward(streak: data.dailyStreak)
            worldNode.run(.sequence([.wait(forDuration: 1.2), .run { [weak self] in
                self?.showDailyResult(won: true, reward: shown)
            }]))
            return
        }
        #endif
        let reward = DailyChallenge.claim(daily, data: &data)
        if reward > 0 { WeeklyTasks.record(.dailyWins, amount: 1, state: &data.weekly, week: WeeklyTasks.weekKey(Date())) }
        ProgressionStore.data = data
        ProgressionStore.saveNow()
        // Сегодня уже пройдено — вечернее напоминание не нужно
        DailyReminder.refresh()
        SFXManager.shared.play(.levelup)
        Haptics.success()
        // Итог — после короткой паузы: видно последнее убийство
        worldNode.run(.sequence([.wait(forDuration: 1.2), .run { [weak self] in
            self?.showDailyResult(won: true, reward: reward)
        }]))
    }

    /// Время задачи «на время» вышло
    func dailyTimedOut() {
        guard daily != nil, !dailyWon, state == .playing else { return }
        Haptics.heavy()
        showDailyResult(won: false, reward: 0)
    }

    private func showDailyResult(won: Bool, reward: Int) {
        guard let daily, state != .gameOver else { return }
        let result = DailyResultOverlay(sceneSize: size, won: won, goal: daily.goal.title, reward: reward,
                                        coins: runCoins, kills: kills)
        result.onMenu = { [weak self] in self?.endRun(to: .menu) }
        result.onRetry = { [weak self] in self?.endRun(to: .retryDaily) }
        #if DEBUG
        if devSandbox, won {
            result.addLabel("DEV MISSION — REWARD NOT CREDITED", y: result.top - 198, size: 11,
                            color: SKColor(white: 0.6, alpha: 1))
        }
        #endif
        addShare(to: result)
        presentOverlay(result)
        state = .gameOver
    }
}
