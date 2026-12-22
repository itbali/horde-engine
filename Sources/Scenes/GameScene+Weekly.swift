import SpriteKit

/// Забег недели (`WeeklyRun`): чей герой в бою, чем он платит и как считается результат
extension GameScene {
    convenience init(size: CGSize, weekly: WeeklyRun) {
        self.init(size: size, startWave: weekly.startWave, weekly: weekly)
    }

    /// Обычный забег: двигает волны, мастерство, бестиарий, недельные задания и достижения, приносит вещи, пишется на диск.
    /// Задание дня и забег недели — отдельные: от них только монеты
    var isOwnRun: Bool { daily == nil && weekly == nil }

    /// Кто в бою: прогресс игрока или герой недели — один на всех (`WeeklyRun.hero`)
    var hero: ProgressionData { kit ?? ProgressionStore.data }

    /// Надетое: у героя недели вещей нет
    var equipped: [GameItem] { kit == nil ? InventoryStore.equipped : [] }

    // MARK: Заряды навыков

    func skillCount(_ id: String) -> Int { hero.activeSkillCounts[id] ?? 0 }

    /// Расход навыка; false — нечего тратить
    func consumeSkill(_ id: String) -> Bool {
        guard kit != nil else { return ProgressionStore.consumeSkill(id) }
        let count = skillCount(id)
        guard count > 0 else { return false }
        kit?.activeSkillCounts[id] = count - 1
        return true
    }

    /// Награда зарядами. У героя недели запаса на потом нет — новый навык сразу встаёт на свободную кнопку
    func gainSkill(_ id: String, count: Int) {
        guard let kit else {
            ProgressionStore.data.activeSkillCounts[id, default: 0] += count
            refreshSkillCounts()
            return
        }
        self.kit?.activeSkillCounts[id, default: 0] += count
        if !kit.skillLoadout.contains(id), kit.skillLoadout.count < GameRules.WeeklyRun.maxSkills {
            self.kit?.skillLoadout.append(id)
            installAbilities()
        } else {
            refreshSkillCounts()
        }
    }

    // MARK: Кошелёк

    /// Чем герой платит торговцам и за перевыбор усилений: в забеге недели — только заработанным в нём, иначе богатый был бы сильнее
    var purse: Int { weekly == nil ? ProgressionStore.data.coins : max(0, run.coins + runCoins - run.spent) }

    func pay(coins: Int, item: String, category: String) {
        guard coins > 0 else { return }
        ProgressionStore.data.coins -= coins
        run.spent += coins
        if tracksTelemetry { Telemetry.spend(coins: coins, item: item, category: category) }
    }

    // MARK: Результат

    var weeklyPoints: Int {
        let isCleared: Bool
        switch waves.phase {
        case .breakTime, .awaitingContinue: isCleared = true
        case .spawning, .bossIntro, .bossFight: isCleared = false
        }
        return WeeklyRun.points(startWave: startWave, wave: waves.wave, isCleared: isCleared, killed: waves.hostilesKilled, total: waves.total)
    }

    /// Записать результат и отправить в таблицу. После каждой волны, а не только в конце: закроют игру — пройденное не пропадёт
    func recordWeekly() {
        guard let weekly, sendsWeekly else { return }
        let points = weeklyPoints
        weekly.record(points: points, data: &ProgressionStore.data)
        GameCenter.shared?.weeklyFinished(week: weekly.week, points: points)
    }

    /// Волна забега недели пройдена: результат и награды недели
    func weeklyWaveCleared(_ wave: Int) {
        guard let weekly, sendsWeekly else { return }
        recordWeekly()
        let coins = weekly.claimRewards(clearedWave: wave, data: &ProgressionStore.data)
        ProgressionStore.saveNow()
        guard coins > 0 else { return }
        hud.showBanner(L("WEEKLY REWARD! +%d", coins), color: DialogOverlay.gold, duration: 2.5)
        SFXManager.shared.play(.levelup)
        Haptics.success()
    }

    /// Полигон, задания DEV-панели и бот замера результатов не пишут
    private var sendsWeekly: Bool {
        #if DEBUG
        if Bench.bot != nil || Self.benchSeconds != nil { return false }
        #endif
        return tracksTelemetry
    }

    /// Строка на экране поражения вместо «Дожил до волны N»
    var weeklySummary: String? {
        guard let weekly else { return nil }
        let best = WeeklyRunState.current(ProgressionStore.data, week: weekly.week).best ?? 0
        return L("Wave %d · %d points · week's best %d", waves.wave, weeklyPoints, max(best, weeklyPoints))
    }
}
