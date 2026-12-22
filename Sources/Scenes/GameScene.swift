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
    private let cameraNode = SKCameraNode()
    /// Отдаление камеры: как в 2.0.1; в портрете iPad — та же видимая площадь мира, что на iPhone
    private lazy var cameraZoom: CGFloat = {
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
    private var biome: Biome

    var player: PlayerEntity!
    private var background: BackgroundManager!
    var props: PropsManager!
    var hud: HUDNode!
    /// Туман, частицы, виньетка, кровь на земле
    private var ambience: WorldAmbience!
    private let joystick = VirtualJoystick()
    var waves: WaveSystem
    private var damageNumbers: DamageNumberPool!

    let playerClass: PlayerClass?
    private let startWave: Int

    // MARK: Состояние забега

    var state: State = .playing
    private var lastUpdateTime: TimeInterval = 0
    var elapsed: TimeInterval = 0
    var kills = 0
    /// Кадры ближайших волн готовятся заранее (Prewarm)
    private let prewarm = Prewarm()
    private var runCoins = 0
    private var godMode = false

    var enemies: [EnemyEntity] = []
    var bosses: [BossEntity] = []
    private var projectiles: [ProjectileEntity] = []
    private var projectilePool: [ProjectileEntity] = []
    private var drops: [DropEntity] = []
    private var worldEffects: [WorldEffect] = []
    /// Особые атаки врагов (огонь беса, луч кристального, граната механического)
    private var enemyAttacks: EnemyAttacks?
    /// Плевки spitter'ов (`spitterProjectiles`)
    /// `homing` — огоньки ведьмы: на сколько радиан в секунду снаряд поворачивает к герою (0 — летит прямо)
    private var enemyShots: [(node: SKNode, velocity: CGVector, life: TimeInterval, damage: Int, splash: String?,
                              homing: CGFloat)] = []
    /// Тела для некроманта (2.1): кто, где и когда умер; старше 15 с и сверх 40 — забываются
    private var corpses: [(type: EnemyType, position: CGPoint, time: TimeInterval)] = []
    /// Лужи ведьмы (живых не больше 4) и лёд ледяных (не больше 6) — старые уступают место новым
    private var poisonPuddles: [ToxicCloudHazard] = []
    private var iceSlicks: [IceSlickHazard] = []
    /// Последняя вспышка выстрела — у дробовиков и миниганов не рисуем по вспышке на каждую дробину
    private var lastMuzzleFlash: TimeInterval = 0

    var allTargets: [DamageableTarget] {
        var targets: [DamageableTarget] = enemies
        targets.append(contentsOf: bosses as [DamageableTarget])
        return targets
    }

    // MARK: Оружие, навыки, рывок

    var weaponLoadout: [WeaponType] = [.starting]
    var weaponIndex = 0
    var abilitySlots: [AbilitySlot] = []
    private var dashCooldownRemaining: TimeInterval = 0
    /// Сочетания, взрывы убитых и реакции этого забега (`GameScene+Run`)
    var runCombat = RunCombat()

    // MARK: Оверлеи и тексты

    private var overlay: SKNode?
    /// Урон по игроку копится и показывается суммой (`playerDamageAccumulator`)
    private var playerDamageAccumulator = 0
    private var playerDamageTextCooldown: TimeInterval = 0
    private var dodgeTextCooldown: TimeInterval = 0
    private var inventoryFullTextCooldown: TimeInterval = 0
    private var supportTimer: TimeInterval = GameRules.current.drops.supportCrate.everySeconds
    /// Случайные фоновые рыки (`enemies.json` → `roars`, `ambientRoarCooldown`)
    private var ambientRoarTimer: TimeInterval = 6

    // MARK: Туториал

    private var tutorialLabel: SKLabelNode?
    private var tutorialStage = 0

    // MARK: Инициализация

    /// startWave — с какой волны начать (QUICK PLAY — с максимальной, Armory — выбранная)
    /// Ежедневное испытание: свой ствол, правило и цель (`DailyChallenge`); nil — обычный забег
    let daily: DailyChallenge?
    private var dailyWon = false
    /// Прогресс задачи дня (волны, убийства, элита, босс) и время, оставшееся на задачу «на время»
    private var dailyProgress = 0
    private var dailyTimeLeft: TimeInterval = 0
    /// Боссов убито за забег (для истории)
    private var runBosses = 0

    /// Усиления, цель забега — переходят в новую сцену после «Продолжить» (`RunState`)
    let run: RunState
    #if DEBUG
    private static var demoPerksGiven = false
    /// DEV-панель: враги вызываются элитными
    private var devElite = false
    /// Задание дня запущено из DEV-панели: награда показывается, но не начисляется (сохранение, серия дней
    /// и недельные задания не трогаются) — проверять задания можно сколько угодно раз в день
    var devSandbox = false
    /// Кнопка DEV в HUD (`DevPanelOverlay.hudButton`)
    private var devHUDButton: GameButton?
    /// Сцен забега с запуска процесса: `-demoDev` — сценарий для первой, `-demoDev2` — для второй (после перехода)
    private static var devSceneCount = 0
    /// Настройки запуска задания из DEV-панели (между сценами)
    private static var devMissionRule: DailyChallenge.Rule?
    private static var devMissionWeapon: WeaponType?
    private static var devMissionBoss: BossType = BossType.rotation[0]
    /// Бессмертие из DEV-панели переживает смену сцены (переход на волну, смена класса, задание)
    private static var devGod = false
    /// Метка «SANDBOX / NOT SAVED» под кнопкой DEV — в полигоне (`Sandbox`)
    private var sandboxLabel: SKLabelNode?
    #endif
    /// Серия убийств: сбрасывается через `comboWindow` без убийства
    private var combo = 0
    private var comboTimer: TimeInterval = 0
    private static let comboWindow: TimeInterval = 3
    /// Накопленное за забег и ещё не записанное в сохранение (пишется в конце волны и забега, а не на
    /// каждое убийство — иначе сохранение перекодировалось бы каждый кадр боя)
    private var pendingWeaponKills: [String: Int] = [:]
    /// Убийства по видам для бестиария (`ProgressionData.enemyKills`), сбрасываются в flushMeta
    private var pendingBestiary: [String: Int] = [:]
    private var pendingKills = 0
    private var pendingElites = 0
    private var pendingBosses = 0
    private var pendingCoins = 0
    private var bloodlustCounter = 0

    init(size: CGSize, startWave: Int, daily: DailyChallenge? = nil, run: RunState = RunState()) {
        self.daily = daily
        self.run = run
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
        self.playerClass = ProgressionStore.playerClass
        self.biome = Self.biome(wave: self.startWave, daily: daily)
        self.waves = WaveSystem(startWave: self.startWave)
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
        BarricadeEffect.active.removeAll()
        backgroundColor = .black
        physicsWorld.gravity = .zero
        MusicManager.shared.play(.game)

        addChild(worldNode)
        camera = cameraNode
        addChild(cameraNode)
        // Мир отдалён, как в 2.0.1; HUD и джойстик — дети камеры, масштаб на них не действует
        cameraNode.setScale(cameraZoom)
        cameraNode.addChild(joystick)
        // Джойстик в покое: центр ~67 pt от левого края и ~77 pt от низа (IMG_0313)
        joystick.restPosition = CGPoint(x: -size.width / 2 + view.safeAreaInsets.left + 67,
                                        y: -size.height / 2 + 77)
        viewInsets = view.safeAreaInsets
        hud = HUDNode(sceneSize: size, insets: view.safeAreaInsets)
        hud.onPause = { [weak self] in self?.presentPause() }
        hud.onBackpack = { [weak self] in self?.presentInventory() }
        hud.dashButton.onDash = { [weak self] in self?.dash() }
        cameraNode.addChild(hud)
        ambience = WorldAmbience(camera: cameraNode, world: worldNode, sceneSize: size, biome: biome.name,
                                 z: GameConfig.Z.hud - 20)

        background = BackgroundManager(biome: biome.name, worldNode: worldNode)
        props = PropsManager(biome: biome, worldNode: worldNode)
        props.onCrateBroken = { [weak self] point in self?.crateLoot(at: point) }
        props.onTreeFell = { [weak self] from, to, half, damage in self?.treeFell(from: from, to: to, halfWidth: half, damage: damage) }
        // Иконки лута (монеты, аптечка, патроны, сундук, ящик) — при входе в забег, а не при первом
        // выпадении посреди боя (-demoHitchLog: кадр 41 мс на support/credit_crate и ammo_box)
        for name in ["credit_crate", "ammo_box", "medkit"] { _ = AssetStore.texture(.support, name) }
        for name in ["buff_chest", "buff_chest_open", "crate"] { _ = AssetStore.texture(.props, name) }
        damageNumbers = DamageNumberPool(worldNode: worldNode)

        // Лоадаут оружия из Armory (минимум один ствол)
        let progress = ProgressionStore.data
        weaponLoadout = progress.weaponLoadout.compactMap(WeaponType.init(rawValue:))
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

        player = PlayerEntity(playerClass: playerClass, weapon: weaponLoadout[0])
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
        recomputeStats()
        player.heal(player.maxHP)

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
        ProgressionStore.reachWave(startWave)
        PerfLog.startRun()
        prewarm.schedule(wave: startWave)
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
        if run.goal == nil, daily == nil {
            var rng = SystemRandomNumberGenerator()
            run.goal = RunGoal.make(startWave: startWave, using: &rng)
        }
        if let daily {
            run(.sequence([.wait(forDuration: 1.7), .run { [weak self] in
                self?.hud.showBanner(L("DAILY: %@", daily.rule.title), color: DialogOverlay.gold, duration: 2.5)
            }]))
        }
        let newRun = run.firstWave == nil
        if newRun { run.firstWave = startWave }
        if tracksTelemetry {
            if newRun {
                ReviewPrompt.runStarted(finished: RunHistory.records.runs)
                Telemetry.runStart(wave: startWave, classID: playerClass?.rawValue, daily: daily != nil,
                                   weapons: weaponLoadout.count, runsBefore: RunHistory.records.runs)
            }
            Telemetry.waveStart(wave: startWave, classID: playerClass?.rawValue, daily: daily != nil)
        }
        // Первая волна забега идёт сразу, без `onWaveStarted` — событие для неё бросаем здесь
        maybeStartEvent(startWave)
        // Комикс-вступление перед первым забегом (если пакет его задал), затем — название карты
        run(.sequence([.wait(forDuration: 0.35), .run { [weak self] in self?.presentStory(StoryStore.startScene) }]))
        // Название карты в начале забега (если пакет его задал) — чуть погодя, когда сцена уже на экране
        if let title = biome.title {
            run(.sequence([.wait(forDuration: 0.6), .run { [weak self] in
                self?.hud.showBanner(L(title), color: DialogOverlay.gold, duration: 2)
            }]))
        }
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

        NotificationCenter.default.addObserver(
            self, selector: #selector(appWillResignActive),
            name: UIApplication.willResignActiveNotification, object: nil
        )
    }

    @objc private func appWillResignActive() {
        if state == .playing { presentPause() }
        ProgressionStore.saveNow()
    }

    static func abilityCooldown(_ type: AbilityType, skillId: String, reduction: CGFloat) -> TimeInterval {
        max(0.2, (SkillDef.named(skillId)?.cooldown ?? type.cooldown) * (1 - Double(reduction)))
    }

    /// Кнопки навыков: лоадаут из Armory (до трёх в HUD 2.0.1), счётчики — из сохранения
    private func installAbilities() {
        let cdr = player.stats.cooldownReduction
        abilitySlots = ProgressionStore.data.skillLoadout.prefix(4).compactMap { id in
            guard let type = AbilityType(rawValue: id) else { return nil }
            return AbilitySlot(type: type, skillId: id, cooldown: Self.abilityCooldown(type, skillId: id, reduction: cdr))
        }
        hud.installAbilities(abilitySlots)
        refreshSkillCounts()
    }

    func refreshSkillCounts() {
        for button in hud.abilityButtons {
            button.setCount(ProgressionStore.skillCount(button.slot.skillId))
        }
    }

    // MARK: Пул снарядов

    private func launchProjectile(from origin: CGPoint, angle: CGFloat, spec: ShotSpec) {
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
        let dt = min(rawDt, 1.0 / 30.0)
        lastUpdateTime = currentTime
        frameDt = dt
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
        guard state == .playing else { return }
        updateEvents(dt)
        PerfLog.lap("drops+events")
        updateCameraAndHUD(dt)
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

    private func setWorldFrozen(_ frozen: Bool) {
        physicsWorld.speed = frozen ? 0 : 1
        worldNode.isPaused = frozen
    }

    private func updatePlayer(_ dt: TimeInterval) {
        player.adrenalineRemaining = max(0, player.adrenalineRemaining - dt)
        player.shoutRemaining = max(0, player.shoutRemaining - dt)
        player.guardRemaining = max(0, player.guardRemaining - dt)
        if godMode { player.invulnerableRemaining = 1 }
        player.tick(deltaTime: dt)
        dashCooldownRemaining = max(0, dashCooldownRemaining - dt)

        var input = joystick.velocity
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
    /// `-demoNavTest` — проверка обхода и рывка: П-образная стена перед героем, открытая от него;
    /// враги и большой босс идут с той стороны прямо в «карман», через 2 с герой делает рывок в стену
    private func startNavTest() {
        godMode = true
        waves.skipSpawning()
        player.weapon.fireProjectile = { _, _, _ in }
        let o = player.position
        // `-demoNavTest gap` — щель уже тела босса, обход — вокруг; `closed` — кругом только щели
        let args = ProcessInfo.processInfo.arguments
        let closed = args.contains("closed"), gap = closed || args.contains("gap")
        let pocket = [CGRect(x: 90, y: -170, width: 30, height: 340), CGRect(x: 90, y: 140, width: 240, height: 30),
                      CGRect(x: 90, y: -170, width: 240, height: 30)]
        let long: CGFloat = closed ? 1500 : 260
        let slit = [CGRect(x: 260, y: 45, width: 60, height: long), CGRect(x: 260, y: -45 - long, width: 60, height: long)]
        for rect in gap ? slit : pocket {
            let wall = SKSpriteNode(color: SKColor(white: 0.35, alpha: 1), size: rect.size)
            wall.position = CGPoint(x: o.x + rect.midX, y: o.y + rect.midY)
            wall.zPosition = GameConfig.Z.obstacles
            let body = SKPhysicsBody(rectangleOf: rect.size)
            body.isDynamic = false
            body.categoryBitMask = GameConfig.Physics.obstacle
            wall.physicsBody = body
            worldNode.addChild(wall)
        }
        props.debugBumpVersion()
        for i in 0..<6 {
            let enemy = EnemyEntity(type: EnemyType.allCases[0], wave: 1, target: player)
            enemy.position = CGPoint(x: o.x + 520, y: o.y - 100 + CGFloat(i) * 40)
            register(enemy)
        }
        spawnBoss(BossType.rotation[0])
        bosses.last?.position = CGPoint(x: o.x + 640, y: o.y)
        worldNode.run(.sequence([.wait(forDuration: 2), .run { [weak self] in self?.dash() }]))
    }

    /// `-demoZoo walker,runner,swarm` — проверка анимаций врагов: волны не идут, герой не
    /// стреляет (бессмертен), вокруг кольцо врагов этих видов; первые четыре — под статусами
    private func startZooIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-demoZoo"), index + 1 < args.count else { return }
        let names = args[index + 1].split(separator: ",").map(String.init)
        // `elite_<тип>` — элитный враг (аура под ногами)
        let types = names.compactMap { EnemyType(rawValue: $0.hasPrefix("elite_") ? String($0.dropFirst(6)) : $0) }
        let elites = Set(names.filter { $0.hasPrefix("elite_") }.compactMap { EnemyType(rawValue: String($0.dropFirst(6))) })
        // `boss_<тип>` — босс рядом с героем (обычный спавн ставит его за край экрана)
        let bossTypes = names.compactMap { $0.hasPrefix("boss_") ? BossType(rawValue: String($0.dropFirst(5))) : nil }
        guard !types.isEmpty || !bossTypes.isEmpty else { return }
        godMode = true
        waves.skipSpawning()
        // `-demoAura` — ауры обоих баффов героя; `-demoLoot` — четыре вещи на земле вокруг героя
        if args.contains("-demoAura") { player.adrenalineRemaining = 999; player.shoutRemaining = 999 }
        if args.contains("-demoLoot") {
            for i in 0..<4 {
                let angle = CGFloat(i) * .pi / 2 + .pi / 4
                addDrop(DropEntity(kind: .item(ItemGenerator.random()),
                                   position: CGPoint(x: player.position.x + cos(angle) * 140, y: player.position.y + sin(angle) * 140)))
            }
        }
        // `-demoZooShoot` — герой стреляет (проверка снарядов и попаданий), иначе враги живут
        if !args.contains("-demoZooShoot") { player.weapon.fireProjectile = { _, _, _ in } }
        // `-demoAutoSkills` — навыки лоадаута применяются по очереди каждые 2 с (проверка эффектов)
        if args.contains("-demoAutoSkills") {
            var next = 0
            worldNode.run(.repeatForever(.sequence([.wait(forDuration: 2), .run { [weak self] in
                guard let self, !self.hud.abilityButtons.isEmpty else { return }
                let slot = self.hud.abilityButtons[next % self.hud.abilityButtons.count].slot
                next += 1
                self.activate(slot)
            }])))
        }
        // `-demoBossDeath` — боссы из списка по очереди: появился рядом, через 1,5 с погиб, следующий
        if args.contains("-demoBossDeath"), !bossTypes.isEmpty {
            var steps: [SKAction] = []
            for bossType in bossTypes {
                steps.append(.run { [weak self] in
                    guard let self else { return }
                    self.spawnBoss(bossType)
                    self.bosses.last?.position = CGPoint(x: self.player.position.x + 150, y: self.player.position.y + 20)
                    self.bosses.last?.chase.speed = 0
                })
                // Выход (встаёт из останков) + полторы секунды постоять
                steps.append(.wait(forDuration: EnemyEmerge.boss(bossType).duration + 1.5))
                steps.append(.run { [weak self] in
                    guard let boss = self?.bosses.last else { return }
                    boss.takeDamage(boss.hp)
                })
                steps.append(.wait(forDuration: BossDeathScript.script(for: bossType).duration
                                   + BossDeathScript.script(for: bossType).hold + 1.2))
            }
            worldNode.run(.repeatForever(.sequence(steps)))
            return
        }
        for (i, bossType) in bossTypes.enumerated() {
            spawnBoss(bossType)
            bosses.last?.position = CGPoint(x: player.position.x + CGFloat(i * 2 - bossTypes.count + 1) * 260,
                                            y: player.position.y + 280)
        }
        let count = types.count * 2
        for i in 0..<count {
            let angle = CGFloat(i) / CGFloat(count) * .pi * 2
            let enemy = EnemyEntity(type: types[i % types.count], wave: 1, target: player,
                                      isElite: elites.contains(types[i % types.count]))
            enemy.position = CGPoint(x: player.position.x + cos(angle) * 380, y: player.position.y + sin(angle) * 300)
            register(enemy)
            // Первые четыре — под статусами: огонь, лёд, яд, заморозка (анимированные наборы
            // статусов и статичная заморозка); статусы держатся 6 с, потом обычный вид
            let demoStatuses: [StatusKind] = [.burn, .slow, .poison, .frozen]
            if i < demoStatuses.count { enemy.statuses.apply(demoStatuses[i], duration: 6) }
        }
    }

    #if DEBUG
    static let logHitches = ProcessInfo.processInfo.arguments.contains("-demoHitchLog")
    static let demoStall = ProcessInfo.processInfo.arguments.contains("-demoStall")
    private var benchReloadSeconds: TimeInterval = 0
    private var benchAmmoBoxes = 0
    /// Сколько раз крикун оглушил героя
    private var benchScreams = 0
    var benchSources: String {
        player.benchTakenBySource.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ",")
    }
    /// `-demoShots` — кадры для App Store (2.1): без счётчика кадров, подсказок первого забега и кнопки DEV
    static let shotsMode = ProcessInfo.processInfo.arguments.contains("-demoShots")

    var benchTaken: Int { player.benchTakenBySource.values.reduce(0, +) }

    static let benchSeconds: TimeInterval? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-demoBench"), i + 1 < args.count else { return nil }
        return TimeInterval(args[i + 1])
    }()

    /// Строка замера — в консоль и в `Documents/bench.log` (вывод `print` из симулятора не всегда виден)
    static func benchLog(_ line: String) {
        print(line)
        guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = dir.appendingPathComponent("bench.log")
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
    #endif

    static var demoScreen: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-demoScreen"), index + 1 < args.count else { return nil }
        return args[index + 1]
    }

    /// Демо-прогон (`-demoRun`): цикл 5 с — бег вправо, стойка, бег влево, стойка;
    /// `-demoStraight` — бег вправо без остановки (покадровая проверка бега со стрельбой)
    private func demoInput() -> CGVector? {
        guard ProcessInfo.processInfo.arguments.contains("-demoRun"), joystick.trackedTouch == nil else { return nil }
        if ProcessInfo.processInfo.arguments.contains("-demoStraight") { return CGVector(dx: 1, dy: 0) }
        // `-demoCircle` — бег по большому кругу (~0,6 рад/с): грубое подобие живого игрока, который уводит орду
        // за собой (замер ведьмы на поздних волнах, 2.1)
        if ProcessInfo.processInfo.arguments.contains("-demoCircle") {
            let angle = CGFloat(elapsed) * 0.6
            return CGVector(dx: cos(angle), dy: sin(angle))
        }
        // `-demoHunt` — герой бежит к боссу и рубит его, пока достаёт (замер боссов, которые держатся поодаль)
        if ProcessInfo.processInfo.arguments.contains("-demoHunt") {
            guard let boss = bosses.first else { return .zero }
            let dx = boss.position.x - player.position.x, dy = boss.position.y - player.position.y
            let gap = hypot(dx, dy)
            return gap < player.weapon.type.stats.range ? .zero : CGVector(dx: dx / gap, dy: dy / gap)
        }
        // `-demoStand` — герой стоит (проверка декора и эффектов рядом с ним)
        if ProcessInfo.processInfo.arguments.contains("-demoBossDeath")
            || ProcessInfo.processInfo.arguments.contains("-demoStand") { return .zero }
        let t = elapsed.truncatingRemainder(dividingBy: 5)
        switch t {
        case ..<1.6: return CGVector(dx: 1, dy: 0)
        case 2.5..<4.1: return CGVector(dx: -1, dy: 0)
        default: return .zero
        }
    }
    #endif

    private func updateEnemies(_ dt: TimeInterval) {
        for enemy in enemies { enemy.updateComponents(deltaTime: dt) }
        for boss in bosses { boss.updateComponents(deltaTime: dt) }

        // Мини-босс — среди живых волны: она не закроется, пока он жив
        let minis = bosses.filter(\.type.isMini).count
        let fresh = waves.update(deltaTime: dt, aliveEnemies: enemies.reduce(0) { $0 + ($1.isBonus ? 0 : 1) } + minis,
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

    // MARK: Серия, цель забега, мастерство, недельные задания

    /// Убийство игроком: серия, «Жажда крови», счётчики мастерства и заданий, цель забега
    private func countKill(elite: Bool, type: EnemyType) {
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

    private func advanceGoal(by amount: Int, setTo value: Int? = nil) {
        guard let goal = run.goal, !run.goalDone else { return }
        run.goalProgress = value.map { max(run.goalProgress, $0) } ?? run.goalProgress + amount
        guard run.goalProgress >= goal.target else { return }
        run.goalDone = true
        let credited = addCoins(goal.reward)
        hud.showBanner(L("GOAL COMPLETE! +%d", credited), color: DialogOverlay.gold, duration: 2.5)
        SFXManager.shared.play(.levelup)
        Haptics.success()
    }

    private func refreshGoalHUD() {
        if let daily {
            let goal = daily.goal
            var text = goal.hudTitle
            if case .boss = goal {} else { text += "  \(min(dailyProgress, goal.target))/\(goal.target)" }
            if goal.timeLimit != nil, !dailyWon { text += "  " + DailyChallenge.Goal.clock(dailyTimeLeft) }
            hud.setGoal(text, done: dailyWon)
            return
        }
        guard let goal = run.goal else { hud.setGoal(nil, done: false); return }
        let progress = goal.kind == .reachWave ? "" : "  \(min(run.goalProgress, goal.target))/\(goal.target)"
        hud.setGoal(goal.title + progress, done: run.goalDone)
    }

    /// Записать накопленное в сохранение: мастерство ствола и класса (с тостом нового уровня) и
    /// недельные задания. В конце каждой волны и забега
    private func flushMeta() {
        guard !pendingWeaponKills.isEmpty || pendingKills > 0 || pendingBosses > 0 || pendingCoins > 0 else { return }
        // Задание дня на прогресс не влияет: ни мастерства ствола и класса, ни недельных заданий, ни бестиария
        if daily != nil {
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
        ProgressionStore.data = data
        pendingWeaponKills.removeAll()
        pendingBestiary.removeAll()
        pendingKills = 0; pendingElites = 0; pendingBosses = 0; pendingCoins = 0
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

    private func updateProjectilesAndEffects(_ dt: TimeInterval) {
        let targets = allTargets
        // Пули гаснут и о ящики; турели и облака (worldEffects) ящики не трогают
        let crates = props.crates
        let shotTargets: [DamageableTarget] = crates.isEmpty ? targets : targets + crates
        projectiles.removeAll { projectile in
            guard !projectile.update(deltaTime: dt, targets: shotTargets) else { return false }
            projectile.removeFromParent()
            projectilePool.append(projectile)
            return true
        }
        worldEffects.removeAll { effect in
            !effect.tick(deltaTime: dt, targets: targets, player: player) { [weak self] origin, angle, spec in
                self?.launchProjectile(from: origin, angle: angle, spec: spec)
            }
        }
        for slot in abilitySlots { slot.update(deltaTime: dt) }
        updateEnemyShots(dt)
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
        supportTimer -= dt
        if supportTimer <= 0 {
            let crate = GameRules.current.drops.supportCrate
            supportTimer = crate.everySeconds
            let kinds: [DropEntity.Kind] = [.medkit, .ammoBox, .coin(crate.coins)]
            let angle = CGFloat.random(in: 0..<(2 * .pi))
            let distance = CGFloat.random(in: 200...360)
            addDrop(DropEntity(kind: kinds.randomElement()!, position: CGPoint(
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
        let lerp = 1 - pow(0.85, CGFloat(frameDt * 60))
        cameraNode.position = CGPoint(
            x: cameraNode.position.x + (player.position.x - cameraNode.position.x) * lerp,
            y: cameraNode.position.y + (player.position.y - cameraNode.position.y) * lerp
        )
        background.update(visibleRect: cameraVisibleRect())
        props.update(visibleRect: cameraVisibleRect())
        checkHazard(frameDt)
        NavField.shared.update(hero: player.position, world: physicsWorld, propsVersion: props.version, dt: frameDt)
        ambience.update(deltaTime: frameDt, cameraPosition: cameraNode.position)
        updateAimMarker()
    }

    /// Метка текущей цели оружия — настройка AIM «Метка цели» (по умолчанию выключена)
    private var aimMarker: SKNode?

    private func updateAimMarker() {
        guard MetaStore.aimMarker, state == .playing, let target = player.weapon.currentTarget, !target.isDeadTarget else {
            aimMarker?.isHidden = true
            return
        }
        let marker = aimMarker ?? makeAimMarker()
        marker.isHidden = false
        marker.position = target.targetPosition
        let side = max(26, min(90, target.bodyRadius * 2.2))
        marker.setScale(side / 40)
    }

    private func makeAimMarker() -> SKNode {
        let node = SKNode()
        node.zPosition = GameConfig.Z.effects - 1
        // Пульс — на вложенном узле: масштаб самого узла ставится каждый кадр по размеру цели
        let pulse = SKNode()
        node.addChild(pulse)
        let color = SKColor(red: 1, green: 0.35, blue: 0.25, alpha: 0.9)
        // Четыре уголка рамки 40×40: пиксельно, без кольца (кольцо читалось как метка атаки)
        for (sx, sy) in [(-1, -1), (-1, 1), (1, -1), (1, 1)] as [(CGFloat, CGFloat)] {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: sx * 20, y: sy * 10))
            path.addLine(to: CGPoint(x: sx * 20, y: sy * 20))
            path.addLine(to: CGPoint(x: sx * 10, y: sy * 20))
            let corner = SKShapeNode(path: path)
            corner.strokeColor = color
            corner.lineWidth = 3
            corner.lineCap = .square
            pulse.addChild(corner)
        }
        pulse.run(.repeatForever(.sequence([.scale(by: 1.12, duration: 0.35), .scale(by: 1 / 1.12, duration: 0.35)])))
        worldNode.addChild(node)
        aimMarker = node
        return node
    }

    private func refreshHUD() {
        hud.update(hp: player.hp, maxHP: player.maxHP, elapsed: elapsed, kills: kills,
                   coins: ProgressionStore.data.coins)
        hud.setWave(waves.wave, killed: waves.hostilesKilled, total: waves.total)
        hud.updateAmmo(player.weapon.ammo, magazine: player.weapon.effectiveMagazine,
                       reloading: player.weapon.isReloading, progress: player.weapon.reloadProgress,
                       endless: player.weapon.type.def.melee != nil)
        hud.dashButton.setCooldown(remaining: dashCooldownRemaining, total: player.stats.dashCooldown)
        // Миникарта и стрелки — по вкладке SCREEN настроек
        hud.minimap.isHidden = !MetaStore.isOn(.minimap)
        if !hud.minimap.isHidden {
            hud.minimap.update(time: elapsed, center: player.position,
                               enemies: enemies.map(\.position), bosses: bosses.map(\.position))
        }
        let zoom = cameraZoom
        let center = cameraNode.position
        func offset(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - center.x) / zoom, y: (p.y - center.y) / zoom) }
        if MetaStore.isOn(.enemyArrows) {
            let enemyPoints = enemies.lazy.map(\.position) + bosses.map(\.position)
            hud.updateArrows(offsets: enemyPoints.map(offset))
        } else {
            hud.updateArrows(offsets: [])
        }
        hud.updateLootArrows(MetaStore.isOn(.lootArrows) ? lootMarkers().map { (offset($0.position), $0.color) } : [])

        let statusKinds = player.statuses.active.keys.sorted { $0.rawValue < $1.rawValue }
        var buffs: [String] = []
        if player.adrenalineRemaining > 0 { buffs.append("hd_adrenaline") }
        if player.shoutRemaining > 0 { buffs.append("hd_unstoppable") }
        for buff in PlayerBuff.allCases where buff != .adrenaline && player.has(buff) && !buffs.contains(buff.iconName) {
            buffs.append(buff.iconName)
        }
        // Кончающиеся (< 2 с) баффы мигают в HUD
        var expiring: Set<String> = []
        if player.adrenalineRemaining > 0, player.adrenalineRemaining < 2 { expiring.insert("hd_adrenaline") }
        if player.shoutRemaining > 0, player.shoutRemaining < 2 { expiring.insert("hd_unstoppable") }
        for buff in PlayerBuff.allCases where buff != .adrenaline && player.has(buff) && player.remaining(buff) < 2 {
            expiring.insert(buff.iconName)
        }
        for (kind, instance) in player.statuses.active where instance.remaining < 1.5 { expiring.insert(kind.hudIconName) }
        hud.updatePlayerStatuses(statusKinds, extraBuffs: buffs, expiring: expiring)

        if let boss = bosses.first(where: { !$0.type.isMini }) {
            hud.updateBoss(fraction: CGFloat(boss.hp) / CGFloat(boss.maxHP))
        }
    }

    private func cameraVisibleRect() -> CGRect {
        let zoom = cameraZoom
        return CGRect(x: cameraNode.position.x - size.width * zoom / 2,
                      y: cameraNode.position.y - size.height * zoom / 2,
                      width: size.width * zoom, height: size.height * zoom)
    }

    // MARK: Волны

    private func waveStarted(_ wave: Int) {
        // Задание дня на достигнутую волну не влияет
        if daily == nil { ProgressionStore.reachWave(wave) }
        if tracksTelemetry { Telemetry.waveStart(wave: wave, classID: playerClass?.rawValue, daily: daily != nil) }
        prewarm.schedule(wave: wave)
        let newMap = switchBiome(to: Self.biome(wave: wave, daily: daily))
        hud.showBanner(L("Wave %d", wave), duration: 1.5)
        // Название карты — при входе в неё (если пакет его задал)
        if newMap, let title = biome.title {
            hud.showBanner(L(title), color: DialogOverlay.gold, duration: 2)
        }
        if run.goal?.kind == .reachWave { advanceGoal(by: 0, setTo: wave) }
        maybeStartEvent(wave)
    }

    /// Карта волны: задание дня — на своей карте до конца; полигон — на выбранной (`Sandbox.map`)
    private static func biome(wave: Int, daily: DailyChallenge?) -> Biome {
        if let daily { return Biome.forDaily(daily.goal) }
        #if DEBUG
        if Sandbox.isActive, let map = Sandbox.map { return map }
        #endif
        return Biome.forWave(wave)
    }

    /// Другая карта на месте: фон, препятствия (новая раскладка не ставит их на героя), туман и частицы
    /// Ловушки декора (`Biome.Item.hazard`): раз в 0,25 с, пока герой стоит на луже, статус продлевается
    private var hazardTimer: TimeInterval = 0
    private func checkHazard(_ dt: TimeInterval) {
        guard state == .playing else { return }
        hazardTimer -= dt
        guard hazardTimer <= 0 else { return }
        hazardTimer = 0.25
        if let hazard = props.hazard(at: player.position) {
            player.statuses.apply(hazard.kind, duration: hazard.duration)
        }
    }

    @discardableResult
    private func switchBiome(to newBiome: Biome) -> Bool {
        guard newBiome.name != biome.name else { return false }
        biome = newBiome
        waves.enemyWeights = newBiome.enemies ?? [:]
        background.setBiome(newBiome.name)
        props.removeAll()
        props = PropsManager(biome: newBiome, worldNode: worldNode, clearPoint: player.position)
        props.onCrateBroken = { [weak self] point in self?.crateLoot(at: point) }
        props.onTreeFell = { [weak self] from, to, half, damage in self?.treeFell(from: from, to: to, halfWidth: half, damage: damage) }
        ambience.apply(biome: newBiome.name)
        return true
    }

    // MARK: События волны

    private enum WaveEvent: String { case golden, ambush, chest }

    /// Редкое событие волны (25% с волны 3; не на боссе и не в испытании дня): золотой враг,
    /// засада или сундук под охраной. Через 2 с после начала волны
    private func maybeStartEvent(_ wave: Int) {
        var forced: WaveEvent?
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        // Замеры и проверки без случайных событий; `-demoEvent golden|ambush|chest` — нужное сразу
        if let i = args.firstIndex(of: "-demoEvent"), i + 1 < args.count { forced = WaveEvent(rawValue: args[i + 1]) }
        if forced == nil, ["-demoBench", "-demoZoo", "-demoNavTest", "-demoStand", "-demoScreen", "-demoBoss"].contains(where: args.contains) { return }
        // В полигоне случайных событий нет (засада на пустой карте мешала бы) — они во вкладке WAVE DEV-панели
        if forced == nil, Sandbox.isActive { return }
        #endif
        guard forced != nil || (daily == nil && !waves.isBossWave && wave >= 3 && Double.random(in: 0..<1) < 0.25) else { return }
        let event = forced ?? [WaveEvent.golden, .ambush, .chest].randomElement()!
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
    private func spawnGoldenEnemy() {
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

    private func goldenEnemyKilled(_ enemy: EnemyEntity) {
        let credited = addCoins(GameRules.current.coins.golden.int(waves.wave))
        floatText("+\(credited)", at: enemy.position, color: DialogOverlay.gold)
        for _ in 0..<6 {
            addDrop(DropEntity(kind: .coin(10), position: CGPoint(x: enemy.position.x + .random(in: -40...40),
                                                                  y: enemy.position.y + .random(in: -40...40))))
        }
        SFXManager.shared.play(.pickupCoin)
        Haptics.success()
    }

    /// Точка на эллипсе вокруг героя не внутри препятствия: перебор углов от заданного (иначе враги
    /// застрял бы в стене и держал волну открытой)
    func eventSpot(radiusX: CGFloat, radiusY: CGFloat, angle: CGFloat = .random(in: 0..<(2 * .pi))) -> CGPoint {
        for step in 0..<16 {
            for scale in [CGFloat(1), 0.75, 0.5] {
                let a = angle + CGFloat(step) * .pi / 8
                let point = CGPoint(x: player.position.x + cos(a) * radiusX * scale, y: player.position.y + sin(a) * radiusY * scale)
                if !props.isBlocked(point, radius: 40) { return point }
            }
        }
        return player.position
    }

    /// Засада: 8 врагов вылезают из земли кольцом вокруг героя
    private func spawnAmbush() {
        hud.showBanner(L("AMBUSH!"), color: SKColor(red: 1, green: 0.35, blue: 0.3, alpha: 1), duration: 2)
        for i in 0..<8 {
            guard let enemy = waves.extraEnemy(target: player) else { continue }
            enemy.position = eventSpot(radiusX: 300, radiusY: 220, angle: CGFloat(i) / 8 * 2 * .pi)
            enemy.wantsEmerge = true
            register(enemy)
        }
    }

    /// Сундук с баффом в стороне под охраной двух элит
    private func spawnGuardedChest() {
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

    /// Задача дня продвинулась (волна, убийство, элита, босс); набрано — награда раз в день и итог
    private func advanceDaily(by amount: Int) {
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
    private func dailyTimedOut() {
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

    private func waveCompleted(_ wave: Int, wasBoss: Bool) {
        #if DEBUG
        if Self.benchSeconds != nil { logBenchWave(wave) }
        #endif
        flushMeta()
        if let daily {
            if case .survive = daily.goal, !wasBoss { advanceDaily(by: 1) }
            return
        }
        if run.waveCleared() { runChanged(healing: false) }
        if wasBoss { checkAchievements() }
        guard wasBoss else { offerAfterWave(wave); return }
        // Победа над боссом: через 2 с (видно «BOSS DEFEATED!» и можно собрать лут) — сначала
        // (один раз) выбор класса, затем «Armory или дальше?»
        // Таймер на worldNode: под паузой/рюкзаком он стоит вместе с миром и не «проскакивает»
        worldNode.run(.sequence([.wait(forDuration: 2), .run { [weak self] in
            guard let self, self.state == .playing else { return }
            // Сначала усиление (1 из 3), потом (один раз) класс, потом «Armory или дальше?»
            self.showPerkChoice(afterBoss: wave) { [weak self] in
                guard let self else { return }
                if !ProgressionStore.data.classSelected {
                    self.showClassChoice()
                } else {
                    // Развилка специализации (после 30-й и 100-й волны), если ещё не выбрана
                    self.showSpecChoiceIfNeeded(completedWave: wave) { [weak self] in
                        guard let self else { return }
                        self.showBossVictory(boss: BossType.forWave(wave), reward: self.lastBossReward)
                    }
                }
            }
        }]))
    }

    private var lastBossReward = 0

    /// Окно развилки (`SpecChoiceOverlay`): первая открытая и не выбранная; в задании дня — нет
    private func showSpecChoiceIfNeeded(completedWave: Int, then next: @escaping () -> Void) {
        guard daily == nil, let playerClass,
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

    // MARK: Туториал (первый забег)

    private func startTutorialIfNeeded() {
        guard !ProgressionStore.data.tutorialComplete else { return }
        #if DEBUG
        if Self.shotsMode { return }
        #endif
        tutorialStage = 1
        showTutorialText(L("Drag anywhere to move"))
    }

    private func updateTutorial() {
        guard tutorialStage == 1, joystick.velocity != .zero else { return }
        tutorialStage = 2
        showTutorialText(L("Shooting is automatic · skills on the right"))
        run(.sequence([.wait(forDuration: 5), .run { [weak self] in
            self?.tutorialLabel?.run(.sequence([.fadeOut(withDuration: 0.5), .removeFromParent()]))
            self?.tutorialLabel = nil
            self?.tutorialStage = 0
            ProgressionStore.data.tutorialComplete = true
        }]))
    }

    private func showTutorialText(_ text: String) {
        tutorialLabel?.removeFromParent()
        let label = SKLabelNode(fontNamed: Skin.boldFont)
        label.text = text
        label.fontSize = 15
        label.fontColor = .white
        TextPlate.attach(to: label)
        label.position = CGPoint(x: 0, y: -size.height / 4)
        label.zPosition = GameConfig.Z.hud + 5
        cameraNode.addChild(label)
        label.run(.repeatForever(.sequence([.fadeAlpha(to: 0.45, duration: 0.8), .fadeAlpha(to: 1, duration: 0.8)])))
        tutorialLabel = label
    }

    // MARK: Враги и боссы

    func register(_ enemy: EnemyEntity) {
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
            self.waves.registerKill()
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
        if enemy.wantsEmerge {
            playScript(enemy.emerge(), on: enemy, height: enemy.sprite.size.height)
        }
    }

    /// С убитого падает ящик монет (10 / tank 30 / spitter, screamer 20; × Greed при подборе —
    /// на IMG_0313 ящики support/credit_crate лежат на земле, при подборе «+coin»),
    /// иногда аптечка или патроны (`drops.onKill`; зомби-игра: 5% и 10%), и шанс экипировки
    private func reward(from enemy: EnemyEntity) {
        let point = enemy.position
        let rules = GameRules.current
        // Призванные и поднятые (2.1) — монеты `coins.minion` и без вещей, половинки делящегося — `coins.split`, иначе фарм
        let base = enemy.isMinion ? rules.coins.minion : enemy.generation > 0 ? rules.coins.split : enemy.type.coinReward
        let coins = DropEntity(kind: .coin(base * (enemy.isElite ? Difficulty.eliteCoins : 1)), position: point)
        coins.comboMultiplier = CoinMath.comboMultiplier(combo)
        addDrop(coins)
        let roll = Double.random(in: 0..<1)
        let side = CGPoint(x: point.x + .random(in: -24...24), y: point.y + .random(in: -24...24))
        switch rules.drops.onKill(roll: roll) {
        case "medkit": addDrop(DropEntity(kind: .medkit, position: side))
        case "ammo": addDrop(DropEntity(kind: .ammoBox, position: side))
        default: break
        }
        if daily == nil, !enemy.isMinion, enemy.generation == 0, let item = ItemGenerator.enemyDrop(wave: waves.wave) {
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
                    register(minion)
                }
            case .blast(let radius, let damage, let status, let effect, let color, let sound):
                if let sound { SFXManager.shared.play(named: sound, fallback: nil, volume: 0.8) }
                // Подрывник: тот же взрыв, что у гранат, перекрашенный в кислотно-зелёный (scripts/sprites/recolor_effect.py)
                burst(effect, at: enemy.position, radius: radius, color: color?.color ?? .orange)
                if hypot(player.position.x - enemy.position.x, player.position.y - enemy.position.y) < radius {
                    player.takeDamage(damage, source: .explosion)
                    if let status { player.statuses.apply(status.kind, duration: status.duration) }
                }
            case .toxicCloud(let baseTick):
                // Ядовитое облако на месте смерти (`ToxicCloudHazard`): урон тика растёт с волной
                let tick = enemyAttacks?.damage(CGFloat(baseTick), from: enemy) ?? baseTick
                let cloud = ToxicCloudHazard(tickDamage: tick)
                cloud.position = enemy.position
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
    private static func playRoar(_ roars: [String], volume: Float = 1) {
        if let name = roars.randomElement() { SFXManager.shared.play(named: name, fallback: nil, volume: volume) }
    }

    /// Делящийся лопается на двух меньших себя (поколение +1): целый → 2 половинки → по 2 четвертинки.
    /// Разлетаются в стороны от места смерти, по ним сразу можно стрелять
    private func split(_ enemy: EnemyEntity, sound: String?) {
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
    private func homingWisps(from origin: CGPoint, count: Int, damage: Int, sound: String?) {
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
            enemyShots.append((orb, CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed), 4, damage, nil, 1.6))
        }
        if let sound { SFXManager.shared.play(named: sound, fallback: nil, volume: 0.35) }
    }

    /// Лужа ведьмы — болотная версия облака радиоактивного (`ToxicCloudHazard`): 7 с, живых не больше 4
    private func poisonPuddle(at point: CGPoint, tickDamage: Int) {
        let puddle = ToxicCloudHazard(tickDamage: tickDamage, radius: BossEntity.puddleRadius, lifetime: 7,
                                      tint: SKColor(red: 0.35, green: 0.7, blue: 0.2, alpha: 1))
        puddle.position = point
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
    private func blinkPoint(for caster: BossEntity) -> CGPoint? {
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

    private static func distance(_ p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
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
                   effect: special?.effect ?? "acid")
    }

    /// Вражеский снаряд; `effect` — покадровый вид (кислота: ряд fly в полёте, splash при попадании)
    private func enemyShoot(from origin: CGPoint, damage: Int, speed: CGFloat, color: SKColor, radius: CGFloat = 8,
                            effect: String? = nil, extent: CGFloat? = nil) {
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
                           effect != nil ? effect : nil, 0))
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

    private func updateEnemyShots(_ dt: TimeInterval) {
        let hitRadius: CGFloat = 28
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
                player.takeDamage(shot.damage, source: .projectile)
                if let splash = shot.splash {
                    VFX.play(splash, anim: "splash", at: shot.node.position, extent: 70, in: worldNode)
                }
                shot.node.removeFromParent()
                return nil
            }
            if shot.life <= 0 {
                shot.node.removeFromParent()
                return nil
            }
            return shot
        }
    }

    /// Монеты: Greed × серия убийств × «Золотая лихорадка» × престиж, общий множитель с потолком (`CoinMath`)
    @discardableResult
    func addCoins(_ amount: Int, combo: Double = 1) -> Int {
        let value = CoinMath.coins(amount, greedLevel: ProgressionStore.upgradeLevel("greed"),
                                   combo: combo, perk: Double(player.stats.coinPerkMult),
                                   prestige: ProgressionStore.data.prestige)
        runCoins += value
        pendingCoins += value
        ProgressionStore.data.coins += value
        return value
    }

    private func spawnBoss(_ type: BossType) {
        let rect = cameraVisibleRect().insetBy(dx: -120, dy: -120)
        let boss = BossEntity(type: type, wave: waves.wave, target: player)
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
            self?.homingWisps(from: origin, count: count, damage: damage, sound: type.def.sounds["wisps"])
        }
        boss.onPuddle = { [weak self] point, tick in self?.poisonPuddle(at: point, tickDamage: tick) }
        boss.onTeleport = { [weak self] caster in self?.blinkPoint(for: caster) }
        boss.onShoot = { [weak self] origin, damage, speed in
            // Свой снаряд и звук (`shot` в пакете; у боссов первой игры — огненный плазменный заряд и голубой лазер)
            let shot = type.def.shot
            self?.enemyShoot(from: origin, damage: damage, speed: speed,
                             color: SKColor(red: 1, green: 0.35, blue: 0.2, alpha: 1), radius: 11, effect: shot.effect,
                             extent: 110)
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
                self.player.takeDamage(damage, source: .explosion)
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
    private func playScript(_ script: BossDeathScript, on node: SKNode, height: CGFloat) {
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

    /// Тряска экрана: сдвигаем мир, камера при этом остаётся на герое
    /// Срубленное дерево легло (`crush` у препятствия биома): все враги под стволом получают урон, экран дрожит
    private func treeFell(from: CGPoint, to: CGPoint, halfWidth: CGFloat, damage: Int) {
        let dx = to.x - from.x, dy = to.y - from.y
        let lengthSq = max(1, dx * dx + dy * dy)
        let targets: [DamageableTarget] = enemies + bosses
        let damage = Int((CGFloat(damage) * player.extras.crushMult).rounded())
        var crushed = 0
        for target in targets where !target.isDeadTarget {
            let p = target.targetPosition
            let t = max(0, min(1, ((p.x - from.x) * dx + (p.y - from.y) * dy) / lengthSq))
            let near = CGPoint(x: from.x + dx * t, y: from.y + dy * t)
            guard hypot(p.x - near.x, p.y - near.y) <= halfWidth + target.bodyRadius else { continue }
            target.receiveDamage(damage, isCrit: true)
            crushed += 1
        }
        shake(amplitude: crushed > 0 ? 7 : 4, duration: 0.25)
        // Свой звук пакета (`sfx/tree_fall`), иначе глухой удар взрыва потише
        SFXManager.shared.play(named: "tree_fall", fallback: .explosion, volume: 0.6)
        floatText(L("TIMBER!"), at: CGPoint(x: (from.x + to.x) / 2, y: from.y + 40), color: DialogOverlay.gold)
        // Придавило двоих и больше — премия монетами, растёт с числом зверей: 2 → 30, 3 → 90, 4 → 180
        if crushed >= 2 {
            let coins = addCoins(Self.crushBonus(crushed))
            floatText(L("Crushed ×%d · +%d coins", crushed, coins),
                      at: CGPoint(x: (from.x + to.x) / 2, y: from.y - 16), color: DialogOverlay.gold)
        }
    }

    /// Премия за придавленных деревом (до множителей жадности и престижа)
    static func crushBonus(_ crushed: Int) -> Int { crushed < 2 ? 0 : 15 * crushed * (crushed - 1) }

    func shake(amplitude: CGFloat, duration: TimeInterval) {
        guard !UIAccessibility.isReduceMotionEnabled, MetaStore.isOn(.screenShake) else { return }
        worldNode.removeAction(forKey: "shake")
        let steps = max(2, Int(duration / 0.04))
        var moves: [SKAction] = []
        for i in 0..<steps {
            let fade = amplitude * CGFloat(steps - i) / CGFloat(steps)
            moves.append(.move(to: CGPoint(x: .random(in: -fade...fade), y: .random(in: -fade...fade)), duration: 0.04))
        }
        moves.append(.move(to: .zero, duration: 0.04))
        worldNode.run(.sequence(moves), withKey: "shake")
    }

    // MARK: Дропы

    /// Добыча для стрелок у края экрана: экипировка (цвет редкости), сундуки с баффом и аптечки.
    /// Монеты и патроны не показываются — их на поздних волнах слишком много
    private func lootMarkers() -> [(position: CGPoint, color: SKColor)] {
        drops.compactMap { drop in
            switch drop.kind {
            case .item(let item):
                let c = item.rarity.color
                return (drop.position, SKColor(red: c.r, green: c.g, blue: c.b, alpha: 1))
            case .buffChest:
                return (drop.position, DialogOverlay.gold)
            case .medkit:
                return (drop.position, SKColor(red: 0.45, green: 1, blue: 0.5, alpha: 1))
            case .coin, .ammoBox:
                return nil
            }
        }
    }

    func addDrop(_ drop: DropEntity) {
        worldNode.addChild(drop)
        drops.append(drop)
    }

    /// Сундук с баффом открывается там, где его подобрали: подпрыгивает, крышка откидывается,
    /// изнутри бьёт свет, вылетает значок баффа; потом сундук тает
    private func openChest(at point: CGPoint, buffIcon: String) {
        let closed = AssetStore.texture(.props, "buff_chest")
        let chest = SKSpriteNode(texture: closed, size: CGSize(width: 40, height: 40))
        chest.position = point
        chest.zPosition = GameConfig.Z.obstacles + 5
        worldNode.addChild(chest)
        let open = AssetStore.optionalTexture(subdirectory: "props", "buff_chest_open")
        chest.run(.sequence([
            .group([.moveBy(x: 0, y: 8, duration: 0.1), .scaleX(to: 0.9, y: 1.12, duration: 0.1)]),
            .group([.moveBy(x: 0, y: -8, duration: 0.1), .scale(to: 1, duration: 0.1)]),
            .run { [weak self] in
                guard let self else { return }
                if let open { chest.texture = open }
                let rays = SKSpriteNode(texture: MenuAmbience.dotTexture)
                rays.color = SKColor(red: 1, green: 0.85, blue: 0.4, alpha: 1)
                rays.colorBlendFactor = 1
                rays.blendMode = .add
                rays.size = CGSize(width: 30, height: 30)
                rays.position = CGPoint(x: 0, y: 6)
                chest.addChild(rays)
                rays.run(.group([.scale(to: 3, duration: 0.4), .sequence([.wait(forDuration: 0.15),
                                                                           .fadeOut(withDuration: 0.4)])]))
                if let texture = AssetStore.optionalTexture(subdirectory: "buffs", buffIcon) {
                    let icon = SKSpriteNode(texture: texture, size: CGSize(width: 22, height: 22))
                    icon.position = CGPoint(x: point.x, y: point.y + 10)
                    icon.zPosition = GameConfig.Z.effects
                    self.worldNode.addChild(icon)
                    let rise = SKAction.moveBy(x: 0, y: 34, duration: 0.6)
                    rise.timingMode = .easeOut
                    icon.run(.sequence([.group([rise, .scale(to: 1.3, duration: 0.6)]),
                                        .fadeOut(withDuration: 0.3), .removeFromParent()]))
                }
            },
            .wait(forDuration: 0.7),
            .fadeOut(withDuration: 0.35),
            .removeFromParent(),
        ]))
    }

    /// false — подобрать нельзя (рюкзак полон), предмет остаётся
    private func apply(drop: DropEntity) -> Bool {
        switch drop.kind {
        case .coin(let value):
            addCoins(value, combo: drop.comboMultiplier)
            SFXManager.shared.play(.pickupCoin, volume: 0.6)
            floatText(L("+coin"), at: drop.position, color: SKColor(red: 0.35, green: 0.85, blue: 0.35, alpha: 1))
        case .medkit:
            player.heal(25)
            SFXManager.shared.play(.pickupItem, volume: 0.8)
            floatText(L("+%d HP", 25), at: player.position, color: SKColor(red: 0.4, green: 1, blue: 0.4, alpha: 1))
        case .ammoBox:
            #if DEBUG
            benchAmmoBoxes += 1
            #endif
            player.weapon.instantReload()
            SFXManager.shared.play(.pickupItem, volume: 0.8)
        case .buffChest:
            let buff = PlayerBuff.chestPool.randomElement()!
            player.grant(buff, duration: PlayerBuff.chestDuration)
            SFXManager.shared.play(.levelup, volume: 0.7)
            Haptics.light()
            hud.showToast(iconCategory: .buffs, iconName: buff.iconName, text: buff.title)
            openChest(at: drop.position, buffIcon: buff.iconName)
        case .item(let item):
            guard InventoryStore.add(item) else {
                if inventoryFullTextCooldown <= 0 {
                    floatText(L("INVENTORY FULL!"), at: player.position, color: DialogOverlay.red)
                    inventoryFullTextCooldown = 2
                }
                return false
            }
            SFXManager.shared.play(.pickupItem, volume: 0.9)
            Haptics.light()
            hud.showToast(iconCategory: .items, iconName: item.iconName, text: item.displayName)
        }
        return true
    }

    /// Лут разбитого ящика — таблица `drops.crate` пакета. Зомби-игра: TS DestructibleObject давал 20% вещь, 25% сундук
    /// баффа, 40% аптечка/патроны/монеты, 15% пусто; ящиков у нас больше, чем в TS, а рюкзак на 20 мест — вещь 10%,
    /// сундук 35%, и вещь без легендарных, как с врагов.
    private func crateLoot(at point: CGPoint) {
        SFXManager.shared.play(.explosion, volume: 0.25)
        let crate = GameRules.current.drops.crate
        switch crate.drop(roll: Double.random(in: 0..<1), items: daily == nil) {
        case "item":
            let item = ItemGenerator.random(allowed: Set(crate.itemRarities))
            addDrop(DropEntity(kind: .item(item), position: point))
        case "chest":
            addDrop(DropEntity(kind: .buffChest, position: point))
        case "supply":
            let kinds: [DropEntity.Kind] = [.medkit, .ammoBox, .coin(crate.coins)]
            addDrop(DropEntity(kind: kinds.randomElement()!, position: point))
        default:
            break
        }
    }

    // MARK: Статы

    /// Статы героя в этом забеге с такой экипировкой (инвентарь сравнивает вещи теми же числами)
    private func stats(equipped: [GameItem]) -> PlayerStats {
        var stats = PlayerStatsBuilder.build(playerClass: playerClass, equipped: equipped)
        // Усиления забега, сочетания и проклятия — с общими потолками пакета (`perkCaps`)
        RunEffects.apply(run.effects, caps: GameRules.current.perkCaps, to: &stats)
        // «Стеклянная пушка» испытания дня: вдвое меньше здоровья, вдвое больше урона
        if daily?.rule == .glassCannon {
            stats.maxHP = max(1, stats.maxHP / 2)
            stats.damageMult *= 2
        }
        return stats
    }

    /// Пересборка статов: апгрейды Armory + класс + экипировка с сетами
    func recomputeStats() {
        player.apply(stats: stats(equipped: InventoryStore.equipped))
        refreshRunCombat()
    }

    // MARK: Всплывающие тексты

    func floatText(_ text: String, at point: CGPoint, color: SKColor) {
        let label = SKLabelNode(fontNamed: Skin.boldFont)
        label.text = text
        label.fontSize = 22
        label.fontColor = color
        // Предупреждения («INVENTORY FULL!», «No Grenade!») — на плашке, мелочь — с тенью.
        // «DODGE!» частый (прокачанный уворот — на каждом ударе), плашки громоздились бы над героем
        if text.hasSuffix("!"), text != L("DODGE!") {
            label.fontSize = 18
            TextPlate.attach(to: label, padding: CGSize(width: 28, height: 14))
        } else {
            TextPlate.addShadow(to: label)
        }
        label.position = CGPoint(x: point.x, y: point.y + GameConfig.playerHeight * 0.7)
        label.zPosition = GameConfig.Z.effects + 5
        worldNode.addChild(label)
        label.run(.sequence([
            .group([.moveBy(x: 0, y: 45, duration: 0.8), .sequence([.wait(forDuration: 0.4), .fadeOut(withDuration: 0.4)])]),
            .removeFromParent(),
        ]))
    }

    private func showDodge() {
        guard dodgeTextCooldown <= 0 else { return }
        dodgeTextCooldown = 0.5
        floatText(L("DODGE!"), at: player.position, color: SKColor(red: 0.5, green: 0.85, blue: 1, alpha: 1))
    }

    // MARK: Оверлеи

    /// Отступы экрана (вырезы): для комиксов, которые раскладываются на весь экран
    private var viewInsets: UIEdgeInsets = .zero

    /// Комикс пакета (`story/story.json`), если сцену `id` ещё не показывали: мир на паузе, пока игрок листает;
    /// `then` — после закрытия. В задании дня комиксов нет
    @discardableResult
    private func presentStory(_ id: String, then: (() -> Void)? = nil) -> Bool {
        guard daily == nil, state == .playing, let story = StoryStore.unseen(id) else { return false }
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
        state = .playing
        setWorldFrozen(false)
    }

    /// returning — возврат в паузу из настроек / DEV-меню (оверлей уже открыт)
    private func presentPause(returning: Bool = false) {
        // Поверх победы над боссом, выбора класса и смерти пауза не открывается —
        // иначе RESUME закрыл бы их и забег завис бы между волнами
        guard state == .playing || (returning && state == .overlay) else { return }
        let pause = PauseOverlay(sceneSize: size)
        pause.onResume = { [weak self] in self?.dismissOverlay() }
        pause.onSettings = { [weak self] in self?.presentSettings() }
        pause.onRestart = { [weak self] in self?.confirmRestart() }
        pause.onMainMenu = { [weak self] in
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
        let exit: Exit = daily != nil ? .retryDaily : .restart(wave: waves.wave)
        confirmLosingBoosts(title: L("RESTART WAVE"), confirmTitle: L("RESTART"),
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

    private func presentSettings() {
        let settings = SettingsOverlay(sceneSize: size)
        settings.onBack = { [weak self] in self?.presentPause(returning: true) }
        presentOverlay(settings)
    }

    private func presentInventory(tab: InventoryOverlay.Tab = .backpack) {
        guard state == .playing else { return }
        let inventory = InventoryOverlay(sceneSize: size, playerClass: playerClass, tab: tab, effects: player.heroEffects,
                                         perks: run.perks, notes: runNotes, stats: { [weak self] in self?.stats(equipped: $0) ?? PlayerStats() })
        inventory.onClose = { [weak self] in
            self?.recomputeStats()
            self?.dismissOverlay()
        }
        presentOverlay(inventory)
    }

    /// «Арсенал или дальше?» после босса. Арсенал заканчивает забег и усиления пропадают — если они есть,
    /// сначала предупреждение (19.12.2026), «Отмена» возвращает это окно. `onContinue` — своё «дальше»
    /// (после выбора класса — новая сцена), иначе волны продолжаются в этой
    private func showBossVictory(boss: BossType, reward: Int, onContinue: (() -> Void)? = nil) {
        #if DEBUG
        if Bench.bot != nil {
            if let onContinue { onContinue() } else { dismissOverlay(); waves.continueAfterBoss() }
            return
        }
        #endif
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
            self?.dismissOverlay()
            self?.waves.continueAfterBoss()
        }
        presentOverlay(victory)
        askForReview(on: victory)
    }

    /// Выбор класса после первого босса — навсегда для сохранения.
    /// Новый класс меняет героя, поэтому следующая волна начинается новой сценой.
    private func showClassChoice() {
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
            self.showBossVictory(boss: BossType.forWave(self.waves.wave), reward: self.lastBossReward) { [weak self] in
                guard let self, !self.isExiting, let view = self.view else { return }
                self.isExiting = true
                var next = self.waves.wave + 1
                #if DEBUG
                // Полигон: REPEAT и STOP — та же волна; STOP — и стоит, как после любой волны
                if Sandbox.isActive {
                    if self.waves.repeatWave { next = self.waves.wave }
                    if self.waves.holdNextWave { Sandbox.enemies = false } else { self.keepSandboxHold() }
                }
                #endif
                ProgressionStore.reachWave(next)
                self.finishRunStats(died: false)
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
        }
        #if DEBUG
        if Bench.bot != nil, let first = PlayerClass.allCases.first { select(first); return }
        #endif
        let choice = ClassChoiceOverlay(sceneSize: size)
        choice.onSelect = select
        presentOverlay(choice)
    }

    // MARK: Навыки и рывок

    private func activate(_ slot: AbilitySlot) {
        guard slot.isReady, player.statuses.canAct else { return }
        // Баррикаде нужно свободное место перед героем — проверка до траты заряда и кулдауна
        var barricadeSpot: (point: CGPoint, angle: CGFloat)?
        if slot.type == .barricade {
            guard let spot = barricadePlacement() else {
                floatText(L("No room!"), at: player.position, color: DialogOverlay.red)
                return
            }
            barricadeSpot = spot
        }
        guard ProgressionStore.consumeSkill(slot.skillId) else {
            floatText(L("No %@!", SkillDef.named(slot.skillId).map { L($0.name) } ?? L("charges")), at: player.position, color: DialogOverlay.red)
            return
        }
        slot.trigger()
        refreshSkillCounts()
        SFXManager.shared.play(.ability, volume: 0.7)
        Haptics.light()

        let k = EnemyType.worldScale
        let aimPoint = nearestTargetPosition(within: 420 * k) ?? player.position
        switch slot.type {
        case .medkit:
            player.heal(50)
            VFX.play("heal", at: .zero, extent: 130, in: player, z: 5)
            floatText(L("+%d HP", 50), at: player.position, color: SKColor(red: 0.4, green: 1, blue: 0.4, alpha: 1))
        case .grenade:
            explosion(at: aimPoint, damage: 60, radius: 200 * k)
        case .cluster_grenade:
            for _ in 0..<5 {
                explosion(at: CGPoint(x: aimPoint.x + .random(in: -100...100), y: aimPoint.y + .random(in: -100...100)),
                          damage: 25, radius: 90 * k)
            }
        case .airstrike:
            // Метка цели во весь радиус удара (`Telegraph`), под ракетой
            let marker = Telegraph.make(style: "airstrike", radius: 300 * k, duration: 1,
                                        color: SKColor(red: 1, green: 0.3, blue: 0.2, alpha: 1))
            marker.position = aimPoint
            marker.zPosition = GameConfig.Z.props + 1
            worldNode.addChild(marker)
            // Ракета падает сверху на метку за ту же секунду
            if let missile = VFX.looping("missile", extent: 280) {
                missile.position = CGPoint(x: aimPoint.x, y: aimPoint.y + 900)
                missile.zPosition = GameConfig.Z.effects + 1
                missile.setScale(0.8)
                worldNode.addChild(missile)
                let fall = SKAction.move(to: aimPoint, duration: 1)
                fall.timingMode = .easeIn
                missile.run(.sequence([.group([fall, .scale(to: 1.1, duration: 1)]), .removeFromParent()]))
            }
            worldNode.run(.sequence([.wait(forDuration: 1), .run { [weak self] in
                self?.explosion(at: aimPoint, damage: 300, radius: 300 * k)
            }]))
        case .emp:
            forEachTarget(within: 220 * k, of: player.position) { $0.receiveStatus(.stun, duration: 3) }
            burst("emp", at: player.position, radius: 220 * k, color: SKColor(red: 0.5, green: 0.8, blue: 1, alpha: 1))
        case .freeze:
            forEachTarget(within: 250 * k, of: player.position) { $0.receiveStatus(.frozen, duration: 5) }
            burst("ice_burst", at: player.position, radius: 250 * k, color: SKColor(red: 0.6, green: 0.9, blue: 1, alpha: 1))
        case .ground_slam:
            // Прокачка навыка класса (`ClassSkillUpgrade`): радиус, оглушение, урон; специализации (`SkillMod`)
            let slam = ClassSkillUpgrade.slam(ClassSkillUpgrade.level("ground_slam"))
            let mod = ClassSpecs.skillMod(playerClass)
            let radius = 200 * k * slam.radius * (1 + mod.slamRadius)
            let damage = Int((CGFloat(slam.damage) * (1 + mod.slamDamage)).rounded())
            groundSlam(radius: radius, damage: damage, stun: slam.stun, mod: mod)
            // Авангард: второй удар через 0,6 с, чуть меньше
            if mod.slamAftershock {
                worldNode.run(.sequence([.wait(forDuration: 0.6), .run { [weak self] in
                    self?.groundSlam(radius: radius * 0.8, damage: damage, stun: slam.stun * 0.5, mod: mod)
                }]))
            }
            if mod.slamReload { player.weapon.instantReload() }
            if mod.slamFrenzy > 0 { player.adrenalineRemaining = max(player.adrenalineRemaining, mod.slamFrenzy) }
            if mod.slamGuard > 0 { player.guardRemaining = max(player.guardRemaining, mod.slamGuard) }
        case .turret:
            let turret = TurretEffect(durationMult: player.stats.minionDurationMult)
            turret.position = player.position
            worldNode.addChild(turret)
            worldEffects.append(turret)
        case .trap_mine:
            let upgrade = ClassSkillUpgrade.mine(ClassSkillUpgrade.level("trap_mine"))
            let mod = ClassSpecs.skillMod(playerClass)
            let mine = MineEffect(damage: upgrade.damage * (1 + mod.mineDamage), radius: upgrade.radius,
                                  rearm: mod.mineRearm, freeze: mod.mineFreeze, cluster: mod.mineCluster)
            mine.position = player.position
            worldNode.addChild(mine)
            worldEffects.append(mine)
        case .barricade:
            guard let spot = barricadeSpot else { break }
            // Новая заменяет прежнюю: стоит одна, иначе босс за стеной из баррикад застрял бы до конца волны
            BarricadeEffect.active.forEach { $0.crumble() }
            let mod = ClassSpecs.skillMod(playerClass)
            let wall = BarricadeEffect(wave: waves.wave, classMult: playerClass?.def.barricadeMult ?? 1, angle: spot.angle,
                                       durability: ClassSkillUpgrade.barricade(ClassSkillUpgrade.level("barricade"))
                                           * (1 + mod.wallDurability),
                                       mod: mod)
            wall.position = spot.point
            worldNode.addChild(wall)
            worldEffects.append(wall)
            BarricadeEffect.active.append(wall)
        case .poison_cloud:
            let upgrade = ClassSkillUpgrade.cloud(ClassSkillUpgrade.level("poison_cloud"))
            let mod = ClassSpecs.skillMod(playerClass)
            let cloud = PoisonCloudEffect(radius: upgrade.radius, duration: upgrade.duration, mod: mod)
            // Чумной: облако идёт за героем — ставится сразу на него
            cloud.position = mod.cloudFollow ? player.position : aimPoint
            worldNode.addChild(cloud)
            worldEffects.append(cloud)
        case .stimulation_vial:
            player.adrenalineRemaining = max(player.adrenalineRemaining, playerClass?.def.stimSeconds ?? 8)
            // Укол: красная вспышка на герое
            if let burst = VFX.play("hits", anim: "impact", at: .zero, extent: 90, in: player, z: 5) {
                burst.color = SKColor(red: 1, green: 0.15, blue: 0.1, alpha: 1)
                burst.colorBlendFactor = 0.7
            }
        case .battle_shout:
            player.shoutRemaining = max(player.shoutRemaining, 10)
            // Клич: золотая ударная волна от героя
            VFX.play("shockwave", at: player.position, extent: 170, in: worldNode)
        case .dash:
            dash()
        }
    }

    /// Удар оземь вокруг героя. Палач добивает обычных врагов ниже доли здоровья, Стрелок делает задетых уязвимыми
    private func groundSlam(radius: CGFloat, damage: Int, stun: TimeInterval, mod: SkillMod) {
        guard state == .playing else { return }
        Self.slam(allTargets, at: player.position, radius: radius, damage: damage, stun: stun, mod: mod)
        burst("shockwave", at: player.position, radius: radius, color: SKColor(red: 0.9, green: 0.7, blue: 0.4, alpha: 1))
    }

    /// Удар по целям в радиусе (отдельно от сцены — для теста)
    static func slam(_ targets: [DamageableTarget], at center: CGPoint, radius: CGFloat, damage: Int,
                     stun: TimeInterval, mod: SkillMod) {
        for target in targets where !target.isDeadTarget {
            let dx = target.targetPosition.x - center.x, dy = target.targetPosition.y - center.y
            guard dx * dx + dy * dy <= radius * radius else { continue }
            if mod.slamExecute > 0, let enemy = target as? EnemyEntity, !enemy.isDead,
               CGFloat(enemy.hp) < CGFloat(enemy.maxHP) * mod.slamExecute {
                enemy.receiveDamage(enemy.hp, isCrit: true)
                continue
            }
            target.receiveDamage(damage, isCrit: false)
            target.receiveStatus(.stun, duration: stun)
            if mod.slamExpose > 0 { target.expose(mod.slamExpose, for: 5) }
        }
    }

    /// Рывок 2.0.1: 100 px (×1.32) в сторону движения, КД по Endurance и экипировке,
    /// короткая неуязвимость («Dash makes you invulnerable for a short time»)
    private func dash() {
        guard state == .playing, dashCooldownRemaining <= 0, player.statuses.canAct else { return }
        var direction = joystick.velocity
        if direction == .zero { direction = CGVector(dx: player.sprite.xScale < 0 ? -1 : 1, dy: 0) }
        let length = max(0.001, hypot(direction.dx, direction.dy))
        let distance = player.stats.dashDistance
        let from = player.position
        // Путь проверяется шагами: рывок кончается перед препятствием, а не внутри него (раньше герой
        // мог оказаться в стене, куда враги не доставали) и не проскакивает сквозь тонкие стены
        let ux = direction.dx / length, uy = direction.dy / length
        let radius = GameConfig.playerHeight * GameConfig.playerBodyAspect * 0.4
        var reached: CGFloat = 0
        var travelled: CGFloat = 6
        while travelled <= distance {
            let p = CGPoint(x: from.x + ux * travelled, y: from.y + uy * travelled)
            guard NavField.isFree(p, radius: radius, world: physicsWorld) else { break }
            reached = travelled
            travelled += 6
        }
        if reached < distance, distance - reached < 6,
           NavField.isFree(CGPoint(x: from.x + ux * distance, y: from.y + uy * distance), radius: radius, world: physicsWorld) {
            reached = distance
        }
        player.position = CGPoint(x: from.x + ux * reached, y: from.y + uy * reached)
        player.invulnerableRemaining = PlayerStats.dashInvulnerability
        dashCooldownRemaining = player.stats.dashCooldown
        dashStrike(from: from, to: player.position)
        // Усиление «Мина при рывке»: на месте старта остаётся мина
        if player.stats.dashMine {
            let mine = MineEffect()
            mine.position = from
            worldNode.addChild(mine)
            worldEffects.append(mine)
        }
        Haptics.light()

        // След рывка: три голубых силуэта по пути и пыль на старте
        let to = player.position
        for i in 0..<3 {
            let t = CGFloat(i) / 3
            let trail = SKSpriteNode(texture: player.sprite.texture)
            trail.size = player.sprite.size
            trail.xScale = player.sprite.xScale
            trail.anchorPoint = player.sprite.anchorPoint
            trail.position = CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t + player.sprite.position.y)
            trail.color = SKColor(red: 0.4, green: 0.85, blue: 1, alpha: 1)
            trail.colorBlendFactor = 0.8
            trail.alpha = 0.25 + 0.15 * CGFloat(i)
            trail.zPosition = GameConfig.Z.player - 1
            worldNode.addChild(trail)
            trail.run(.sequence([.wait(forDuration: 0.03 * Double(i)), .fadeOut(withDuration: 0.3), .removeFromParent()]))
        }
        if let dust = VFX.play("shockwave", at: CGPoint(x: from.x, y: from.y - GameConfig.playerHeight * 0.45),
                               extent: 60, in: worldNode, speed: 1.5) {
            dust.alpha = 0.7
            dust.yScale = 0.5
        }
    }

    /// Место стенки-баррикады: центр в 80 px TS от героя к ближайшему врагу (нет врага — куда ведёт джойстик
    /// или смотрит герой), три ящика поперёк. Где-то занято стеной — пробует повернуть на ±20° и ±40°;
    /// нигде нет места — nil
    private func barricadePlacement() -> (point: CGPoint, angle: CGFloat)? {
        let k = EnemyType.worldScale
        var angle: CGFloat = player.isFacingLeft ? .pi : 0
        if let target = nearestTargetPosition(within: 420 * k),
           hypot(target.x - player.position.x, target.y - player.position.y) > 1 {
            angle = atan2(target.y - player.position.y, target.x - player.position.x)
        } else if hypot(joystick.velocity.dx, joystick.velocity.dy) > 0.1 {
            angle = atan2(joystick.velocity.dy, joystick.velocity.dx)
        }
        for turn: CGFloat in [0, 0.35, -0.35, 0.7, -0.7] {
            let a = angle + turn
            let spot = CGPoint(x: player.position.x + cos(a) * BarricadeEffect.distance,
                               y: player.position.y + sin(a) * BarricadeEffect.distance)
            let boxes = BarricadeEffect.segmentOffsets(angle: a).map { CGPoint(x: spot.x + $0.x, y: spot.y + $0.y) }
            if boxes.allSatisfy({ NavField.isFree($0, radius: 30, world: physicsWorld) && !props.isBlocked($0, radius: 26) }) {
                return (spot, a)
            }
        }
        return nil
    }

    private func nearestTargetPosition(within range: CGFloat) -> CGPoint? {
        var best: CGPoint?
        var bestDistSq = range * range
        for target in allTargets where !target.isDeadTarget {
            let dx = target.targetPosition.x - player.position.x
            let dy = target.targetPosition.y - player.position.y
            let distSq = dx * dx + dy * dy
            if distSq < bestDistSq {
                bestDistSq = distSq
                best = target.targetPosition
            }
        }
        return best
    }

    func forEachTarget(within radius: CGFloat, of point: CGPoint, _ action: (DamageableTarget) -> Void) {
        for target in allTargets where !target.isDeadTarget {
            let dx = target.targetPosition.x - point.x
            let dy = target.targetPosition.y - point.y
            if dx * dx + dy * dy <= radius * radius { action(target) }
        }
    }

    /// Покадровый эффект удара по площади (`VFX`) и тонкое кольцо его радиуса;
    /// без кадров эффекта — прежнее кольцо с заливкой
    func burst(_ effect: String, at point: CGPoint, radius: CGFloat, color: SKColor) {
        guard VFX.play(effect, at: point, extent: radius * 2.3, in: worldNode) != nil else {
            ring(at: point, radius: radius, color: color)
            return
        }
        let edge = SKShapeNode(circleOfRadius: radius)
        edge.strokeColor = color.withAlphaComponent(0.7)
        edge.lineWidth = 2
        edge.fillColor = .clear
        edge.position = point
        edge.zPosition = GameConfig.Z.effects - 1
        edge.setScale(0.3)
        worldNode.addChild(edge)
        edge.run(.sequence([.group([.scale(to: 1, duration: 0.25), .fadeOut(withDuration: 0.4)]), .removeFromParent()]))
    }

    private func ring(at point: CGPoint, radius: CGFloat, color: SKColor) {
        let ring = SKShapeNode(circleOfRadius: radius)
        ring.strokeColor = color
        ring.lineWidth = 4
        ring.fillColor = color.withAlphaComponent(0.15)
        ring.position = point
        ring.zPosition = GameConfig.Z.effects
        ring.setScale(0.3)
        worldNode.addChild(ring)
        ring.run(.sequence([.group([.scale(to: 1, duration: 0.25), .fadeOut(withDuration: 0.35)]), .removeFromParent()]))
    }

    /// АоЕ-взрыв фиксированного урона (гранаты 2.0.1 не растут от Ballistics)
    private func explosion(at point: CGPoint, damage: Int, radius: CGFloat) {
        SFXManager.shared.play(.explosion, volume: 0.9)
        forEachTarget(within: radius, of: point) { $0.receiveDamage(damage, isCrit: false) }
        for crate in props.crates where hypot(crate.position.x - point.x, crate.position.y - point.y) <= radius {
            crate.receiveDamage(damage, isCrit: false)
        }

        if VFX.play("explosion", at: point, extent: radius * 2.4, in: worldNode) != nil { return }
        let flash = SKShapeNode(circleOfRadius: radius)
        flash.fillColor = SKColor(red: 1, green: 0.65, blue: 0.2, alpha: 0.5)
        flash.strokeColor = SKColor(red: 1, green: 0.8, blue: 0.3, alpha: 0.9)
        flash.zPosition = GameConfig.Z.effects
        flash.position = point
        flash.setScale(0.5)
        worldNode.addChild(flash)
        flash.run(.sequence([.group([.scale(to: 1, duration: 0.2), .fadeOut(withDuration: 0.25)]), .removeFromParent()]))
    }

    /// Время последней смены ствола: защита от двойного тапа (в TS-версии 0.5 с)
    private var lastWeaponSwitch: TimeInterval = -1

    /// Смена ствола: `index` — конкретная ячейка, nil — следующий по кругу (тап по полосе патронов).
    /// Можно и посреди перезарядки: убранный ствол перезарядится, когда его снова достанут.
    private func switchWeapon(to index: Int? = nil) {
        guard weaponLoadout.count > 1, elapsed - lastWeaponSwitch >= 0.3 else { return }
        let next = index ?? (weaponIndex + 1) % weaponLoadout.count
        guard next != weaponIndex, weaponLoadout.indices.contains(next) else { return }
        lastWeaponSwitch = elapsed
        weaponIndex = next
        let weapon = weaponLoadout[weaponIndex]
        player.weapon.equip(weapon)
        hud.setCurrentWeaponSlot(weaponIndex)
        hud.showToast(iconCategory: .weapons, iconName: weapon.iconName, text: weapon.title)
        Haptics.light()
    }

    // MARK: Смерть и выход

    /// `retry` — заново с волны, на которой погиб; `armory(wave:)` — в оружейную с этой волной в выборе
    /// restart — «RESTART WAVE» из паузы: та же волна, тот же забег (перки, цель, счёт для недельных заданий)
    private enum Exit { case menu, armory(wave: Int?), retry(wave: Int), restart(wave: Int), retryDaily }

    /// Пишется ли забег в аналитику (`Telemetry`): полигон и задания из DEV-панели — нет
    var tracksTelemetry: Bool {
        #if DEBUG
        return !Sandbox.isActive && !devSandbox
        #else
        return true
        #endif
    }

    /// Защита от двойного выхода (два пальца на кнопках, тап во время перехода)
    private var isExiting = false

    /// record — в историю забегов (`RunHistory`); пустой отрезок перед «Волна заново» не пишется
    private func finishRunStats(died: Bool, record: Bool = true) {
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

    private func endRun(to exit: Exit) {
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

    private func gameOver() {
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
    fileprivate func devVictory() { showBossVictory(boss: BossType.rotation[0], reward: GameRules.current.coins.boss) }
    fileprivate func devGameOver() { showGameOver() }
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

    /// Монеты забега уже удвоены за видео
    private var coinsDoubled = false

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

// MARK: - DEV-панель (отладочная сборка)

#if DEBUG
extension GameScene {
    /// Открыть DEV-панель: из паузы (CLOSE — обратно в паузу) или кнопкой DEV в HUD (CLOSE — в игру)
    fileprivate func presentDevPanel(fromPause: Bool, tab: DevPanelOverlay.Tab? = nil) {
        guard state == .playing || state == .overlay else { return }
        let panel = DevPanelOverlay(sceneSize: size, tab: tab ?? DevPanelOverlay.lastTab) { [weak self] tab in
            self?.devSections(tab) ?? []
        }
        panel.onResume = { [weak self] in self?.dismissOverlay() }
        panel.onClose = { [weak self] in
            if fromPause { self?.presentPause(returning: true) } else { self?.dismissOverlay() }
        }
        panel.onHUDButtonChanged = { [weak self] in self?.refreshDevHUDButton() }
        presentOverlay(panel)
    }

    /// Кнопка DEV под миникартой — если включена в панели (с телефона без аргументов) или `-demoTester`
    fileprivate func refreshDevHUDButton() {
        // В полигоне кнопка есть всегда: без неё не вызвать никого на пустую карту
        guard (DevPanelOverlay.hudButton || Sandbox.isActive) && !Self.shotsMode else {
            devHUDButton?.removeFromParent()
            devHUDButton = nil
            return
        }
        guard devHUDButton == nil else { return }
        let button = GameButton(title: "DEV", size: CGSize(width: 75, height: 28), tint: DialogOverlay.gold, fontSize: 12)
        button.position = CGPoint(x: hud.minimap.position.x, y: hud.minimap.position.y - 37 - 22)
        button.zPosition = 5
        button.onTap = { [weak self] in self?.presentDevPanel(fromPause: false) }
        hud.addChild(button)
        devHUDButton = button
    }

    /// Содержимое вкладки DEV-панели (internal — тест раскладки)
    func devSections(_ tab: DevPanelOverlay.Tab) -> [DevPanelOverlay.Section] {
        typealias Action = DevPanelOverlay.Action
        typealias Section = DevPanelOverlay.Section
        let red = DialogOverlay.red
        let gold = DialogOverlay.gold
        let green = DialogOverlay.green
        func act(_ title: String, tint: SKColor? = nil, stay: Bool = false, _ run: @escaping (GameScene) -> Void) -> Action {
            Action(title, tint: tint, after: stay ? .stay : .resume) { [weak self] in
                guard let self, !self.isExiting else { return }
                run(self)
            }
        }
        // Подписи кнопок — не длиннее 13 знаков: иначе на узком экране шрифт ужимается мельче 9 pt
        func name(_ raw: String) -> String { Self.devLabel(raw) }

        switch tab {
        case .sandbox:
            return Self.sandboxSections(scene: self)

        case .skills:
            let loadout = ProgressionStore.data.skillLoadout
            // Навыки для всех и своего класса (чужие классовые герою не даются, как в оружейной)
            let usable = SkillDef.all.filter { $0.requiredClass == nil || $0.requiredClass == playerClass?.rawValue }
            return [
                Section("IN SLOTS \(loadout.count)/4 — TAP: ADD OR REMOVE (FULL — REPLACES THE LAST), 10 CHARGES",
                        usable.map { skill in
                    act(name(skill.id), tint: loadout.contains(skill.id) ? green : nil, stay: true) { $0.devToggleSkill(skill.id) }
                }),
                Section("OPTIONS", [
                    act("SKILLS READY", tint: gold) { $0.devSkillsReady() },
                    act("CLEAR SLOTS", tint: red, stay: true) { scene in
                        ProgressionStore.data.skillLoadout.removeAll()
                        scene.installAbilities()
                    },
                ]),
            ]

        case .bosses:
            let big = BossType.allCases.filter { !$0.isMini }.map { type in
                act(name(type.rawValue)) { $0.devSpawnBoss(type) }
            }
            let mini = BossType.allCases.filter(\.isMini).map { type in
                act(name(type.rawValue), tint: gold) { $0.devSpawnBoss(type) }
            }
            return [
                Section("SPAWN BOSS (NEXT TO HERO)", big),
                Section("SPAWN MINI-BOSS", mini),
                Section("ALIVE BOSSES", [
                    act("SKILL NOW", tint: gold) { $0.devBossSkillNow() },
                    act("HP TO 30%") { scene in
                        for boss in scene.bosses where !boss.isDead {
                            let target = Int(CGFloat(boss.maxHP) * 0.3)
                            if boss.hp > target { scene.devHit(boss, amount: boss.hp - target) }
                        }
                    },
                    act("KILL BOSSES", tint: red) { scene in
                        for boss in scene.bosses where !boss.type.isMini { scene.devHit(boss, amount: boss.hp) }
                    },
                    act("KILL MINIS", tint: red) { scene in
                        for boss in scene.bosses where boss.type.isMini { scene.devHit(boss, amount: boss.hp) }
                    },
                    act("KILL ALL", tint: red) { $0.devKillAll() },
                ]),
            ]

        case .enemies:
            let types = EnemyType.allCases.map { type in
                act(name(type.rawValue)) { $0.devSpawnEnemies(type) }
            }
            return [
                Section(devElite ? "SPAWN ×3 (ELITE)" : "SPAWN ×3", types),
                Section("OPTIONS", [
                    act(devElite ? "ELITE: ON" : "ELITE: OFF", tint: devElite ? gold : nil, stay: true) { $0.devElite.toggle() },
                    act("RANDOM ×8") { scene in
                        let pool = EnemyType.allCases.filter { $0.unlockWave <= max(scene.waves.wave, 30) }
                        for i in 0..<8 { scene.devSpawnEnemy(pool.randomElement() ?? EnemyType.allCases[0], index: i, of: 8) }
                    },
                    act(waves.debugHold ? "HOLD: ON" : "HOLD: OFF", tint: waves.debugHold ? gold : nil, stay: true) {
                        $0.waves.debugHold.toggle()
                    },
                    act("KILL ENEMIES", tint: red) { scene in
                        for enemy in scene.enemies { enemy.takeDamage(1_000_000) }
                    },
                    act("KILL ALL", tint: red) { $0.devKillAll() },
                ]),
                Section("STATUS ON ALL ENEMIES (6 S)", [StatusKind.burn, .poison, .slow, .frozen, .stun].map { kind in
                    act(kind.rawValue.uppercased()) { scene in
                        for enemy in scene.enemies { enemy.receiveStatus(kind, duration: 6) }
                    }
                }),
            ]

        case .wave:
            let wave = waves.wave
            let nextMini = GameRules.current.waves.nextMiniBossWave(after: wave)
            let nextBoss = GameRules.current.waves.nextBossWave(after: wave)
            var jumps: [Action] = [
                act("WAVE −10") { $0.devRestart(wave: max(1, wave - 10)) },
                act("WAVE −1") { $0.devRestart(wave: max(1, wave - 1)) },
                act("WAVE +1") { $0.devRestart(wave: wave + 1) },
                act("WAVE +10") { $0.devRestart(wave: wave + 10) },
                act("MINI: \(nextMini)", tint: gold) { $0.devRestart(wave: nextMini) },
                act("BOSS: \(nextBoss)", tint: gold) { $0.devRestart(wave: nextBoss) },
            ]
            jumps += [1, 30, 100].map { target in act("WAVE \(target)") { $0.devRestart(wave: target) } }
            return [
                Section("GO TO WAVE (NOW \(wave)\(daily != nil ? ", LEAVES MISSION" : ""))", jumps),
                Section("THIS WAVE", [
                    act("FINISH WAVE", tint: green) { scene in
                        scene.waves.debugHold = false
                        scene.waves.skipSpawning()
                        scene.devKillAll()
                    },
                    act(waves.debugHold ? "HOLD: ON" : "HOLD: OFF", tint: waves.debugHold ? gold : nil, stay: true) {
                        $0.waves.debugHold.toggle()
                    },
                    act("GOLDEN ENEMY") { $0.spawnGoldenEnemy() },
                    act("AMBUSH") { $0.spawnAmbush() },
                    act("GUARDED CHEST") { $0.spawnGuardedChest() },
                ]),
                Section("CHOICE WINDOWS", [
                    act("BOOST CHOICE") { scene in scene.showPerkChoice { [weak scene] in scene?.dismissOverlay() } },
                    act("EVENT", stay: GameContent.current.events == nil) { $0.showRunEvent(evenIfOff: true) },
                    act("SYNERGY") { $0.devSynergy() },
                    act("EVOLVE WEAPON") { $0.devEvolve() },
                    act("BOSS VICTORY") { $0.devVictory() },
                    act("GAME OVER") { $0.devGameOver() },
                    act("SHARE CARD", stay: true) { $0.devShare() },
                ] + ClassSpecs.tiers.map { tier in act("SPEC \(tier)") { $0.devSpecChoice(tier: tier) } }),
            ]

        case .loot:
            let rarities: [(String, ItemRarity)] = [("COMMON", .common), ("MAGIC", .magic), ("RARE", .rare),
                                                    ("LEGENDARY", .legendary), ("SET", .set)]
            var byRarity = rarities.map { title, rarity in
                act(title) { $0.devDropItems([ItemGenerator.random(allowed: [rarity])]) }
            }
            byRarity.append(act("BOSS LOOT", tint: gold) { scene in
                scene.devDropItems(ItemGenerator.bossDrops(playerClassRaw: scene.playerClass?.rawValue))
            })
            let bySlot = ItemType.allCases.map { type in
                act(type == .weaponMod ? "MOD" : type.rawValue.uppercased()) { scene in
                    guard let t = ItemTemplate.all.filter({ $0.type == type }).randomElement() else { return }
                    scene.devDropItems([ItemGenerator.make(from: t, modifier: .random(in: ItemGenerator.modifierRange))])
                }
            }
            return [
                Section("ITEM ON THE GROUND", byRarity),
                Section("ITEM BY SLOT (ANY RARITY)", bySlot + [act("ITEMS ×5") { scene in
                    scene.devDropItems((0..<5).map { _ in ItemGenerator.random() })
                }]),
                Section("PICKUPS", [
                    act("BUFF CHEST") { $0.devDrop(.buffChest) },
                    act("MEDKIT") { $0.devDrop(.medkit) },
                    act("AMMO BOX") { $0.devDrop(.ammoBox) },
                    act("COINS ×10") { scene in for i in 0..<10 { scene.devDrop(.coin(10), index: i, of: 10) } },
                    act("+10000 SAVE", tint: gold) { scene in
                        ProgressionStore.data.coins += 10000
                        scene.floatText("+10000", at: scene.player.position, color: DialogOverlay.gold)
                    },
                ]),
            ]

        case .hero:
            let buffs: [(String, PlayerBuff)] = [("ADRENALINE", .adrenaline), ("DEFENCE", .defence), ("REGEN", .regeneration),
                                                 ("UNSTOPPABLE", .unstoppable), ("VAMPIRISM", .vampirism),
                                                 ("INF AMMO", .infiniteAmmo)]
            let current = weaponLoadout.indices.contains(weaponIndex) ? weaponLoadout[weaponIndex] : nil
            return [
                Section("HERO", [
                    act(godMode ? "GOD: ON" : "GOD: OFF", tint: godMode ? green : nil, stay: true) { scene in
                        scene.godMode.toggle()
                        Self.devGod = scene.godMode
                        if !scene.godMode { scene.player.invulnerableRemaining = 0 }
                    },
                    act("HEAL") { $0.player.heal($0.player.maxHP) },
                    act("HP 25%") { $0.player.debugSetHP($0.player.maxHP / 4) },
                    act("DIE", tint: red) { scene in
                        scene.godMode = false
                        Self.devGod = false
                        scene.player.invulnerableRemaining = 0
                        scene.player.takeDoTDamage(scene.player.hp)
                    },
                    act("RELOAD") { $0.player.weapon.instantReload() },
                    act("SKILLS READY") { $0.devSkillsReady() },
                ]),
                Section("RUN BOOSTS (\(run.perks.count)) · BUFFS 20 S", [
                    act("RANDOM BOOST") { scene in
                        var rng = SystemRandomNumberGenerator()
                        guard let perk = RunPerk.offer(taken: scene.run.perks, using: &rng).first else { return }
                        scene.gainPerk(perk, source: "dev")
                        scene.floatText(perk.title, at: scene.player.position, color: DialogOverlay.gold)
                    },
                    act("CLEAR BOOSTS", stay: true) { scene in
                        scene.run.perks.removeAll()
                        scene.run.curses.removeAll()
                        scene.run.announced.removeAll()
                        scene.runChanged(healing: false)
                    },
                ] + buffs.map { title, buff in
                    act(title) { $0.player.grant(buff, duration: PlayerBuff.chestDuration) }
                }),
                Section("WEAPON IN HAND (THIS RUN)", WeaponType.allCases.map { type in
                    act(name(type.rawValue), tint: type == current ? green : nil) { $0.devEquip(type) }
                }),
            ]

        case .build:
            let classTint: (PlayerClass?) -> SKColor? = { [weak self] c in self?.playerClass == c ? green : nil }
            var classes = PlayerClass.allCases.map { c in
                act(c.rawValue.uppercased(), tint: classTint(c)) { $0.devSetClass(c) }
            }
            classes.append(act("NO CLASS", tint: classTint(nil)) { $0.devSetClass(nil) })
            var sections = [Section("CLASS (RESTARTS THE WAVE)", classes)]
            guard let playerClass else { return sections }
            let path = ClassSpecs.path(playerClass)
            let firstTier = ClassSpecs.tiers[0]
            let tier30 = ClassSpecs.options(playerClass, tier: firstTier)
            func specAction(_ spec: ClassSpec) -> Action {
                act(spec.id.uppercased(), tint: path.contains(spec) ? green : nil, stay: true) { $0.devSetSpec(spec) }
            }
            let now = path.isEmpty ? "NONE" : path.map { $0.id.uppercased() }.joined(separator: " + ")
            sections.append(Section("WAVE \(firstTier) SPEC — FREE, NO WAVE NEEDED (NOW: \(now))", tier30.map(specAction) + [
                act("CLEAR SPECS", tint: red, stay: true) { scene in
                    let prefix = playerClass.rawValue + "_"
                    ProgressionStore.data.specChoices = ProgressionStore.data.specChoices.filter { !$0.key.hasPrefix(prefix) }
                    scene.devRefreshBuild()
                },
            ] + ClassSpecs.tiers.map { tier in act("CHOICE \(tier)") { $0.devSpecChoice(tier: tier) } }))
            sections.append(Section("NEXT TIER SPEC (ALSO PICKS ITS WAVE \(firstTier) BRANCH)",
                                    tier30.flatMap { ClassSpecs.children(of: $0) }.map(specAction)))
            sections.append(Section("CLASS SKILL LEVEL (TAP: +1, AFTER 5 — 0)",
                                    ClassSkillUpgrade.skills(for: playerClass).map { skill in
                let level = ClassSkillUpgrade.level(skill.id)
                let title = (skill.id.split(separator: "_").last.map(String.init) ?? skill.id).uppercased()
                return act("\(title) \(level)", tint: level > 0 ? gold : nil, stay: true) { scene in
                    ProgressionStore.data.skillLevels[skill.id] = (level + 1) % (ClassSkillUpgrade.maxLevel + 1)
                    scene.devRefreshBuild()
                }
            }))
            return sections

        case .mission:
            let today = DailyChallenge.today
            let rule = Self.devMissionRule ?? today.rule
            let weapon = Self.devMissionWeapon ?? today.weapon
            let start = daily?.startWave ?? waves.wave
            let goals: [(String, DailyChallenge.Goal)] = [
                ("SURVIVE 3", .survive(waves: 3)),
                ("KILL (TIMED)", .kill(count: DailyChallenge.killTarget(wave: start, rule: rule, seconds: DailyChallenge.killSeconds),
                                       seconds: DailyChallenge.killSeconds)),
                ("ELITES 5", .elites(count: 5)),
                ("BOSS", .boss(Self.devMissionBoss)),
            ]
            var launches = goals.map { title, goal in
                act(title, tint: green) { scene in
                    scene.devStartMission(DailyChallenge(day: today.day, weapon: weapon, rule: rule, startWave: start, goal: goal))
                }
            }
            launches.append(act("TODAY'S", tint: green) { $0.devStartMission(today) })
            let bosses = BossType.allCases.filter { !$0.isMini }
            let weapons = DailyChallenge.weapons
            return [
                Section("START MISSION AT WAVE \(start) (NO REWARD, NO STREAK)", launches),
                Section("MISSION SETUP (TAP TO CHANGE): RULE · WEAPON · BOSS", [
                    act(name(rule.rawValue), stay: true) { _ in
                        let all = DailyChallenge.Rule.allCases
                        Self.devMissionRule = all[((all.firstIndex(of: rule) ?? 0) + 1) % all.count]
                    },
                    act(name(weapon.rawValue), stay: true) { _ in
                        Self.devMissionWeapon = weapons[((weapons.firstIndex(of: weapon) ?? 0) + 1) % weapons.count]
                    },
                    act(name(Self.devMissionBoss.rawValue), stay: true) { _ in
                        Self.devMissionBoss = bosses[((bosses.firstIndex(of: Self.devMissionBoss) ?? 0) + 1) % bosses.count]
                    },
                ]),
                Section(daily == nil ? "IN MISSION (NOT IN ONE NOW)" : "IN MISSION", [
                    act("COMPLETE", tint: green) { scene in
                        guard let daily = scene.daily else { return }
                        scene.advanceDaily(by: daily.goal.target)
                    },
                    act("TIME OUT", tint: red) { scene in
                        guard scene.daily != nil else { return }
                        if scene.daily?.goal.timeLimit != nil { scene.dailyTimeLeft = 0 }
                        scene.dailyTimedOut()
                    },
                ]),
                Section("RUN GOAL · WEEKLY TASKS", [
                    act("GOAL DONE", tint: green) { scene in
                        guard let goal = scene.run.goal else { return }
                        scene.advanceGoal(by: goal.target)
                    },
                    act("NEW GOAL", stay: true) { scene in
                        var rng = SystemRandomNumberGenerator()
                        scene.run.goal = RunGoal.make(startWave: scene.waves.wave, using: &rng)
                        scene.run.goalProgress = 0
                        scene.run.goalDone = false
                        scene.refreshGoalHUD()
                    },
                    act("WEEKLY READY", tint: gold) { scene in
                        let week = WeeklyTasks.weekKey(Date())
                        var data = ProgressionStore.data
                        data.weekly = WeeklyTasks.normalized(data.weekly, week: week)
                        for task in WeeklyTasks.tasks(week: week) {
                            data.weekly.progress[task.id] = max(data.weekly.progress[task.id] ?? 0, task.goal)
                        }
                        ProgressionStore.data = data
                        scene.hud.showBanner("WEEKLY TASKS READY — CLAIM IN TASKS", color: DialogOverlay.gold, duration: 2)
                    },
                ]),
            ]

        case .world:
            // Предметы биомов пакета: сначала «живые» (кадры, anim, дымок), потом остальные — до 17 кнопок
            var seen = Set<String>(), living: [String] = [], still: [String] = []
            for item in Biome.all.flatMap({ $0.obstacles + $0.props }) where !item.lootCrate && seen.insert(item.name).inserted {
                // Есть ли покадровая «жизнь» — по meta.json, не загружая кадров
                if item.anim != nil || item.vapor != nil
                    || AssetStore.data(subdirectory: "obstacles_anim/\(item.name)", "meta", ext: "json") != nil {
                    living.append(item.name)
                } else {
                    still.append(item.name)
                }
            }
            let obstacles = (living + still).prefix(17).map { obstacle in
                act(name(obstacle)) { scene in
                    scene.props.debugPlaceObstacle(obstacle, near: scene.player.position, worldNode: scene.worldNode)
                }
            }
            return [
                Section("OBSTACLE NEXT TO HERO", obstacles),
                Section("OTHER", [
                    act("CRATES") { scene in
                        scene.props.debugPlaceCrates(around: scene.player.position, worldNode: scene.worldNode)
                    },
                    act("TURRET") { scene in
                        let turret = TurretEffect(durationMult: scene.player.stats.minionDurationMult)
                        turret.position = CGPoint(x: scene.player.position.x + 50, y: scene.player.position.y + 30)
                        scene.worldNode.addChild(turret)
                        scene.worldEffects.append(turret)
                    },
                    act("MINE") { scene in
                        let mine = MineEffect()
                        mine.position = CGPoint(x: scene.player.position.x + 80, y: scene.player.position.y - 20)
                        scene.worldNode.addChild(mine)
                        scene.worldEffects.append(mine)
                    },
                ]),
            ]
        }
    }

    /// Проверка кнопок без пальца: `-demoDev "bosses:BRUTE@1,bosses:SKILL NOW@3"` — нажать кнопку вкладки по
    /// подписи (без числа в конце — «MINE 0» находится по «MINE») через столько секунд после старта сцены;
    /// после каждого нажатия в лог строка `DEVACT` с состоянием забега (`log@5` — только строка).
    /// `-demoDev2` — то же во второй сцене
    fileprivate func runDevScriptIfRequested() {
        Self.devSceneCount += 1
        let args = ProcessInfo.processInfo.arguments
        let key = Self.devSceneCount == 1 ? "-demoDev" : "-demoDev\(Self.devSceneCount)"
        guard let i = args.firstIndex(of: key), i + 1 < args.count else { return }
        for step in args[i + 1].split(separator: ",") {
            let parts = step.split(separator: "@")
            let delay = parts.count > 1 ? Double(parts[1]) ?? 1 : 1
            let target = parts[0].split(separator: ":", maxSplits: 1).map(String.init)
            if target == ["log"] {
                run(.sequence([.wait(forDuration: delay), .run { [weak self] in self?.devLogState("log") }]))
                continue
            }
            guard target.count == 2, let tab = DevPanelOverlay.Tab(rawValue: target[0]) else { continue }
            run(.sequence([.wait(forDuration: delay), .run { [weak self] in
                guard let self, !self.isExiting else { return }
                let actions = self.devSections(tab).flatMap(\.actions)
                func bare(_ t: String) -> String { t.replacingOccurrences(of: #" \d+$"#, with: "", options: .regularExpression) }
                guard let action = actions.first(where: { $0.title == target[1] || bare($0.title) == target[1] }) else {
                    print("DEVACT \(tab.rawValue):\(target[1]) MISSING")
                    return
                }
                if action.after == .resume { self.dismissOverlay() }
                action.run()
                self.run(.sequence([.wait(forDuration: 0.3), .run { [weak self] in self?.devLogState("\(tab.rawValue):\(target[1])") }]))
            }]))
        }
    }

    fileprivate func devLogState(_ step: String) {
        let bosses = self.bosses.map {
            "\($0.type.rawValue)(\($0.hp)/\($0.maxHP)\($0.isEmerging ? ",up" : "") st=\($0.mechanicState) " +
                String(format: "sp=%.1f su=%.1f", $0.specialTimer, $0.summonTimer) + "\($0.isPhased ? " phased" : ""))"
        }
        let elites = enemies.filter(\.isElite).count
        let types = Dictionary(grouping: enemies, by: { $0.type.rawValue }).map { "\($0.key)×\($0.value.count)" }.sorted()
        let statuses = enemies.prefix(1).map { z in z.statuses.active.keys.map(\.rawValue).sorted() }
        print("DEVACT \(step) wave=\(waves.wave) phase=\(waves.phase) hold=\(waves.debugHold) enemies=\(enemies.count) elite=\(elites) " +
              "sandbox=\(Sandbox.isActive) map=\(biome.name) repeat=\(waves.repeatWave) holdNext=\(waves.holdNextWave) " +
              "types=\(types) status=\(statuses) bosses=\(bosses) hp=\(player.hp)/\(player.maxHP) god=\(godMode) " +
              "drops=\(drops.count) perks=\(run.perks.map(\.rawValue)) state=\(state) overlay=\(overlay.map { String(describing: type(of: $0)) } ?? "-") " +
              "daily=\(daily.map { "\($0.goal)" } ?? "-") devMission=\(devSandbox) progress=\(dailyProgress) " +
              "class=\(playerClass?.rawValue ?? "-") specs=\(ClassSpecs.path(playerClass).map(\.id)) " +
              "levels=\(ProgressionStore.data.skillLevels) weapon=\(player.weapon.type.rawValue) " +
              "loadout=\(ProgressionStore.data.skillLoadout) slots=\(abilitySlots.map { "\($0.skillId):\($0.isReady)" }) " +
              "buffs=\(PlayerBuff.allCases.filter { player.has($0) }.map(\.rawValue)) goal=\(run.goal.map { "\($0.kind)" } ?? "-")/\(run.goalDone) " +
              "coins=\(ProgressionStore.data.coins) maxWave=\(ProgressionStore.data.maxWaveReached)")
    }

    // MARK: Действия

    /// Босс рядом с героем (в кадре); при выходе из земли — встаёт на этом месте
    private func devSpawnBoss(_ type: BossType) {
        spawnBoss(type)
        bosses.last?.position = eventSpot(radiusX: 230, radiusY: 150, angle: .pi / 6)
    }

    /// Урон боссу мимо фазы призрака; встающего из земли — как только встанет (иначе удар пропал бы)
    private func devHit(_ boss: BossEntity, amount: Int) {
        guard !boss.isDead, amount > 0 else { return }
        if boss.isEmerging {
            boss.run(.sequence([.wait(forDuration: 0.25), .run { [weak self, weak boss] in
                guard let self, let boss else { return }
                self.devHit(boss, amount: min(amount, boss.hp))
            }]))
            return
        }
        boss.takeDamage(amount)
    }

    private func devKillAll() {
        for enemy in enemies { enemy.takeDamage(1_000_000) }
        for boss in bosses { devHit(boss, amount: boss.hp) }
    }

    /// Навык сейчас у всех живых боссов (`BossEntity.debugSkillNow`) — видны кадры замаха и применения
    private func devBossSkillNow() {
        for boss in bosses where !boss.isDead {
            boss.debugSkillNow()
            floatText("SKILL", at: CGPoint(x: boss.position.x, y: boss.position.y + boss.type.stats.height * 0.6),
                      color: DialogOverlay.gold)
        }
    }

    /// Зомби вида кольцом вокруг героя (крыс — стайкой), с переключателем элиты
    private func devSpawnEnemies(_ type: EnemyType) {
        let count = type.isSummonOnly ? 6 : 3
        for i in 0..<count { devSpawnEnemy(type, index: i, of: count) }
    }

    private func devSpawnEnemy(_ type: EnemyType, index: Int, of count: Int) {
        let enemy = EnemyEntity(type: type, wave: waves.wave, target: player, isElite: devElite)
        enemy.position = eventSpot(radiusX: 330, radiusY: 220, angle: CGFloat(index) / CGFloat(count) * 2 * .pi + .pi / 7)
        register(enemy)
    }

    private func devDrop(_ kind: DropEntity.Kind, index: Int = 0, of count: Int = 1) {
        let angle = CGFloat(index) / CGFloat(max(1, count)) * 2 * .pi
        let radius: CGFloat = count > 1 ? 70 : 0
        addDrop(DropEntity(kind: kind, position: CGPoint(x: player.position.x + 80 + cos(angle) * radius,
                                                         y: player.position.y + sin(angle) * radius)))
    }

    /// Вещи на землю полукругом справа от героя, дальше магнита — видно их на земле и метки лута; подойти,
    /// подобрать, проверить рюкзак и сравнение
    private func devDropItems(_ items: [GameItem]) {
        for (i, item) in items.enumerated() {
            let angle = (CGFloat(i) - CGFloat(items.count - 1) / 2) * 0.4
            addDrop(DropEntity(kind: .item(item), position: CGPoint(x: player.position.x + cos(angle) * 210,
                                                                    y: player.position.y + sin(angle) * 210)))
        }
    }

    /// Ствол в руке до конца забега (лоадаут в сохранении не меняется)
    private func devEquip(_ type: WeaponType) {
        if weaponLoadout.indices.contains(weaponIndex) { weaponLoadout[weaponIndex] = type } else { weaponLoadout = [type]; weaponIndex = 0 }
        player.weapon.equip(type)
        hud.installWeaponSlots(weaponLoadout)
        hud.setCurrentWeaponSlot(weaponIndex)
        hud.showToast(iconCategory: .weapons, iconName: type.iconName, text: type.title)
    }

    /// Та же сцена заново с волны `wave`: усиления и цель забега остаются
    private func devRestart(wave: Int) {
        guard !isExiting, let view else { return }
        isExiting = true
        flushMeta()
        keepSandboxHold()
        let scene = GameScene(size: view.bounds.size, startWave: wave, run: daily == nil ? run : RunState())
        scene.scaleMode = .resizeFill
        view.presentScene(scene, transition: .fade(withDuration: 0.3))
    }

    /// Класс в сохранение (с его навыками в лоадауте, по 10 штук) и волна заново: герой другой.
    /// nil — без класса: выбор класса снова откроется после босса
    private func devSetClass(_ playerClass: PlayerClass?) {
        var data = ProgressionStore.data
        data.selectedClass = playerClass?.rawValue
        data.classSelected = playerClass != nil
        // Чужие классовые навыки из лоадаута убираем — у этого класса (или героя без класса) их нет
        let foreign = Set(SkillDef.all.filter { $0.requiredClass != nil && $0.requiredClass != playerClass?.rawValue }.map(\.id))
        data.skillLoadout.removeAll { foreign.contains($0) }
        if let playerClass {
            let own = ClassSkillUpgrade.skills(for: playerClass).map(\.id)
            for id in own where !data.skillLoadout.contains(id) {
                if data.skillLoadout.count >= 4 { data.skillLoadout.removeLast() }
                data.skillLoadout.insert(id, at: 0)
            }
            for id in own { data.activeSkillCounts[id] = max(data.activeSkillCounts[id] ?? 0, 10) }
        }
        ProgressionStore.data = data
        devRestart(wave: waves.wave)
    }

    /// Специализация без волны и монет; у 100-й заодно её ветка 30-й
    private func devSetSpec(_ spec: ClassSpec) {
        if let parent = spec.parent.flatMap(ClassSpecs.named) {
            ProgressionStore.data.specChoices[ClassSpecs.storageKey(for: parent)] = parent.id
        }
        ProgressionStore.data.specChoices[ClassSpecs.storageKey(for: spec)] = spec.id
        devRefreshBuild()
    }

    /// После смены специализации или уровня навыка: статы, здоровье, откаты навыков (сокращение отката)
    private func devRefreshBuild() {
        let hpBefore = player.maxHP
        recomputeStats()
        if player.maxHP > hpBefore { player.heal(player.maxHP - hpBefore) }
        installAbilities()
    }

    /// Окно развилки как после босса, но для любой: выбор — без волны и монет
    private func devSpecChoice(tier: Int) {
        guard let playerClass else {
            floatText("NO CLASS", at: player.position, color: DialogOverlay.red)
            return
        }
        let options = ClassSpecs.options(playerClass, tier: tier)
        guard !options.isEmpty else {
            floatText("PICK THE PREVIOUS SPEC FIRST", at: player.position, color: DialogOverlay.red)
            return
        }
        let choice = SpecChoiceOverlay(sceneSize: size, options: options, tier: tier)
        choice.onSelect = { [weak self] spec in
            self?.devSetSpec(spec)
            self?.dismissOverlay()
        }
        presentOverlay(choice)
    }

    /// Откаты навыков и рывка — сразу, зарядов не меньше пяти
    private func devSkillsReady() {
        for slot in abilitySlots {
            slot.update(deltaTime: .greatestFiniteMagnitude)
            if ProgressionStore.skillCount(slot.skillId) < 5 {
                ProgressionStore.data.activeSkillCounts[slot.skillId] = 5
            }
        }
        dashCooldownRemaining = 0
        refreshSkillCounts()
    }

    /// Навык в слоты или из слотов (не больше четырёх: при полных — вместо последнего), зарядов не меньше 10.
    /// Как в оружейной — в сохранение (в полигоне — до выхода из него)
    private func devToggleSkill(_ id: String) {
        var data = ProgressionStore.data
        if let index = data.skillLoadout.firstIndex(of: id) {
            data.skillLoadout.remove(at: index)
        } else {
            if data.skillLoadout.count >= 4 { data.skillLoadout.removeLast() }
            data.skillLoadout.append(id)
            data.activeSkillCounts[id] = max(data.activeSkillCounts[id] ?? 0, 10)
        }
        ProgressionStore.data = data
        installAbilities()
    }

    // MARK: Полигон

    /// Сцена в полигоне: волна стоит, если враги выключены; что после волны; кнопка DEV и метка в HUD.
    /// Задание дня из панели внутри полигона идёт по своим правилам
    fileprivate func applySandboxOnStart() {
        guard Sandbox.isActive else { return }
        if daily == nil {
            waves.debugHold = !Sandbox.enemies
            applySandboxAfterWave()
        }
        showSandboxLabel()
    }

    /// Новая сцена полигона — с теми же «враги выкл/вкл», что сейчас (пауза волны могла смениться во вкладке
    /// WAVE или после волны в режиме STOP)
    fileprivate func keepSandboxHold() {
        guard Sandbox.isActive, daily == nil else { return }
        Sandbox.enemies = !waves.debugHold
    }

    private func applySandboxAfterWave() {
        waves.repeatWave = Sandbox.afterWave != .next
        waves.holdNextWave = Sandbox.afterWave == .stop
    }

    /// «SANDBOX / NOT SAVED» под кнопкой DEV: монеты и окна результата в полигоне выглядят настоящими
    private func showSandboxLabel() {
        guard sandboxLabel == nil, let hud else { return }
        let label = SKLabelNode(fontNamed: Skin.boldFont)
        label.text = "SANDBOX\nNOT SAVED"
        label.numberOfLines = 2
        label.fontSize = 10
        label.fontColor = DialogOverlay.gold
        label.horizontalAlignmentMode = .center
        label.verticalAlignmentMode = .top
        label.position = CGPoint(x: hud.minimap.position.x, y: hud.minimap.position.y - 37 - 22 - 18)
        label.zPosition = 5
        hud.addChild(label)
        sandboxLabel = label
    }

    /// Полигон прямо в этом забеге: несохранённое — в сохранение, снимок, дальше ничего не пишется
    private func devEnterSandbox() {
        guard !Sandbox.isActive else { return }
        flushMeta()
        Sandbox.enter()
        if daily == nil { applySandboxAfterWave() }
        refreshDevHUDButton()
        showSandboxLabel()
    }

    /// Волна с начала на месте: враги прежней уходят без добычи и счёта, боссы остаются (KILL BOSSES)
    private func devLoadWave(_ number: Int) {
        devClearEnemies()
        waves.debugStart(wave: number)
    }

    private func devClearEnemies() {
        for enemy in enemies { enemy.despawn() }
        enemies.removeAll()
    }

    /// Вкладка SANDBOX. В забеге (`scene`) нажатие сразу меняет его на месте (первое включает полигон);
    /// в меню (`scene == nil`) — настройки, затем START (`start`)
    static func sandboxSections(scene: GameScene?, start: (() -> Void)? = nil) -> [DevPanelOverlay.Section] {
        typealias Action = DevPanelOverlay.Action
        typealias Section = DevPanelOverlay.Section
        let red = DialogOverlay.red
        let gold = DialogOverlay.gold
        let green = DialogOverlay.green
        // В задании дня волны и карта — его; сначала выйти из него в полигон на этой волне
        if let scene, scene.daily != nil {
            return [Section("IN A DAILY MISSION — THE SANDBOX STARTS AS A NORMAL WAVE \(scene.waves.wave)", [
                Action("SANDBOX HERE", tint: green) { [weak scene] in
                    guard let scene, !scene.isExiting else { return }
                    scene.flushMeta()
                    Sandbox.enter()
                    Sandbox.enemies = false
                    scene.devRestart(wave: scene.waves.wave)
                },
            ])]
        }
        // Настройки показывают саму сцену: её волну и стоит ли волна
        if let scene {
            Sandbox.wave = scene.waves.wave
            Sandbox.enemies = !scene.waves.debugHold
        }
        /// Нажатие: в забеге — включить полигон (если ещё нет), затем изменить сцену; в меню — только настройка
        func act(_ title: String, tint: SKColor? = nil, _ change: @escaping (GameScene?) -> Void) -> Action {
            Action(title, tint: tint, after: .stay) { [weak scene] in
                if let scene {
                    guard !scene.isExiting else { return }
                    scene.devEnterSandbox()
                }
                change(scene)
            }
        }
        func step(_ delta: Int) -> Action {
            act(delta > 0 ? "WAVE +\(delta)" : "WAVE −\(-delta)") { scene in
                Sandbox.wave = max(1, Sandbox.wave + delta)
                scene?.devLoadWave(Sandbox.wave)
            }
        }

        let status: Section
        if scene != nil {
            status = Sandbox.isActive
                ? Section("SANDBOX ON — NOTHING IS SAVED; EXIT RETURNS THE SAVE AS IT WAS", [
                    Action("EXIT SANDBOX", tint: red) { [weak scene] in scene?.endRun(to: .menu) },
                ])
                : Section("SANDBOX OFF — THIS RUN IS SAVED. ANY BUTTON BELOW TURNS IT ON", [
                    act("START SANDBOX", tint: green) { _ in },
                ])
        } else {
            status = Section("SANDBOX — A ROUND THAT CHANGES NOTHING IN THE SAVE", [
                Action("START", tint: green) { start?() },
            ])
        }

        let wave = Sandbox.wave
        let kind = GameRules.current.waves.isBossWave(wave) ? " · BOSS" : GameRules.current.waves.isMiniBossWave(wave) ? " · MINI-BOSS" : ""
        let controls = Section("WAVE \(wave)\(kind) · ENEMIES · AFTER THE WAVE", [
            step(-10), step(-1), step(1), step(10),
            act(Sandbox.enemies ? "ENEMIES: ON" : "ENEMIES: OFF", tint: Sandbox.enemies ? red : green) { scene in
                Sandbox.enemies.toggle()
                guard let scene else { return }
                scene.waves.debugHold = !Sandbox.enemies
                if !Sandbox.enemies { scene.devClearEnemies() }
            },
            act(Sandbox.afterWave.title, tint: Sandbox.afterWave == .stop ? nil : gold) { scene in
                let all = Sandbox.AfterWave.allCases
                Sandbox.afterWave = all[((all.firstIndex(of: Sandbox.afterWave) ?? 0) + 1) % all.count]
                scene?.applySandboxAfterWave()
            },
        ])

        let shown = scene?.biome.name ?? Sandbox.mapName ?? Biome.forWave(wave).name
        var maps = [act("BY WAVE", tint: Sandbox.mapName == nil ? green : nil) { scene in
            Sandbox.mapName = nil
            guard let scene else { return }
            scene.switchBiome(to: Biome.forWave(scene.waves.wave))
        }]
        maps += Sandbox.maps.map { map in
            act(Sandbox.title(map), tint: Sandbox.mapName == map ? green : nil) { scene in
                Sandbox.mapName = map
                guard let scene, let biome = Sandbox.map else { return }
                scene.switchBiome(to: biome)
            }
        }
        let mapSection = Section("MAP — NOW \(Sandbox.title(shown))\(Sandbox.mapName == nil ? " (BY WAVE)" : "")", maps)
        return [status, controls, mapSection]
    }

    /// Задание дня из панели: своя цель, правило, ствол; награда не начисляется (`devSandbox`)
    private func devStartMission(_ challenge: DailyChallenge) {
        guard !isExiting, let view else { return }
        isExiting = true
        flushMeta()
        let scene = GameScene(size: view.bounds.size, startWave: challenge.startWave, daily: challenge)
        scene.devSandbox = true
        scene.scaleMode = .resizeFill
        view.presentScene(scene, transition: .fade(withDuration: 0.3))
    }
}
#endif
