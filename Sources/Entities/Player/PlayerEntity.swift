import SpriteKit

/// Класс игрока: статы, стартовое оружие, набор абилок, цвет кольца-подложки
/// и вид в бою (DECISIONS.md).
/// Класс героя — идентификатор из пакета (`content/classes.json`); всё остальное — в `def`. Идентификатор хранится
/// в сохранении (`selectedClass`, `classKills`, ключи развилок). У зомби-игры — soldier, engineer, experimenter.
struct PlayerClass: RawRepresentable, Hashable, CaseIterable, CustomStringConvertible {
    let rawValue: String
    let def: ClassDef

    init?(rawValue: String) {
        guard let def = GameContent.current.playerClass(rawValue) else { return nil }
        self.init(def: def)
    }

    init(def: ClassDef) {
        rawValue = def.id
        self.def = def
    }

    /// Классы пакета в порядке файла (и карточек выбора)
    static var allCases: [PlayerClass] { GameContent.current.classes.map(PlayerClass.init(def:)) }

    static func == (a: PlayerClass, b: PlayerClass) -> Bool { a.rawValue == b.rawValue }
    func hash(into hasher: inout Hasher) { hasher.combine(rawValue) }
    var description: String { rawValue }

    /// Папка кадров в assets/characters; пока её нет — общий герой `hero`
    var skin: String { def.skin }
    var ringColor: SKColor { def.ring }
    var title: String { L(def.title) }
}

/// Сущность игрока: спрайт + кольцо класса + движение + оружие + статусы.
final class PlayerEntity: Entity {
    /// nil — базовый герой 2.0.1 (класс выбирается после первого босса)
    let playerClass: PlayerClass?
    let sprite: SKSpriteNode
    let movement: MovementComponent
    let weapon: WeaponComponent
    /// Ствол в руках: поворот к цели, отдача, точка дула для снарядов
    let weaponHold = WeaponHoldNode(heroHeight: GameConfig.playerHeight)
    private let stimAura = SKNode()
    private let shoutAura = SKNode()
    let statuses = StatusEffectsComponent()

    let animator: CharacterAnimatorComponent
    /// Папки замахов в крови: их кадры готовит фон (`Prewarm`), вход в забег не ждёт
    let woundedFolders: [String]
    /// Полоска HP над головой (как в 2.0.1): серая подложка + зелёная заливка
    /// Полоски здоровья и перезарядки
    private let bars = SKNode()
    /// Полоски поверх стен: в мини-карте герой у боковой стены уходил под неё вместе со здоровьем
    var barsOverWalls = false {
        didSet { bars.zPosition = barsOverWalls ? GameConfig.Z.walls + 5 - GameConfig.Z.player : 0 }
    }
    private let hpBarFill: SKSpriteNode
    private let reloadBack = SKSpriteNode(color: SKColor(white: 0.12, alpha: 0.9), size: .zero)
    private let reloadFill = SKSpriteNode(color: SKColor(red: 1, green: 0.72, blue: 0.2, alpha: 1), size: .zero)
    private let hpBarWidth: CGFloat

    /// Итоговые статы (апгрейды + класс + экипировка); пересобирает сцена
    var stats = PlayerStats()
    /// Погода и время суток (`world.json`): ставит сцена, враги читают при рождении
    var field = FieldModifiers() {
        didSet { statuses.durationMult = field.statuses }
    }
    /// Боевые эффекты усилений забега (`CombatExtras`): ставит сцена вместе со статами
    var extras = CombatExtras() {
        didSet {
            // Новый щит сразу заряжен; без щита — пузырь убирается
            if extras.shieldEvery == nil { shieldCharge = 0 } else if oldValue.shieldEvery == nil { shieldCharge = 1 }
            refreshShield()
        }
    }
    /// Заряд щита 0…1 (`shieldEvery`): полный снимает один удар
    private(set) var shieldCharge: Double = 0
    private var shieldBubble: SKShapeNode?
    /// Щит принял удар — сцена показывает надпись
    var onShield: (() -> Void)?
    private var killLifeAccumulator: Double = 0

    /// Убийство: лечение «1 HP за N убийств» (дробь копится)
    func didKill() {
        guard extras.lifePerKill > 0 else { return }
        killLifeAccumulator += extras.lifePerKill
        // Запас на сложение долей: пять раз по 1/5 — ровно 1
        let whole = Int(killLifeAccumulator + 1e-9)
        if whole > 0 { killLifeAccumulator -= Double(whole); heal(whole) }
    }

    private func refreshShield() {
        guard shieldCharge >= 1 else {
            shieldBubble?.removeFromParent()
            shieldBubble = nil
            return
        }
        guard shieldBubble == nil else { return }
        let bubble = SKShapeNode(circleOfRadius: GameConfig.playerHeight * 0.62)
        bubble.strokeColor = SKColor(red: 0.55, green: 0.85, blue: 1, alpha: 0.8)
        bubble.fillColor = SKColor(red: 0.5, green: 0.8, blue: 1, alpha: 0.12)
        bubble.lineWidth = 1.5
        bubble.zPosition = 4
        addChild(bubble)
        shieldBubble = bubble
    }

    /// Плата здоровьем за выбор события: мимо брони и щита, не убивает
    func payHealth(_ amount: Int) {
        hp = max(1, hp - amount)
        refreshHPBar()
    }
    /// Короткая неуязвимость после рывка (2.0.1: «Dash makes you invulnerable for a short time»)
    var invulnerableRemaining: TimeInterval = 0
    /// Дробный остаток регенерации
    private var regenAccumulator: CGFloat = 0

    /// Временные баффы от абилок (тикают в сцене)
    var adrenalineRemaining: TimeInterval = 0
    var shoutRemaining: TimeInterval = 0
    /// Стойкость специализаций (Джаггернаут после удара оземь, Симбиот в своём облаке): урон по герою вдвое меньше
    var guardRemaining: TimeInterval = 0
    /// Баффы из сундука: сколько осталось (adrenaline идёт в adrenalineRemaining, как у стимулятора)
    private(set) var buffs: [PlayerBuff: TimeInterval] = [:]
    private var buffRegenAccumulator: CGFloat = 0
    private var vampirismAccumulator: CGFloat = 0

    func has(_ buff: PlayerBuff) -> Bool {
        buff == .adrenaline ? adrenalineRemaining > 0 : (buffs[buff] ?? 0) > 0
    }

    func remaining(_ buff: PlayerBuff) -> TimeInterval {
        buff == .adrenaline ? adrenalineRemaining : buffs[buff] ?? 0
    }

    /// Бафф не копится: повтор продлевает до большего (TS applyBuff). Длительность — ×`buffDurationMult` класса
    /// (экспериментатору 2.0.1 — ×1.5, TS)
    func grant(_ buff: PlayerBuff, duration: TimeInterval) {
        let time = duration * (playerClass?.def.buffDurationMult ?? 1)
        if buff == .adrenaline {
            adrenalineRemaining = max(adrenalineRemaining, time)
            return
        }
        buffs[buff] = max(buffs[buff] ?? 0, time)
        if buff == .unstoppable {
            statuses.controlImmune = true
            statuses.clearControl()
        }
        // Патроны бесконечны с этой секунды, а не после долгой перезарядки
        if buff == .infiniteAmmo { weapon.instantReload() }
    }

    /// Усиление от ящика патронов (`rules.json` → `drops.ammo`, `boost`): одно, повтор продлевает, а не складывает
    struct Boost {
        let damage: CGFloat
        let attackSpeed: CGFloat
        let title: String
        let icon: String
    }
    private(set) var boost: Boost?
    private(set) var boostRemaining: TimeInterval = 0

    /// Длительность — как у баффов: ×`buffDurationMult` класса
    func grant(_ boost: Boost, duration: TimeInterval) {
        self.boost = boost
        boostRemaining = max(boostRemaining, duration * (playerClass?.def.buffDurationMult ?? 1))
    }

    /// Вампиризм: 5% нанесённого урона в HP (TS — 3%, но урон у нас мельче); дробь копится
    func didDealDamage(_ amount: Int) {
        guard has(.vampirism), hp > 0, hp < maxHP else { return }
        vampirismAccumulator += CGFloat(amount) * 0.05
        if vampirismAccumulator >= 1 {
            let whole = Int(vampirismAccumulator)
            vampirismAccumulator -= CGFloat(whole)
            heal(whole)
        }
    }

    private(set) var hp: Int = GameConfig.playerMaxHP
    private(set) var maxHP: Int = GameConfig.playerMaxHP
    /// Зовёт сцена при обнулении HP
    var onDeath: (() -> Void)?

    /// Итоговые боевые множители с учётом временных баффов
    var effectiveDamageMult: CGFloat {
        stats.damageMult * (shoutRemaining > 0 ? 1.5 : 1) * (boost?.damage ?? 1)
            * (stats.lastStand && CGFloat(hp) < CGFloat(maxHP) * 0.3 ? 1.3 : 1)
            * (CGFloat(hp) < CGFloat(maxHP) * CombatExtras.lowHP ? extras.lowHpDamageMult : 1)
            * (hp >= maxHP ? extras.fullHpDamageMult : 1)
    }
    var effectiveFireRateMult: CGFloat { stats.fireRateMult * (adrenalineRemaining > 0 ? 1.5 : 1) * (boost?.attackSpeed ?? 1) }
    var effectiveMoveSpeed: CGFloat {
        stats.moveSpeed
            * (adrenalineRemaining > 0 ? 1.5 : 1)
            * statuses.speedMultiplier
    }

    init(playerClass: PlayerClass?, weapon startWeapon: WeaponType = .starting) {
        self.playerClass = playerClass

        // Кадры класса (базовый герой — hero); окровавленный набор для вспышки урона
        let classSkin = playerClass?.skin ?? "hero"
        let skin = CharacterFrameSet.load(skin: classSkin) != nil ? classSkin : "hero"
        guard let frames = CharacterFrameSet.load(skin: skin) else {
            fatalError("Нет кадров персонажа: assets/characters/\(skin)")
        }
        woundedFolders = CharacterAttack.folders(skin: skin).map { "characters/" + $0 + CharacterAttack.damagedSuffix }
        sprite = SKSpriteNode(texture: nil)
        // Якорь спрайта — на земле, поэтому ставим его туда, где были ноги прежнего
        // спрайта с якорем в центре: кольцо, физика и иконки статусов не сдвигаются
        sprite.position = CGPoint(x: 0, y: -GameConfig.playerHeight / 2)
        animator = CharacterAnimatorComponent(
            sprite: sprite,
            normal: frames,
            damaged: CharacterFrameSet.load(skin: skin + "_damage"),
            attacks: CharacterAttack.folders(skin: skin).compactMap(CharacterAttack.load),
            characterHeight: GameConfig.playerHeight
        )
        // Ширина тела — по пропорциям персонажа, а не кадра: холст кадра шире из-за рук и ног в беге
        let body = CGSize(width: GameConfig.playerHeight * GameConfig.playerBodyAspect, height: GameConfig.playerHeight)
        // Пропорции полоски сняты со скриншота 2.0.1: 29×3.3 pt над героем ростом 33 pt,
        // зазор 11 pt над макушкой
        hpBarWidth = GameConfig.playerHeight * 0.88
        hpBarFill = SKSpriteNode(color: SKColor(red: 0.2, green: 0.8, blue: 0.2, alpha: 1),
                                 size: CGSize(width: hpBarWidth, height: GameConfig.playerHeight * 0.1))

        movement = MovementComponent(speed: GameConfig.playerMoveSpeed)
        weapon = WeaponComponent(type: startWeapon)

        super.init()
        zPosition = GameConfig.Z.player

        // В 2.0.1 кольца под героем нет — только мягкая тень
        let shadow = SKShapeNode(ellipseOf: CGSize(width: body.width * 0.9, height: body.width * 0.3))
        shadow.strokeColor = .clear
        shadow.fillColor = SKColor(white: 0, alpha: 0.3)
        shadow.position = CGPoint(x: 0, y: -body.height * 0.5)
        shadow.zPosition = -1
        addChild(shadow)
        addChild(sprite)
        addChild(weaponHold)
        weaponHold.show(startWeapon)
        // Ауры баффов под ногами: стимулятор — красная, боевой клич — золотая (рисованные кольца
        // `effects/aura_stim`, `aura_shout`; без картинки — прежний эллипс)
        for (aura, name, color, scale) in [(stimAura, "aura_stim", SKColor(red: 1, green: 0.25, blue: 0.2, alpha: 1), 1.0),
                                           (shoutAura, "aura_shout", SKColor(red: 1, green: 0.8, blue: 0.2, alpha: 1), 1.25)] {
            aura.position = CGPoint(x: 0, y: -body.height * 0.5)
            aura.zPosition = -0.9
            aura.isHidden = true
            addChild(aura)
            if let ring = VFX.groundRing(name, radius: body.width * 0.62 * scale, squash: 0.34) {
                aura.addChild(ring)
                continue
            }
            let shape = SKShapeNode(ellipseOf: CGSize(width: body.width * 1.2 * scale, height: body.width * 0.4 * scale))
            shape.strokeColor = color
            shape.lineWidth = 2
            shape.glowWidth = 3
            shape.fillColor = color.withAlphaComponent(0.15)
            shape.run(.repeatForever(.sequence([
                .group([.scale(to: 1.12, duration: 0.35), .fadeAlpha(to: 0.55, duration: 0.35)]),
                .group([.scale(to: 0.94, duration: 0.35), .fadeAlpha(to: 1, duration: 0.35)]),
            ])))
            aura.addChild(shape)
        }

        let hpBarY = GameConfig.playerHeight / 2 + GameConfig.playerHeight * 0.38
        let hpBarBack = SKSpriteNode(color: SKColor(white: 0.18, alpha: 1), size: hpBarFill.size)
        hpBarBack.position = CGPoint(x: 0, y: hpBarY)
        hpBarBack.zPosition = 5
        bars.name = "bars"
        addChild(bars)
        bars.addChild(hpBarBack)
        hpBarFill.anchorPoint = CGPoint(x: 0, y: 0.5)
        hpBarFill.position = CGPoint(x: -hpBarWidth / 2, y: hpBarY)
        hpBarFill.zPosition = 6
        bars.addChild(hpBarFill)

        // Перезарядка — полоска под полоской здоровья: смотреть в угол экрана посреди боя некогда
        reloadBack.size = CGSize(width: hpBarWidth, height: GameConfig.playerHeight * 0.08)
        reloadBack.position = CGPoint(x: 0, y: hpBarY - GameConfig.playerHeight * 0.13)
        reloadBack.zPosition = 5
        reloadBack.isHidden = true
        reloadFill.size = reloadBack.size
        reloadFill.anchorPoint = CGPoint(x: 0, y: 0.5)
        reloadFill.position = CGPoint(x: -hpBarWidth / 2, y: 0)
        reloadFill.zPosition = 1
        reloadBack.addChild(reloadFill)
        bars.addChild(reloadBack)

        // Физика: тяжёлый круг у ног — толпа не сдвигает игрока
        let physics = SKPhysicsBody(circleOfRadius: body.width * 0.4)
        physics.affectedByGravity = false
        physics.allowsRotation = false
        physics.linearDamping = 0
        physics.mass = 10
        physics.categoryBitMask = GameConfig.Physics.player
        physics.collisionBitMask = GameConfig.Physics.enemy | GameConfig.Physics.obstacle
        physics.contactTestBitMask = 0
        physicsBody = physics

        statuses.iconAnchorY = body.height * 0.65
        statuses.onTickDamage = { [weak self] damage, kind in self?.takeDoTDamage(damage, by: .status(kind)) }

        addComponent(movement)
        addComponent(weapon)
        addComponent(statuses)
        addComponent(animator)
    }

    override func updateComponents(deltaTime dt: TimeInterval) {
        // Темп анимации — от фактической скорости: наклон джойстика, баффы, замедление, оцепенение
        let input = movement.input
        animator.speedFactor = hypot(input.dx, input.dy) * movement.speed / GameConfig.playerMoveSpeed
        // 35% здоровья и меньше — герой залит кровью (второй набор кадров)
        animator.lowHealth = hp > 0 && CGFloat(hp) <= CGFloat(maxHP) * 0.35
        super.updateComponents(deltaTime: dt)
        weaponHold.show(weapon.type)
        weaponHold.update(deltaTime: dt)
        reloadBack.isHidden = !weapon.isReloading
        if weapon.isReloading { reloadFill.xScale = max(0.02, weapon.reloadProgress) }
        stimAura.isHidden = adrenalineRemaining <= 0
        // Стойкость — то же золотое сияние, что у клича: оба режут урон вдвое
        shoutAura.isHidden = shoutRemaining <= 0 && guardRemaining <= 0
        // Пока стреляем — смотрим на цель (даже пятясь), потом — по ходу движения
        if weaponHold.aimHold > 0 { setSpriteLeft(weaponHold.isFacingLeft) }
    }

    /// Кадры нарисованы лицом вправо; при движении влево зеркалим
    func face(dx: CGFloat) {
        guard abs(dx) > 0.05, weaponHold.aimHold <= 0 else { return }
        setSpriteLeft(dx < 0)
        weaponHold.setFacing(left: dx < 0)
    }

    private func setSpriteLeft(_ left: Bool) {
        #if DEBUG
        if (sprite.xScale < 0) != left, Self.logFlips {
            print("FLIP t=\(String(format: "%.2f", CACurrentMediaTime())) left=\(left) aim=\(weaponHold.aimHold > 0) move=\(String(format: "%.2f", movement.input.dx))")
        }
        #endif
        sprite.xScale = left ? -abs(sprite.xScale) : abs(sprite.xScale)
    }

    /// Смотрит влево (спрайт отражён) — куда ставить баррикаду, если врагов рядом нет
    var isFacingLeft: Bool { sprite.xScale < 0 }

    #if DEBUG
    func debugSetHP(_ value: Int) { hp = max(1, min(maxHP, value)); refreshHPBar() }
    var debugSpriteLeft: Bool { sprite.xScale < 0 }
    var debugFrame: String { animator.debugFrame }
    private static let logFlips = ProcessInfo.processInfo.arguments.contains("-demoFlipLog")
    #endif

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Регенерация и таймеры игрока (сцена зовёт каждый кадр)
    func tick(deltaTime dt: TimeInterval) {
        clock += dt
        invulnerableRemaining = max(0, invulnerableRemaining - dt)
        if boost != nil {
            boostRemaining = max(0, boostRemaining - dt)
            if boostRemaining == 0 { boost = nil }
        }
        if let every = extras.shieldEvery, shieldCharge < 1 {
            shieldCharge = min(1, shieldCharge + dt / every)
            if shieldCharge >= 1 { refreshShield() }
        }
        if !buffs.isEmpty {
            for (buff, left) in buffs {
                if left - dt <= 0 { buffs.removeValue(forKey: buff) } else { buffs[buff] = left - dt }
            }
            statuses.controlImmune = has(.unstoppable)
            // Регенерация (TS): 5% максимума HP в секунду
            if has(.regeneration), hp > 0, hp < maxHP {
                buffRegenAccumulator += CGFloat(maxHP) * 0.05 * CGFloat(dt)
                if buffRegenAccumulator >= 1 {
                    let whole = Int(buffRegenAccumulator)
                    buffRegenAccumulator -= CGFloat(whole)
                    heal(whole)
                }
            }
        }
        guard stats.hpRegenPerSecond > 0, hp > 0, hp < maxHP else { return }
        regenAccumulator += stats.hpRegenPerSecond * CGFloat(dt)
        if regenAccumulator >= 1 {
            let whole = Int(regenAccumulator)
            regenAccumulator -= CGFloat(whole)
            heal(whole)
        }
    }

    /// Новые статы: максимум HP из них (прибавка лечит на разницу)
    func apply(stats newStats: PlayerStats) {
        stats = newStats
        // Без лечения на разницу: иначе снятие/надевание вещи с Max HP лечило бы по кругу
        let newMax = newStats.maxHP
        maxHP = newMax
        hp = min(hp, maxHP)
        refreshHPBar()
    }

    /// Уворот — сцена показывает «DODGE!»
    var onDodge: (() -> Void)?
    /// Сколько урона прошло — сцена копит и показывает сумму над головой
    var onHurt: ((Int) -> Void)?

    #if DEBUG
    /// Замер баланса (`-demoSink`): урон считается после уворота и брони, но HP не убывает
    static let benchSink = ProcessInfo.processInfo.arguments.contains("-demoSink")
    var benchRawDamage = 0
    var benchTakenDamage = 0
    var benchDodges = 0
    var benchHits = 0
    /// Прошедший урон по источникам (melee / projectile / explosion / dot) — и без `-demoSink`
    var benchTakenBySource: [String: Int] = [:]
    #endif

    /// Откуда пришёл урон — от этого зависит уворот
    enum DamageSource {
        /// Удар вплотную — полный шанс уворота
        case melee
        /// Вражеский снаряд — уворот вдвое реже
        case projectile
        /// Взрыв и удар по площади (подрывник, круги боссов) — без уворота: от них уходят ногами
        case explosion

        var dodgeFactor: CGFloat {
            switch self {
            case .melee: return 1
            case .projectile: return 0.5
            case .explosion: return 0
            }
        }

        var logKind: DamageLog.Kind {
            switch self {
            case .melee: return .melee
            case .projectile: return .projectile
            case .explosion: return .explosion
            }
        }
    }

    /// Кто ранил героя в последние секунды — для экрана гибели
    private(set) var damageLog = DamageLog()
    /// Время боя героя
    private var clock: TimeInterval = 0

    /// Оглушённый герой (крикун) уворачивается вчетверо реже
    static let stunnedDodgeFactor: CGFloat = 0.25

    /// Шанс уворота от урона этого вида
    func dodgeChance(against source: DamageSource) -> CGFloat {
        let stunned = statuses.active[.stun] != nil
        return stats.dodgeChance * source.dodgeFactor * (stunned ? Self.stunnedDodgeFactor : 1)
    }

    /// Входящий урон от врагов: неуязвимость рывка, уворот (по виду урона), броня ×100/(100+armor)
    /// false — урон не прошёл (неуязвимость, уворот, щит усиления)
    @discardableResult
    func takeDamage(_ amount: Int, source: DamageSource = .melee, by origin: DamageOrigin? = nil) -> Bool {
        guard hp > 0, invulnerableRemaining <= 0 else { return false }
        #if DEBUG
        if Self.benchSink { benchRawDamage += amount; benchHits += 1 }
        #endif
        let dodge = dodgeChance(against: source)
        if dodge > 0, CGFloat.random(in: 0..<1) < dodge {
            #if DEBUG
            if Self.benchSink { benchDodges += 1; return false }
            #endif
            onDodge?()
            return false
        }
        if shieldCharge >= 1 {
            shieldCharge = 0
            refreshShield()
            onShield?()
            return false
        }
        var scaled = CGFloat(amount) * 100 / (100 + stats.armor)
        // Боевой клич и бафф «Defence» режут урон вдвое; вместе — всё равно вдвое
        if shoutRemaining > 0 || has(.defence) || guardRemaining > 0 { scaled *= 0.5 }
        let reduced = max(1, Int(scaled.rounded()))
        #if DEBUG
        benchTakenBySource["\(source)", default: 0] += reduced
        if Self.benchSink { benchTakenDamage += reduced; return true }
        #endif
        onHurt?(reduced)
        damageLog.add(min(hp, reduced), kind: source.logKind, origin: origin, at: clock)
        hp = max(0, hp - reduced)
        refreshHPBar()
        SFXManager.shared.play(.hurt, volume: 0.9)
        Haptics.medium()
        flashDamage()
        if hp == 0 {
            onDeath?()
        }
        return true
    }

    /// Тики DoT: не уворачиваются и не режутся бронёй
    func takeDoTDamage(_ amount: Int, by origin: DamageOrigin? = nil) {
        guard hp > 0, invulnerableRemaining <= 0 else { return }
        #if DEBUG
        benchTakenBySource["dot", default: 0] += amount
        if Self.benchSink { benchRawDamage += amount; benchTakenDamage += amount; return }
        #endif
        damageLog.add(min(hp, amount), kind: .overTime, origin: origin, at: clock)
        hp = max(0, hp - amount)
        refreshHPBar()
        if hp == 0 {
            onDeath?()
        }
    }

    /// Удар оружием ближнего боя нарисованным замахом героя (`<скин>_attack`, если он есть для этого оружия):
    /// герой смотрит на цель, оружие в руках на время замаха прячется. false — замаха нет, взмахивает оружие.
    /// У эволюции без своих кадров — замах исходного оружия
    func playAttack(weapon: WeaponType, angle: CGFloat, duration: TimeInterval) -> Bool {
        guard animator.playAttack(weapon: weapon.rawValue, duration: duration)
            || animator.playAttack(weapon: weapon.baseID, duration: duration) else { return false }
        weaponHold.keepAim(angle: angle, holdFor: duration + 0.2)
        weaponHold.isHidden = true
        removeAction(forKey: "attackHold")
        run(.sequence([.wait(forDuration: duration), .run { [weak self] in
            guard let self, self.hp > 0 else { return }
            self.weaponHold.isHidden = false
        }]), withKey: "attackHold")
        return true
    }

    /// Падение замертво: кадры `<скин>_death` (у класса — только свои, чужой костюм не подставляем),
    /// ствол и ауры убираются.
    /// Возвращает длительность или nil, если кадров смерти нет.
    func playDeath() -> TimeInterval? {
        let own = (playerClass?.skin ?? "hero") + "_death"
        guard let set = CharacterFrameSet.load(skin: own) else { return nil }
        let frames = set.frames("death")
        guard !frames.isEmpty else { return nil }
        removeComponent(ofType: CharacterAnimatorComponent.self)
        weaponHold.isHidden = true
        stimAura.isHidden = true
        shoutAura.isHidden = true
        sprite.removeAllActions()
        sprite.colorBlendFactor = 0
        sprite.anchorPoint = set.anchor
        let size = set.spriteSize(characterHeight: GameConfig.playerHeight)
        sprite.size = size
        sprite.texture = frames[0]
        let fps = 10.0
        sprite.run(.animate(with: frames, timePerFrame: 1 / fps))
        return Double(frames.count) / fps
    }

    /// Возрождение (видео за награду после гибели): здоровье — доля максимума, кадры и ствол обратно,
    /// короткая неуязвимость, статусы сняты
    func revive(health fraction: Double, shield: TimeInterval) {
        damageLog.reset()
        hp = max(1, Int((Double(maxHP) * fraction).rounded()))
        refreshHPBar()
        animator.restart()
        if component(ofType: CharacterAnimatorComponent.self) == nil { addComponent(animator) }
        weaponHold.isHidden = false
        statuses.clearControl()
        invulnerableRemaining = shield
        let blink = SKAction.sequence([.fadeAlpha(to: 0.4, duration: 0.15), .fadeAlpha(to: 1, duration: 0.15)])
        sprite.run(.sequence([.repeat(blink, count: Int(max(1, shield / 0.3))), .fadeAlpha(to: 1, duration: 0)]))
    }

    /// Здоровье из записи забега (`RunSave`)
    func restore(hp value: Int) {
        hp = max(1, min(maxHP, value))
        refreshHPBar()
    }

    func heal(_ amount: Int) {
        guard hp > 0 else { return }
        hp = min(maxHP, hp + amount)
        refreshHPBar()
    }

    private func refreshHPBar() {
        hpBarFill.size.width = hpBarWidth * max(0, min(1, CGFloat(hp) / CGFloat(max(1, maxHP))))
    }

    /// Короткая вспышка окровавленными кадрами при получении удара
    func flashDamage() {
        animator.flashDamage(duration: 0.15)
    }
}
