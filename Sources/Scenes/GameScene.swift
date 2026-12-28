import SpriteKit

/// Забег 2.0.1: волны (WaveSystem), биом по волне, игрок со статами из Armory и
/// экипировки, автострельба, навыки-расходники, рывок, лут и экипировка с врагов,
/// босс каждые 10 волн, пауза / настройки / инвентарь / DEV-меню, смерть.
/// Логика сущностей — в компонентах, сцена оркестрирует и владеет списками.
final class GameScene: SKScene {

    enum State {
        case playing
        /// Герой падает замертво: мир не заморожен (эффекты доигрывают), но никто не действует
        case dying
        /// Мир заморожен под оверлеем (пауза, инвентарь, победа над боссом, выбор класса)
        case overlay
        case gameOver
    }

    // MARK: Мир

    let worldNode = SKNode()
    let cameraNode = SKCameraNode()
    /// Отдаление камеры: как в 2.0.1; в портрете iPad — та же видимая площадь мира, что на iPhone
    lazy var cameraZoom: CGFloat = {
        let zoom = ScreenLayout.cameraZoom(size, base: GameConfig.cameraZoom)
        #if DEBUG
        // `-demoZoom 1.5` — камера ближе (кадры для App Store: игра рисует крупнее сама, без размытия)
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-demoZoom"), i + 1 < args.count, let k = Double(args[i + 1]), k > 0 {
            return zoom / CGFloat(k)
        }
        #endif
        return zoom
    }()
    var biome: Biome

    var player: PlayerEntity!
    var background: BackgroundManager!
    var props: PropsManager!
    var hud: HUDNode!
    /// Туман, частицы, виньетка, кровь на земле
    var ambience: WorldAmbience!
    let joystick = VirtualJoystick()
    var waves: WaveSystem
    var damageNumbers: DamageNumberPool!

    let playerClass: PlayerClass?
    let startWave: Int

    // MARK: Состояние забега

    var state: State = .playing
    private var lastUpdateTime: TimeInterval = 0
    var elapsed: TimeInterval = 0
    var kills = 0
    /// Кадры ближайших волн готовятся заранее (Prewarm)
    let prewarm = Prewarm()
    var runCoins = 0
    var godMode = false

    var enemies: [EnemyEntity] = []
    var bosses: [BossEntity] = []
    var projectiles: [ProjectileEntity] = []
    private var projectilePool: [ProjectileEntity] = []
    var drops: [DropEntity] = []
    /// Спутник героя (`companions.json`); nil — нет или задание дня
    var companion: CompanionNode?
    var worldEffects: [WorldEffect] = []
    /// Особые атаки врагов (огонь беса, луч кристального, граната механического)
    var enemyAttacks: EnemyAttacks?
    /// Плевки spitter'ов (`spitterProjectiles`)
    /// `homing` — огоньки ведьмы: на сколько радиан в секунду снаряд поворачивает к герою (0 — летит прямо)
    var enemyShots: [(node: SKNode, velocity: CGVector, life: TimeInterval, damage: Int, splash: String?,
                              homing: CGFloat, origin: DamageOrigin?)] = []
    /// Тела для некроманта (2.1): кто, где и когда умер; старше 15 с и сверх 40 — забываются
    var corpses: [(type: EnemyType, position: CGPoint, time: TimeInterval)] = []
    /// Лужи ведьмы (живых не больше 4) и лёд ледяных (не больше 6) — старые уступают место новым
    var poisonPuddles: [ToxicCloudHazard] = []
    var iceSlicks: [IceSlickHazard] = []
    /// Последняя вспышка выстрела — у дробовиков и миниганов не рисуем по вспышке на каждую дробину
    private var lastMuzzleFlash: TimeInterval = 0

    var allTargets: [DamageableTarget] {
        var targets: [DamageableTarget] = enemies
        targets.append(contentsOf: bosses as [DamageableTarget])
        if let nests = encounter?.nests { targets.append(contentsOf: nests as [DamageableTarget]) }
        return targets
    }

    /// Что бьётся, кроме целей героя: ящики (в них он стреляет, когда рядом нет врагов) и преграда тайника (в неё не
    /// целится никогда — иначе выдал бы секрет сам)
    var breakables: [DamageableTarget] {
        guard let cover = encounter?.cover else { return props.crates }
        return props.crates + [cover]
    }

    /// Задача, гость или тайник этой волны (`GameScene+Encounters`)
    var encounter: Encounter?
    /// Мини-карта, в которой сейчас герой (`GameScene+Dungeon`): волна на это время замерла
    var dungeon: Dungeon? { didSet { player?.barsOverWalls = dungeon != nil } }

    // MARK: Оружие, навыки, рывок

    var weaponLoadout: [WeaponType] = [.starting]
    var weaponIndex = 0
    var abilitySlots: [AbilitySlot] = []
    var dashCooldownRemaining: TimeInterval = 0
    /// Сочетания, взрывы убитых и реакции этого забега (`GameScene+Run`)
    var runCombat = RunCombat()

    // MARK: Оверлеи и тексты

    var overlay: SKNode?
    /// Урон по игроку копится и показывается суммой (`playerDamageAccumulator`)
    private var playerDamageAccumulator = 0
    private var playerDamageTextCooldown: TimeInterval = 0
    var dodgeTextCooldown: TimeInterval = 0
    var inventoryFullTextCooldown: TimeInterval = 0
    private var supportTimer: TimeInterval = GameRules.current.drops.supportCrate.everySeconds
    /// Разброс монет с земли (`coins.drop` пакета)
    var coinDrop = GameRules.current.coins.drop
    /// Что даёт ящик патронов (`drops.ammo` пакета)
    var ammoDrop = GameRules.current.drops.ammo
    /// Усиления за пропущенные волны (`perkChoice.catchUp` пакета)
    var catchUpRule = GameRules.current.perkChoice?.catchUp
    /// Случайные фоновые рыки (`enemies.json` → `roars`, `ambientRoarCooldown`)
    private var ambientRoarTimer: TimeInterval = 6

    // MARK: Туториал

    var tutorialLabel: SKLabelNode?
    var tutorialStage = 0

    // MARK: Инициализация

    /// startWave — с какой волны начать (QUICK PLAY — с максимальной, Armory — выбранная)
    /// Ежедневное испытание: свой ствол, правило и цель (`DailyChallenge`); nil — обычный забег
    let daily: DailyChallenge?
    /// Забег недели (`WeeklyRun`, `GameScene+Weekly`); nil — обычный забег или задание дня
    let weekly: WeeklyRun?
    /// Лучший результат недели до этого забега: лучше него — строка цели зеленеет
    lazy var weeklyBestAtStart = weekly.flatMap { WeeklyRunState.current(ProgressionStore.data, week: $0.week).best } ?? 0
    /// Герой недели вместо прогресса игрока: прокачка, навыки с зарядами, оружие. nil — герой свой
    var kit: ProgressionData?
    var dailyWon = false
    /// Прогресс задачи дня (волны, убийства, элита, босс) и время, оставшееся на задачу «на время»
    var dailyProgress = 0
    var dailyTimeLeft: TimeInterval = 0
    /// Боссов убито за забег (для истории)
    var runBosses = 0

    /// Усиления, цель забега — переходят в новую сцену после «Продолжить» (`RunState`)
    let run: RunState
    #if DEBUG
    private static var demoPerksGiven = false
    /// DEV-панель: враги вызываются элитными
    var devElite = false
    /// Задание дня запущено из DEV-панели: награда показывается, но не начисляется (сохранение, серия дней
    /// и недельные задания не трогаются) — проверять задания можно сколько угодно раз в день
    var devSandbox = false
    /// Кнопка DEV в HUD (`DevPanelOverlay.hudButton`)
    var devHUDButton: GameButton?
    /// Сцен забега с запуска процесса: `-demoDev` — сценарий для первой, `-demoDev2` — для второй (после перехода)
    static var devSceneCount = 0
    /// Настройки запуска задания из DEV-панели (между сценами)
    static var devMissionRule: DailyChallenge.Rule?
    static var devMissionWeapon: WeaponType?
    static var devMissionBoss: BossType = BossType.rotation[0]
    /// Бессмертие из DEV-панели переживает смену сцены (переход на волну, смена класса, задание)
    static var devGod = false
    /// Метка «SANDBOX / NOT SAVED» под кнопкой DEV — в полигоне (`Sandbox`)
    var sandboxLabel: SKLabelNode?
    #endif
    /// Серия убийств: сбрасывается через `comboWindow` без убийства
    var combo = 0
    var comboTimer: TimeInterval = 0
    static let comboWindow: TimeInterval = 3
    /// Накопленное за забег и ещё не записанное в сохранение (пишется в конце волны и забега, а не на
    /// каждое убийство — иначе сохранение перекодировалось бы каждый кадр боя)
    var pendingWeaponKills: [String: Int] = [:]
    /// Убийства по видам для бестиария (`ProgressionData.enemyKills`), сбрасываются в flushMeta
    var pendingBestiary: [String: Int] = [:]
    var pendingKills = 0
    var pendingElites = 0
    var pendingBosses = 0
    var pendingCoins = 0
    var bloodlustCounter = 0

    init(size: CGSize, startWave: Int, daily: DailyChallenge? = nil, run: RunState = RunState(), weekly: WeeklyRun? = nil) {
        self.daily = daily
        self.run = run
        self.weekly = weekly
        kit = weekly?.hero
        if let weekly { run.seed = weekly.seed }
        #if DEBUG
        // `-demoPerks heavyRounds,heavyRounds,chain` — усиления в первом забеге процесса
        // (проверка окна «Волна заново»: после перезапуска их уже нет)
        let args = ProcessInfo.processInfo.arguments
        if !Self.demoPerksGiven, let i = args.firstIndex(of: "-demoPerks"), i + 1 < args.count {
            Self.demoPerksGiven = true
            run.perks = args[i + 1].split(separator: ",").compactMap { id in
                if RunPerk(rawValue: String(id)) == nil { print("[demoPerks] нет усиления «\(id)»") }
                return RunPerk(rawValue: String(id))
            }
        }
        #endif
        self.startWave = max(1, startWave)
        self.playerClass = weekly == nil ? ProgressionStore.playerClass : weekly?.playerClass
        self.biome = Self.biome(wave: self.startWave, daily: daily)
        self.waves = WaveSystem(startWave: self.startWave, seed: run.seed)
        self.waves.enemyWeights = biome.enemies ?? [:]
        super.init(size: size)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    #if DEBUG
    /// `-demoFrameLog`: каждый кадр после физики — время кадра, герой в мире и на экране, кадр анимации
    static let logFrames = ProcessInfo.processInfo.arguments.contains("-demoFrameLog")
    private var frameLogTime: TimeInterval = 0

    /// `-demoHide shapes,labels,bg,props,hud,fx` — поиск подвисаний на телефоне: что убрать из отрисовки
    private static let demoHide: Set<String> = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-demoHide"), i + 1 < args.count else { return [] }
        return Set(args[i + 1].split(separator: ",").map(String.init))
    }()

    private func applyDemoHide() {
        let hide = Self.demoHide
        guard !hide.isEmpty, Int(elapsed * 4) != Int((elapsed - frameDt) * 4) else { return }
        if hide.contains("hud") { hud.isHidden = true }
        enumerateChildNodes(withName: "//*") { node, _ in
            if hide.contains("shapes"), node is SKShapeNode { node.isHidden = true }
            if hide.contains("labels"), node is SKLabelNode { node.isHidden = true }
            if hide.contains("bg"), node.zPosition == GameConfig.Z.background { node.isHidden = true }
            if hide.contains("props"), node.zPosition == GameConfig.Z.props || node.zPosition == GameConfig.Z.obstacles { node.isHidden = true }
            if hide.contains("fx"), node.zPosition >= GameConfig.Z.effects, node.zPosition < GameConfig.Z.hud { node.isHidden = true }
        }
    }

    private func debugFrameLog() {
        applyDemoHide()
        guard Self.logFrames, state == .playing else { return }
        let now = CACurrentMediaTime()
        let dt = frameLogTime == 0 ? 0 : now - frameLogTime
        frameLogTime = now
        print(String(format: "FRAME %.4f dt=%.1f px=%.1f cx=%.1f sx=%.1f flip=%d ", now, dt * 1000,
                     player.position.x, cameraNode.position.x, player.position.x - cameraNode.position.x,
                     player.debugSpriteLeft ? 1 : 0) + player.debugFrame)
    }
    #endif

    override func didMove(to view: SKView) {
        Telemetry.screen("game")
        // Баррикады прошлой сцены (выход посреди забега) — не в счёт
        Siege.clear()
        backgroundColor = .black
        physicsWorld.gravity = .zero
        MusicManager.shared.play(.game)

        addChild(worldNode)
        camera = cameraNode
        addChild(cameraNode)
        // Мир отдалён, как в 2.0.1; HUD и джойстик — дети камеры, масштаб на них не действует
        cameraNode.setScale(cameraZoom)
        cameraNode.addChild(joystick)
        viewInsets = view.safeAreaInsets
        installHUD()
        ambience = WorldAmbience(camera: cameraNode, world: worldNode, sceneSize: size, biome: biome.name,
                                 z: GameConfig.Z.hud - 20)

        background = BackgroundManager(biome: biome.name, worldNode: worldNode)
        props = PropsManager(biome: biome, worldNode: worldNode)
        wire(props)
        // Иконки лута (монеты, аптечка, патроны, сундук, ящик) — при входе в забег, а не при первом
        // выпадении посреди боя (-demoHitchLog: кадр 41 мс на support/credit_crate и ammo_box)
        for name in ["credit_crate", "ammo_box", "medkit"] { _ = AssetStore.texture(.support, name) }
        for name in ["buff_chest", "buff_chest_open", "crate"] { _ = AssetStore.texture(.props, name) }
        damageNumbers = DamageNumberPool(worldNode: worldNode)

        // Лоадаут оружия из Armory (минимум один ствол)
        weaponLoadout = hero.weaponLoadout.compactMap(WeaponType.init(rawValue:))
        // Продолженный забег — со своим оружием: лоадаут Арсенала мог поменяться
        if let resumed = run.resumed {
            weaponLoadout = resumed.weapons.compactMap(WeaponType.init(rawValue:))
            weaponIndex = weaponLoadout.indices.contains(resumed.weaponIndex) ? resumed.weaponIndex : 0
        }
        if weaponLoadout.isEmpty { weaponLoadout = [.starting] }
        weaponLoadout = WeaponEvolution.apply(run.evolved, to: weaponLoadout)
        // Испытание дня — с одним стволом дня, даже если он ещё не куплен
        if let daily {
            weaponLoadout = [daily.weapon]
            switch daily.rule {
            case .swarm: waves.batchMultiplier = 2
            case .eliteHunt: waves.eliteMultiplier = 3
            case .rush: waves.speedMultiplier = 1.25
            case .glassCannon: break
            }
            // Боссов в задании нет, кроме босса дня; на охоте за элитой она выходит чаще
            waves.bossWaves = false
            switch daily.goal {
            case .boss(let boss): waves.forceBoss(boss, warmup: DailyChallenge.bossWarmup)
            case .elites: waves.eliteMultiplier = max(waves.eliteMultiplier, 3)
            default: break
            }
            dailyTimeLeft = daily.goal.timeLimit ?? 0
        }

        player = PlayerEntity(playerClass: playerClass, weapon: weaponLoadout[weaponIndex])
        player.weapon.masteryKills = kit?.weaponKills
        player.position = .zero
        player.onDeath = { [weak self] in self?.gameOver() }
        player.onDodge = { [weak self] in self?.showDodge() }
        player.onShield = { [weak self] in self?.showShieldBlock() }
        player.onHurt = { [weak self] amount in self?.playerDamageAccumulator += amount }
        player.weapon.targetProvider = { [weak self] in self?.allTargets ?? [] }
        player.weapon.fallbackTargetProvider = { [weak self] in self?.props.crates ?? [] }
        ProjectileEntity.onDamageDealt = { [weak self] amount in self?.player.didDealDamage(amount) }
        player.weapon.fireProjectile = { [weak self] origin, angle, spec in
            self?.launchProjectile(from: origin, angle: angle, spec: spec)
        }
        worldNode.addChild(player)
        enemyAttacks = EnemyAttacks(world: worldNode, player: player, wave: { [weak self] in self?.waves.wave ?? 1 },
                                      burst: { [weak self] effect, point, radius, color in
                                          self?.burst(effect, at: point, radius: radius, color: color)
                                      })
        refreshField()
        recomputeStats()
        player.heal(player.maxHP)
        if let resumed = run.resumed { player.restore(hp: resumed.hp) }
        installCompanion()

        installAbilities()
        hud.installWeaponSlots(weaponLoadout)
        hud.setCurrentWeaponSlot(weaponIndex)

        waves.onWaveStarted = { [weak self] wave in self?.waveStarted(wave) }
        waves.onBossIntro = { [weak self] in
            self?.hud.showBanner(L("BOSS IS COMING..."), color: SKColor(red: 1, green: 0.3, blue: 0.25, alpha: 1))
            Self.playRoar(GameContent.current.bossRoars)
        }
        waves.onSpawnBoss = { [weak self] type in self?.spawnBoss(type) }
        waves.onSpawnMiniBoss = { [weak self] type in self?.spawnBoss(type) }
        // Зомби не появляются внутри крупных препятствий
        waves.isBlocked = { [weak self] point in self?.props.isBlocked(point) ?? false }
        waves.onWaveCompleted = { [weak self] wave, wasBoss in self?.waveCompleted(wave, wasBoss: wasBoss) }
        if isOwnRun { ProgressionStore.reachWave(startWave) }
        PerfLog.startRun()
        prewarm.schedule(wave: startWave, hero: player.woundedFolders)
        #if DEBUG
        // `-demoLowHP` — 25% здоровья (окровавленный вид героя)
        if ProcessInfo.processInfo.arguments.contains("-demoLowHP") { player.debugSetHP(player.maxHP / 4) }
        if let i = ProcessInfo.processInfo.arguments.firstIndex(of: "-demoObstacle"),
           i + 1 < ProcessInfo.processInfo.arguments.count {
            props.debugPlaceObstacle(ProcessInfo.processInfo.arguments[i + 1], near: player.position, worldNode: worldNode)
        }
        if ProcessInfo.processInfo.arguments.contains("-demoNavTest") { startNavTest() }
        if ProcessInfo.processInfo.arguments.contains("-demoCrates") {
            props.debugPlaceCrates(around: player.position, worldNode: worldNode)
        }
        // `-demoChop` — срубаемые деревья биома вокруг героя (рубка, «TIMBER!»)
        if ProcessInfo.processInfo.arguments.contains("-demoChop") {
            props.debugPlaceChoppables(around: player.position, worldNode: worldNode)
        }
        // `-demoBuff regeneration` — бафф из сундука сразу на старте
        if let i = ProcessInfo.processInfo.arguments.firstIndex(of: "-demoBuff"),
           i + 1 < ProcessInfo.processInfo.arguments.count,
           let buff = PlayerBuff(rawValue: ProcessInfo.processInfo.arguments[i + 1]) {
            player.grant(buff, duration: PlayerBuff.chestDuration)
        }
        if ProcessInfo.processInfo.arguments.contains("-demoChest") {
            // С `-demoStand` сундук сразу у ног — герой подбирает его на месте (проверка открытия)
            let dx: CGFloat = ProcessInfo.processInfo.arguments.contains("-demoStand") ? 26 : 120
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                guard let self else { return }
                self.addDrop(DropEntity(kind: .buffChest, position: CGPoint(x: self.player.position.x + dx,
                                                                           y: self.player.position.y)))
            }
        }
        #endif

        cameraNode.position = player.position
        background.update(visibleRect: cameraVisibleRect())
        props.update(visibleRect: cameraVisibleRect())
        NavField.shared.reset()
        refreshHUD()

        startTutorialIfNeeded()
        InventoryStore.onCollectionReward = { [weak self] coins in
            self?.hud.showBanner(L("SET COLLECTED! +%d", coins), color: DialogOverlay.gold, duration: 2.5)
        }
        // Цель забега — одна на забег (после «Продолжить» та же, `RunState`)
        if run.goal == nil, isOwnRun {
            var rng = SystemRandomNumberGenerator()
            run.goal = RunGoal.make(startWave: startWave, using: &rng)
        }
        if let daily {
            run(.sequence([.wait(forDuration: 1.7), .run { [weak self] in
                self?.hud.showBanner(L("DAILY: %@", daily.rule.title), color: DialogOverlay.gold, duration: 2.5)
            }]))
        }
        if weekly != nil {
            run(.sequence([.wait(forDuration: 1.7), .run { [weak self] in
                self?.hud.showBanner(L("WEEKLY RUN"), color: DialogOverlay.gold, duration: 2.5)
            }]))
        }
        let newRun = run.firstWave == nil
        if newRun {
            run.firstWave = startWave
            run.catchUp = catchUpForNewRun()
            // Прежний незаконченный забег на этом кончается
            if savesRun { RunSaveStore.abandon() }
        }
        if tracksTelemetry {
            if newRun {
                ReviewPrompt.runStarted(finished: RunHistory.records.runs)
                Telemetry.runStart(wave: startWave, classID: playerClass?.rawValue, daily: daily != nil,
                                   weapons: weaponLoadout.count, runsBefore: RunHistory.records.runs, companion: companion?.def.id,
                                   weekly: weekly != nil)
            }
            Telemetry.waveStart(wave: startWave, classID: playerClass?.rawValue, daily: daily != nil, weekly: weekly != nil)
        }
        // Первая волна забега идёт сразу, без `onWaveStarted` — событие для неё бросаем здесь
        startWaveEvents(startWave)
        run.resumed = nil
        saveRun()
        // Комикс-вступление перед первым забегом (если пакет его задал), затем — название карты
        run(.sequence([.wait(forDuration: 0.35), .run { [weak self] in self?.presentStory(StoryStore.startScene) }]))
        // Название карты в начале забега (если пакет его задал) — чуть погодя, когда сцена уже на экране
        run(.sequence([.wait(forDuration: 0.6), .run { [weak self] in self?.announceMap() }]))
        run(.sequence([.wait(forDuration: 1.2), .run { [weak self] in self?.announceField() }]))
        #if DEBUG
        applySandboxOnStart()
        refreshDevHUDButton()
        runDevScriptIfRequested()
        // `-demoSpawnMenu` — DEV-панель сразу на старте (проверка раскладки), `-demoDevTab loot` — на этой вкладке
        if ProcessInfo.processInfo.arguments.contains("-demoSpawnMenu") {
            let args = ProcessInfo.processInfo.arguments
            let tab = args.firstIndex(of: "-demoDevTab").flatMap { $0 + 1 < args.count ? DevPanelOverlay.Tab(rawValue: args[$0 + 1]) : nil }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.presentDevPanel(fromPause: false, tab: tab) }
        }
        if ProcessInfo.processInfo.arguments.contains("-demoGod") || Self.devGod { godMode = true }
        if ProcessInfo.processInfo.arguments.contains("-demoBoss") { waves.skipSpawning() }
        startZooIfRequested()
        #endif

        finishPendingChoices()
        // Карточки первого выбора — в запись: закрыть игру под окном их не перемешает
        if run.catchUp != nil { saveRun() }

        NotificationCenter.default.addObserver(
            self, selector: #selector(appWillResignActive),
            name: UIApplication.willResignActiveNotification, object: nil
        )
    }

    @objc private func appWillResignActive() {
        if state == .playing { presentPause() }
        if savesRun { flushMeta() }
        saveRun()
        ProgressionStore.saveNow()
    }

    static func abilityCooldown(_ type: AbilityType, skillId: String, reduction: CGFloat) -> TimeInterval {
        max(0.2, (SkillDef.named(skillId)?.cooldown ?? type.cooldown) * (1 - Double(reduction)))
    }

    // MARK: Пул снарядов

    func launchProjectile(from origin: CGPoint, angle: CGFloat, spec: ShotSpec) {
        let projectile = projectilePool.popLast() ?? ProjectileEntity()
        projectile.configure(position: origin, angle: angle, spec: spec)
        if spec.look?.muzzleFlash ?? true, lastUpdateTime - lastMuzzleFlash > 0.06 {
            lastMuzzleFlash = lastUpdateTime
            // Вспышка — сразу перед дулом (снаряд уже вылетает из дула ствола в руках)
            VFX.play("hits", anim: "muzzle", at: CGPoint(x: origin.x + cos(angle) * 8, y: origin.y + sin(angle) * 8),
                     extent: 40, in: worldNode, rotation: angle)
        }
        worldNode.addChild(projectile)
        projectiles.append(projectile)
    }

    // MARK: Игровой цикл

    override func update(_ currentTime: TimeInterval) {
        let rawDt = lastUpdateTime == 0 ? 0 : currentTime - lastUpdateTime
        // Время мира: не больше 1/30 с за кадр и медленнее в ключевые моменты (`SlowMotion`)
        let frameTime = min(rawDt, 1.0 / 30.0)
        let worldRuns = state == .dying || (state == .playing && hitStopRemaining <= 0)
        let timeScale = worldRuns ? slowMotion.advance(frameTime) : 1
        let dt = frameTime * timeScale
        worldNode.speed = CGFloat(timeScale)
        frameDt = dt
        lastUpdateTime = currentTime
        perfRawDt = rawDt
        PerfLog.beginFrame()
        #if DEBUG
        // `-demoStall`: подвисание 90 мс раз в 2 с — как на телефоне автора (проверка рывков после него)
        if Self.demoStall, state == .playing, Int(elapsed / 2) != Int((elapsed - dt) / 2) { usleep(90_000) }
        #endif
        if state == .dying {
            // Пули и эффекты долетают, камера следит за падающим героем; враги и герой не действуют
            updateProjectilesAndEffects(dt)
            updateCameraAndHUD(dt)
            return
        }
        guard state == .playing else {
            // SKView снимает паузу при возврате приложения из фона —
            // мир под оверлеем должен остаться замороженным
            if !worldNode.isPaused { setWorldFrozen(true) }
            return
        }
        // Заморозка кадра при сильном ударе: мир стоит, HUD живёт
        if hitStopRemaining > 0 {
            hitStopRemaining -= rawDt
            if hitStopRemaining <= 0 { setWorldFrozen(false) }
            return
        }
        // Физика шагает тем же ограниченным временем, что и логика (не больше 1/30 с за кадр).
        // Иначе после подвисания телефона на 60–100 мс физика догоняла всё время разом, и герой
        // прыгал вперёд на 5–6 шагов за кадр (запись автора: 41–48 px за кадр вместо 7–8)
        physicsWorld.speed = rawDt > dt ? CGFloat(dt / rawDt) : 1
        slowNearDeath()
        elapsed += dt
        #if DEBUG
        Bench.time += dt
        // `-demoHitchLog`: кадры дольше 25 мс и сколько файлов в них читалось с диска
        if Self.logHitches {
            if rawDt > 0.025 {
                print("HITCH t=\(String(format: "%.1f", elapsed)) dt=\(Int(rawDt * 1000))ms loads=\(AssetStore.loadsSinceReset) loadMs=\(Int(AssetStore.loadMsSinceReset)) enemies=\(enemies.count) \(AssetStore.loadedNames.prefix(4).joined(separator: ","))")
            }
            AssetStore.loadedNames.removeAll()
            AssetStore.loadsSinceReset = 0
            AssetStore.loadMsSinceReset = 0
        }
        // `-demoBench <сек>`: замер баланса — через N секунд печатаем убийства и толпу вокруг героя
        if let bench = Self.benchSeconds, Bench.time >= bench, Bench.time - dt < bench {
            for mini in bosses where mini.type.isMini {
                print("BENCHMINI left t=\(Int(Bench.time)) type=\(mini.type.rawValue) hp=\(mini.hp)/\(mini.maxHP)")
            }
            for boss in bosses where !boss.type.isMini { Self.benchLog("BOSSHP type=\(boss.type.rawValue) hp=\(boss.hp)/\(boss.maxHP)") }
            let near = enemies.filter { hypot($0.position.x - player.position.x, $0.position.y - player.position.y) < 400 }.count
            let s = player.stats
            Self.benchLog("BENCH weapon=\(player.weapon.type.rawValue) wave=\(waves.wave) seconds=\(Int(bench)) kills=\(run.kills + kills) alive=\(enemies.count) near=\(near) dmg=\(String(format: "%.2f", player.effectiveDamageMult)) rate=\(String(format: "%.2f", player.effectiveFireRateMult)) crit=\(String(format: "%.2f", s.critChance)) hp=\(s.maxHP) armor=\(Int(s.armor)) dodge=\(String(format: "%.2f", s.dodgeChance)) hits=\(player.benchHits) dodges=\(player.benchDodges) raw=\(player.benchRawDamage) taken=\(player.benchTakenDamage) reload=\(String(format: "%.1f", benchReloadSeconds)) ammoBoxes=\(benchAmmoBoxes) coins=\(runCoins) drops=\(drops.count) pickup=\(Int(s.pickupRadius)) screams=\(benchScreams) src=\(benchSources) wall=\(BarricadeEffect.benchAbsorbed)/\(BarricadeEffect.benchBroken) dealt=\(Bench.dealt) \(benchBuild)")
        }
        if Self.benchSeconds != nil, Bench.time < Self.benchSeconds!, player.weapon.isReloading { benchReloadSeconds += dt }
        #endif

        // После каждого шага проверяем состояние: игрок мог умереть посреди кадра
        defer { PerfLog.updateEnd = CACurrentMediaTime() }
        updatePlayer(dt)
        PerfLog.lap("player")
        guard state == .playing else { return }
        updateEnemies(dt)
        PerfLog.lap("enemies")
        guard state == .playing else { return }
        updateProjectilesAndEffects(dt)
        PerfLog.lap("shots")
        guard state == .playing else { return }
        updateRunCombat(dt)
        updateDrops(dt)
        updateCompanion(dt)
        guard state == .playing else { return }
        updateEvents(dt)
        updateEncounter(dt)
        guard state == .playing else { return }
        PerfLog.lap("drops+events")
        updateCameraAndHUD(dt)
        updateMusic(dt)
        PerfLog.lap("hud")
        updateTutorial()
    }

    private var perfRawDt: TimeInterval = 0

    /// Конец кадра: журнал долгих кадров (PerfLog, при включённом SHOW FPS)
    override func didFinishUpdate() {
        #if DEBUG
        debugFrameLog()
        #endif
        guard state == .playing else { return }
        PerfLog.endFrame(rawDt: perfRawDt, elapsed: elapsed,
                         info: "enemies=\(enemies.count) shots=\(projectiles.count) world=\(worldNode.children.count) wave=\(waves.wave)")
    }

    private var hitStopRemaining: TimeInterval = 0
    /// Замедление времени мира и когда последний раз замедлялись на грани гибели
    var slowMotion = SlowMotion()
    var lastNearDeath: TimeInterval = -.greatestFiniteMagnitude
    /// Здоровье было выше края — следующее падение снова замедлит
    var nearDeathArmed = true
    private var hitStopCooldown: TimeInterval = 0

    /// Короткая заморозка мира — вес удара (`MetaStore.hitStop`). Мелкие — не чаще раза в 0,3 с,
    /// чтобы пулемёт не дёргал картинку
    func hitStop(_ duration: TimeInterval, minor: Bool = false) {
        guard MetaStore.hitStop, state == .playing else { return }
        if minor {
            guard elapsed >= hitStopCooldown else { return }
            hitStopCooldown = elapsed + 0.3
        }
        hitStopRemaining = max(hitStopRemaining, duration)
        setWorldFrozen(true)
    }

    func setWorldFrozen(_ frozen: Bool) {
        physicsWorld.speed = frozen ? 0 : 1
        worldNode.isPaused = frozen
    }

    func updatePlayer(_ dt: TimeInterval) {
        player.adrenalineRemaining = max(0, player.adrenalineRemaining - dt)
        player.shoutRemaining = max(0, player.shoutRemaining - dt)
        player.guardRemaining = max(0, player.guardRemaining - dt)
        if godMode { player.invulnerableRemaining = 1 }
        player.tick(deltaTime: dt)
        dashCooldownRemaining = max(0, dashCooldownRemaining - dt)

        var input = moveInput
        #if DEBUG
        if let demo = demoInput() {
            input = demo
            if Int(elapsed / 2) != Int((elapsed - dt) / 2) { player.flashDamage() }
        }
        // `-demoUseSkill` — первый навык лоадаута на 3-й секунде и дальше каждые 12 с (снимки навыков)
        if ProcessInfo.processInfo.arguments.contains("-demoUseSkill"), elapsed >= 3,
           Int((elapsed - 3) / 12) != Int((elapsed - dt - 3) / 12) || (elapsed - dt < 3),
           let slot = abilitySlots.first {
            activate(slot)
        }
        if elapsed >= 3, elapsed - dt < 3, let screen = Self.demoScreen {
            switch screen {
            case "pause": presentPause()
            case "settings": presentSettings()
            case "loot":
                // Стрелки к добыче: вещь, сундук и аптечка за краем экрана
                let p = player.position
                addDrop(DropEntity(kind: .item(ItemGenerator.random(allowed: [.legendary])), position: CGPoint(x: p.x + 1100, y: p.y + 250)))
                addDrop(DropEntity(kind: .buffChest, position: CGPoint(x: p.x - 1000, y: p.y - 150)))
                addDrop(DropEntity(kind: .medkit, position: CGPoint(x: p.x + 200, y: p.y + 800)))
            case "inventory": presentInventory()
            // Вкладки инвентаря: «Герой и баффы» — с парой баффов и ядом, «Сеты»
            case "inventory_hero":
                for buff in PlayerBuff.chestPool.prefix(3) { player.grant(buff, duration: PlayerBuff.chestDuration) }
                player.statuses.apply(.poison, duration: 3)
                presentInventory(tab: .hero)
            case "inventory_sets": presentInventory(tab: .sets)
            case "victory": showBossVictory(boss: BossType.rotation[0], reward: GameRules.current.coins.boss)
            case "class": showClassChoice()
            // Выбор усиления забега, как после босса (`-demoScreen perks`)
            case "perks": showPerkChoice {}
            // Событие между волнами: `event` — случайное, `-demoEventID <id>` — это
            case "event": demoRunEvent()
            // Карточка эволюции: всё нужное первому оружию лоадаута с `evolvesInto` уже взято
            case "evolution": demoEvolution()
            // Развилка специализации: первый ярус (`-demoScreen spec`) или последний (`spec100`), класс забега или первый
            case "spec", "spec100":
                let tiers = ClassSpecs.tiers
                let tier = screen == "spec100" ? tiers[tiers.count - 1] : tiers[0]
                guard let cls = playerClass ?? PlayerClass.allCases.first else { break }
                var options = ClassSpecs.options(cls, tier: tier)
                if options.isEmpty, let first = ClassSpecs.options(cls, tier: tiers[0]).first { options = ClassSpecs.children(of: first) }
                let choice = SpecChoiceOverlay(sceneSize: size, options: options, tier: tier)
                choice.onSelect = { [weak self] _ in self?.dismissOverlay() }
                presentOverlay(choice)
            case "perk": showPerkChoice { [weak self] in self?.showBossVictory(boss: BossType.rotation[0], reward: GameRules.current.coins.boss) }
            case "dead": gameOver()
            default: break
            }
        }
        #endif
        if !player.statuses.canAct { input = .zero }
        // Наледь ледяного (2.1): на ней герой скользит
        player.movement.grip = iceSlicks.contains { $0.holds(player.position) } ? IceSlickHazard.grip : .infinity
        player.movement.input = input
        player.movement.speed = player.effectiveMoveSpeed
        player.face(dx: input.dx)
        player.updateComponents(deltaTime: dt)
    }

    #if DEBUG
    #if DEBUG
    static let logHitches = ProcessInfo.processInfo.arguments.contains("-demoHitchLog")
    static let demoStall = ProcessInfo.processInfo.arguments.contains("-demoStall")
    private var benchReloadSeconds: TimeInterval = 0
    var benchAmmoBoxes = 0
    /// Сколько раз крикун оглушил героя
    var benchScreams = 0
    /// `-demoShots` — кадры для App Store (2.1): без счётчика кадров, подсказок первого забега и кнопки DEV
    static let shotsMode = ProcessInfo.processInfo.arguments.contains("-demoShots")

    #endif

    #endif

    private func updateEnemies(_ dt: TimeInterval) {
        StatusOverlay.beginFrame(area: cameraVisibleRect().insetBy(dx: -90, dy: -90))
        for enemy in enemies { enemy.updateComponents(deltaTime: dt) }
        for boss in bosses { boss.updateComponents(deltaTime: dt) }

        // Мини-босс и идущая задача — среди живых волны: она не закроется, пока они есть
        let minis = bosses.filter(\.type.isMini).count
        let fresh = dungeon != nil ? [] : waves.update(deltaTime: dt, aliveEnemies: enemies.reduce(0) { $0 + ($1.isBonus ? 0 : 1) } + minis + (encounter?.holdsWave == true ? 1 : 0),
                                 bossAlive: bosses.count > minis, visibleRect: cameraVisibleRect(), target: player)
        for enemy in fresh { register(enemy) }

        // Серия убийств гаснет без новых убийств
        if combo > 0 {
            comboTimer -= dt
            if comboTimer <= 0 { combo = 0 }
        }
        hud.setCombo(combo, multiplier: CoinMath.comboMultiplier(combo))
        if let daily, !dailyWon, daily.goal.timeLimit != nil, state == .playing {
            dailyTimeLeft -= dt
            if dailyTimeLeft <= 0 { dailyTimedOut() }
        }
        refreshGoalHUD()
    }

    /// Проход по списку, который меняется прямо во время прохода: мина убивает врага, а от него остаётся облако — ещё один
    /// эффект в том же списке. Внутри `removeAll { … }` это вылет: Swift не даёт менять массив, пока его перебирают.
    /// Добавленное по ходу ждёт следующего кадра; убранное по ходу не обновляется и не возвращается.
    /// Отдаёт отработавшие, уже вынутые из списка
    @discardableResult
    private func sweep<T>(_ list: ReferenceWritableKeyPath<GameScene, [T]>, id: (T) -> SKNode, isDone: (T) -> Bool) -> [T] {
        var done: Set<ObjectIdentifier> = []
        for (index, item) in self[keyPath: list].enumerated() {
            let node = id(item), now = self[keyPath: list]
            // Обычно список не менялся и элемент на своём месте; искать его по всему списку — только после перемен
            let isHere = index < now.count && id(now[index]) === node || now.contains { id($0) === node }
            if isHere, isDone(item) { done.insert(ObjectIdentifier(node)) }
        }
        guard !done.isEmpty else { return [] }
        let isGone = { (item: T) in done.contains(ObjectIdentifier(id(item))) }
        let gone = self[keyPath: list].filter(isGone)
        self[keyPath: list].removeAll(where: isGone)
        return gone
    }

    private func updateProjectilesAndEffects(_ dt: TimeInterval) {
        let targets = allTargets
        // Пули гаснут и о ящики; турели и облака (worldEffects) ящики не трогают
        let crates = breakables
        let shotTargets: [DamageableTarget] = crates.isEmpty ? targets : targets + crates
        // В пул — после прохода: иначе выпущенный по ходу взял бы оттуда снаряд, который ещё числится в списке
        for projectile in sweep(\.projectiles, id: { $0 }, isDone: { !$0.update(deltaTime: dt, targets: shotTargets) }) {
            projectile.removeFromParent()
            projectilePool.append(projectile)
        }
        sweep(\.worldEffects, id: { $0 }, isDone: { effect in
            !effect.tick(deltaTime: dt, targets: targets, player: player) { [weak self] origin, angle, spec in
                self?.launchProjectile(from: origin, angle: angle, spec: spec)
            }
        })
        for slot in abilitySlots { slot.update(deltaTime: dt) }
        updateEnemyShots(dt)
    }

    /// Снаряды героя и врагов — долой (переход в мини-карту и обратно)
    func clearShots() {
        for projectile in projectiles {
            projectile.removeFromParent()
            projectilePool.append(projectile)
        }
        projectiles.removeAll()
        enemyShots.forEach { $0.node.removeFromParent() }
        enemyShots.removeAll()
    }

    private func updateDrops(_ dt: TimeInterval) {
        var collected: [DropEntity] = []
        drops.removeAll { drop in
            switch drop.tick(deltaTime: dt, playerPosition: player.position, magnetRadius: player.stats.pickupRadius) {
            case .keep: return false
            case .expired:
                drop.removeFromParent()
                return true
            case .collected:
                collected.append(drop)
                return true
            }
        }
        for drop in collected {
            if apply(drop: drop) {
                drop.removeFromParent()
            } else {
                // Рюкзак полон — предмет остаётся лежать
                drops.append(drop)
            }
        }
    }

    /// Саппорт-ящик рядом с игроком раз в `drops.supportCrate.everySeconds` (зомби-игра: ~30 с, `support/` в 2.0.1)
    private func updateEvents(_ dt: TimeInterval) {
        // На зачищенном этаже мини-карты ящиков нет: иначе там можно было бы просто стоять и собирать монеты
        if dungeon?.isCleared != true { supportTimer -= dt }
        if supportTimer <= 0 {
            let crate = GameRules.current.drops.supportCrate
            supportTimer = crate.everySeconds
            let angle = CGFloat.random(in: 0..<(2 * .pi))
            let distance = CGFloat.random(in: 200...360)
            addDrop(DropEntity(kind: supply(coins: crate.coins), position: CGPoint(
                x: player.position.x + cos(angle) * distance, y: player.position.y + sin(angle) * distance)))
        }
        ambientRoarTimer -= dt
        if ambientRoarTimer <= 0 {
            ambientRoarTimer = .random(in: 7...14)
            if !enemies.isEmpty { Self.playRoar(GameContent.current.enemyRoars, volume: 0.45) }
        }
        playerDamageTextCooldown -= dt
        dodgeTextCooldown -= dt
        inventoryFullTextCooldown -= dt
        if playerDamageAccumulator > 0, playerDamageTextCooldown <= 0 {
            floatText("-\(playerDamageAccumulator)", at: player.position, color: SKColor(red: 1, green: 0.3, blue: 0.3, alpha: 1))
            playerDamageAccumulator = 0
            playerDamageTextCooldown = 0.4
        }
    }

    private func updateCameraAndHUD(_ dt: TimeInterval) {
        refreshHUD()
    }

    /// Время последнего кадра (ограниченное) — для камеры после физики
    private var frameDt: TimeInterval = 0

    /// Камера — после шага физики, по уже сдвинутому герою (иначе она отставала на кадр, и отставание
    /// менялось с неровными кадрами). Догоняет на 15% за 1/60 с — по времени, а не за кадр:
    /// при 30 к/с отставание то же, герой на экране не уплывает при просадке
    override func didSimulatePhysics() {
        PerfLog.simulateStart = CACurrentMediaTime()
        guard state == .playing || state == .dying else { return }
        holdDungeon()
        let lerp = 1 - pow(0.85, CGFloat(frameDt * 60))
        cameraNode.position = CGPoint(
            x: cameraNode.position.x + (player.position.x - cameraNode.position.x) * lerp,
            y: cameraNode.position.y + (player.position.y - cameraNode.position.y) * lerp
        )
        background.update(visibleRect: cameraVisibleRect())
        props.update(visibleRect: cameraVisibleRect())
        checkHazard(frameDt)
        NavField.shared.update(hero: player.position, world: physicsWorld, propsVersion: props.version, dt: frameDt)
        ambience.update(deltaTime: frameDt, cameraPosition: cameraNode.position, hero: player.position)
        updateAimMarker()
    }

    /// Метка текущей цели оружия — настройка AIM «Метка цели» (по умолчанию выключена)
    var aimMarker: SKNode?

    /// Погода и время суток этой волны (`GameScene+World`)
    var field: [WorldClock.Active] = []
    #if DEBUG
    /// DEV-панель: условия вместо положенных по волне; nil — как положено
    var devField: [String]?
    #endif

    var hazardTimer: TimeInterval = 0
    var lastBossReward = 0

    // MARK: Статы

    /// Статы героя в этом забеге с такой экипировкой (инвентарь сравнивает вещи теми же числами)
    func stats(equipped: [GameItem]) -> PlayerStats {
        let hero = self.hero
        // Герой недели — без вещей, что бы ни было надето
        var stats = PlayerStatsBuilder.build(playerClass: playerClass, upgrades: hero.upgradeLevels, equipped: kit == nil ? equipped : [],
                                             prestige: hero.prestige, classKills: hero.classKills, specs: ClassSpecs.bonus(playerClass, hero))
        // Усиления забега, сочетания и проклятия — с общими потолками пакета (`perkCaps`)
        RunEffects.apply(run.effects + player.field.hero, caps: GameRules.current.perkCaps, to: &stats)
        // «Стеклянная пушка» испытания дня: вдвое меньше здоровья, вдвое больше урона
        if daily?.rule == .glassCannon {
            stats.maxHP = max(1, stats.maxHP / 2)
            stats.damageMult *= 2
        }
        return stats
    }

    /// Пересборка статов: апгрейды Armory + класс + экипировка с сетами
    func recomputeStats() {
        player.apply(stats: stats(equipped: equipped))
        refreshRunCombat()
    }

    /// Отступы экрана (вырезы): для комиксов, которые раскладываются на весь экран
    var viewInsets: UIEdgeInsets = .zero
    /// Время последней смены ствола: защита от двойного тапа (в TS-версии 0.5 с)
    var lastWeaponSwitch: TimeInterval = -1
    /// Какие подписи кнопок геймпада и клавиатуры уже в HUD (`refreshInputHints`)
    var hintsVersion = -1
    /// С какими настройками «Удобства» собран HUD (`reloadHUD`)
    var comfortVersion = 0

    /// Защита от двойного выхода (два пальца на кнопках, тап во время перехода)
    var isExiting = false

    /// Монеты забега уже удвоены за видео
    var coinsDoubled = false

    // MARK: Ввод

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // Кнопки HUD и оверлеев ловят касания сами (GameButton, DashButton)
        guard state == .playing else { return }
        for touch in touches {
            let location = touch.location(in: cameraNode)
            if let button = hud.abilityButtons.first(where: { $0.isTapInside(location) }) {
                activate(button.slot)
                continue
            }
            if let slot = hud.weaponSlot(at: location) {
                switchWeapon(to: slot)
                continue
            }
            // Значки баффов под счётчиком волны — сразу «Герой и баффы» (что подобрал и сколько осталось)
            if hud.isStatusRow(at: location) {
                presentInventory(tab: .hero)
                return
            }
            if hud.weaponBarFrame.contains(location) {
                switchWeapon()
                continue
            }
            if joystick.trackedTouch == nil {
                joystick.begin(touch: touch, at: location)
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { joystick.move(touch: touch, to: touch.location(in: cameraNode)) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { joystick.end(touch: touch) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { joystick.end(touch: touch) }
    }
}
