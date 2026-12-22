import SpriteKit

/// Босс — идентификатор из пакета игры (`content/bosses.json`): статы, кого зовёт, механика (`BossMechanic`)
/// и оформление ударов — в `def`. У зомби-игры — 10 больших боссов (волны 10, 20, …) и 4 мини-босса (5, 15, …).
/// Идентификаторы хранятся в сохранении (`defeatedBosses`, `boss_<id>` в бестиарии) и называют файлы
/// (`enemies/boss_<id>.webp`, `characters/boss_<id>/`, `sfx/boss_death_<id>`).
struct BossType: RawRepresentable, Hashable, CaseIterable, CustomStringConvertible {
    let rawValue: String
    let def: BossDef

    init?(rawValue: String) {
        guard let def = GameContent.current.boss(rawValue) else { return nil }
        self.init(def: def)
    }

    init(def: BossDef) {
        rawValue = def.id
        self.def = def
    }

    static var allCases: [BossType] { GameContent.current.bosses.map(BossType.init(def:)) }

    static func == (a: BossType, b: BossType) -> Bool { a.rawValue == b.rawValue }
    func hash(into hasher: inout Hasher) { hasher.combine(rawValue) }
    var description: String { rawValue }
    /// Имя картинок, кадров, звука смерти и постановок босса (`sprite` в пакете, по умолчанию — id)
    var art: String { def.sprite }

    /// Мини-босс: выходит на волнах 5, 15, 25… посреди обычной волны; полоса здоровья над ним,
    /// а не во весь экран, волна ждёт его смерти
    var isMini: Bool { Self.miniRotation.contains(self) }

    /// Мини-боссы по кругу (у зомби-игры: мясник — на 5, 45, 85…, король — на 15, 55…, капитан — на 25, 65…,
    /// ведьма — на 35, 75…)
    static var miniRotation: [BossType] { GameContent.current.miniRotation }

    /// Мини-босс волны N (`GameRules.Waves.isMiniBossWave`)
    static func miniForWave(_ wave: Int) -> BossType {
        miniRotation[GameRules.current.waves.miniBossIndex(wave: wave) % miniRotation.count]
    }

    /// Базовое HP мини-босса; сверху — общий `Difficulty.hpMod`. После сотой база идёт по кругу, как ротация
    /// больших боссов. Формула — `miniHP` в пакете: mul × (base + perWave × волна). Зомби-игра (замеры —
    /// DECISIONS.md, scripts/balance/mini_bench.sh): мясник 3 × (волна + 15) — автоприцел целит мини-босса как
    /// вдвое более близкого и мясник получает почти весь урон героя; король, капитан и ведьма — почти плоско,
    /// 0,7 / 0,9 / 0,6 × (45 + 0,2 × волна): их держит не толщина, а орда и крысы
    static func miniBaseHP(_ type: BossType, wave: Int) -> Int {
        let w = Double(max(5, (max(wave, 1) - 1) % 100 + 1))
        let f = type.def.miniHP
        return Int((f.mul * (f.base + f.perWave * w)).rounded())
    }

    /// Рисованные метки атак (`telegraph_<стиль>`): у мини-боссов зомби-игры своих нет — берут чужие
    /// (`telegraph` в пакете)
    func telegraphStyle(arrow: Bool) -> String { arrow ? def.telegraphArrow : def.telegraphCircle }

    /// Большие боссы по порядку волн 10, 20, …, 100 (зомби-игра — ротация 2.0.1)
    static var rotation: [BossType] { GameContent.current.bossRotation }

    /// Босс волны N (N кратно `bossEvery`); после последнего — по кругу
    static func forWave(_ wave: Int) -> BossType {
        rotation[GameRules.current.waves.bossIndex(wave: wave) % rotation.count]
    }

    var title: String { L(def.name) }

    typealias Stats = BossDef.Stats
    var stats: Stats { def.stats }
}

/// Босс: тяжёлый преследователь с иммунитетом к статусам,
/// опциональным призывом миньонов и жирным HP.
final class BossEntity: Entity {
    let type: BossType
    let sprite: SKSpriteNode
    let statuses = StatusEffectsComponent()

    let maxHP: Int
    /// Уязвимость (Стрелок, Алхимик): весь урон больше на долю, пока действует
    private(set) var exposure = Exposure()
    private(set) var hp: Int
    private(set) var isDead = false

    var summonTimer: TimeInterval = 0
    /// Сцена подставляет спавн миньонов
    var onSummon: ((EnemyType, Int) -> Void)?
    /// Удар по площади (центр, радиус, урон, статус, цвет телеграфа) — сцена бьёт игрока
    var onAreaAttack: ((CGPoint, CGFloat, Int, (StatusKind, TimeInterval)?, SKColor) -> Void)?
    /// Выстрел по игроку (откуда, урон, скорость)
    var onShoot: ((CGPoint, Int, CGFloat) -> Void)?
    /// Ведьма: огоньки-самонаводки (откуда, сколько, урон)
    var onWisps: ((CGPoint, Int, Int) -> Void)?
    /// Ведьма: ядовитая лужа (где, урон за тик)
    var onPuddle: ((CGPoint, Int) -> Void)?
    /// Ведьма: куда перенестись — точку выбирает сцена (свободное место в кадре подальше от героя); nil — некуда
    var onTeleport: ((BossEntity) -> CGPoint?)?
    /// Капитан: щит спереди (`FrontShield`); пуля в щит — искры (`onShieldBlock`)
    var shield: FrontShield?
    var shieldArc: SKShapeNode?
    var onShieldBlock: ((BossEntity, CGPoint) -> Void)?
    /// Ведьма: откат телепорта; пока переносится — неуязвима
    var blinkCooldown: TimeInterval = 2
    var isBlinking = false

    // Механики (BossMechanics.swift)
    weak var target: PlayerEntity?
    var chase: ChaseComponent!
    let waveMod: CGFloat
    var specialTimer: TimeInterval = 1.5
    var stateTimer: TimeInterval = 0
    var mechanicState = 0
    var chargeDirection = CGVector.zero
    var telegraph: SKNode?
    /// Механика phase в фазе: пули проходят насквозь без урона (`isPhased`)
    var isPhased = false
    var thresholdsLeft: [CGFloat] = [0.75, 0.5, 0.25]
    /// Механика charge: удар уже нанесён в текущем рывке
    var hitThisCharge = false
    /// Призыв после замаха (повелитель орды, крысиный король): сколько выпустить
    var pendingSummon = 0
    /// Замах периодического навыка уже показан (чумной, матка, король, призрак)
    var skillLeadShown = false
    /// Кадры навыка: подготовка и применение (`boss_<тип>_skill`, просьба владельца 18.12.2026);
    /// без них — кадры удара, как раньше
    private(set) lazy var skillFrames = EnemyAnimatorComponent.frameSet(boss: "\(type.art)_skill")

    /// Замах навыка: кадры подготовки на `duration` секунд
    func playSkillPrepare(_ duration: TimeInterval) {
        guard let skillFrames else { return }
        animator?.playPrepare(skillFrames, duration: duration)
    }

    /// Применение навыка (без кадров навыка — удар)
    func playSkillCast(duration: TimeInterval? = nil, loop: Bool = false) {
        guard let skillFrames, let animator else { playAttackAnimation(); return }
        animator.playCast(skillFrames, duration: duration, loop: loop)
    }

    func stopSkillAnimation() { animator?.stopSkill() }
    var onDeath: ((BossEntity) -> Void)?
    /// Прямое попадание игрока — для всплывающих цифр урона
    var onDamaged: ((Int, Bool, CGPoint) -> Void)?

    /// wave — номер волны: HP и урон по `Difficulty`, как у обычных врагов
    init(type: BossType, wave: Int, target: PlayerEntity) {
        self.type = type
        let stats = type.stats
        waveMod = Difficulty.damageMod(wave: wave)
        let baseHP = type.isMini ? BossType.miniBaseHP(type, wave: wave) : stats.baseHP
        // Ведьма (2.1): поздний рост здоровья вдвое меньше — на поздних волнах её заслоняет густая орда
        // (замер бегом по кругу: 75-я — 0,5 HP/с при полном росте)
        let hpMod = Difficulty.hpMod(wave: wave)
        maxHP = Int((CGFloat(baseHP) * (1 + (hpMod - 1) * type.def.hpGrowth)).rounded())
        hp = maxHP
        self.target = target

        let texture = AssetStore.texture(.enemies, "boss_\(type.art)")
        let aspect = texture.size().width / texture.size().height
        sprite = SKSpriteNode(texture: texture)
        sprite.size = CGSize(width: stats.height * aspect, height: stats.height)

        super.init()
        zPosition = GameConfig.Z.enemies + 1
        addChild(sprite)

        if stats.isEthereal {
            sprite.alpha = 0.7
        }

        let body = SKPhysicsBody(circleOfRadius: stats.height * 0.3)
        body.affectedByGravity = false
        body.allowsRotation = false
        body.linearDamping = 0
        body.mass = 5
        body.categoryBitMask = GameConfig.Physics.enemy
        body.collisionBitMask = stats.isEthereal
            ? 0
            : GameConfig.Physics.enemy | GameConfig.Physics.player | GameConfig.Physics.obstacle
        physicsBody = body

        // Боссы иммунны к статусам (ТЗ) — иконка мигает без эффекта. Мини-боссы тоже: статусных кадров у них нет
        statuses.isImmune = true
        thresholdsLeft = type.def.thresholds
        statuses.iconAnchorY = stats.height * 0.62

        addComponent(statuses)
        if let frames = EnemyAnimatorComponent.frameSet(boss: "\(type.art)") {
            let animator = EnemyAnimatorComponent(sprite: sprite, frames: frames, baseSpeed: stats.speed,
                                                   visualHeight: stats.height * (frames.referenceFill ?? 1))
            addComponent(animator)
            self.animator = animator
        }
        chase = ChaseComponent(target: target, speed: stats.speed, stopDistance: stats.height * 0.35, sprite: sprite)
        // Держится поодаль (ведьма — на расстоянии выстрела огоньками)
        if let keep = type.def.keepDistance {
            chase.stopDistance = keep.stop
            chase.retreatDistance = keep.retreat
        }
        if !stats.isEthereal { chase.bodyRadius = stats.height * 0.3 }
        addComponent(chase)
        if type.def.shield { addShield() }
        let melee = MeleeAttackComponent(
            target: target,
            damage: Int((CGFloat(stats.damage) * waveMod).rounded()),
            range: stats.height * 0.5,
            cooldown: 1.0,
            explodesOnAttack: false,
            inflicts: stats.inflicts
        )
        melee.onAttack = { [weak self] in self?.playAttackAnimation() }
        addComponent(melee)
        if type.isMini { addHealthBar() }
    }

    /// Капитан: щит поворачивается медленнее, чем у щитоносца (0,7 рад/с против 1) — обойти можно и пешком
    static let shieldTurnRate: CGFloat = 0.7

    private func addShield() {
        shield = FrontShield(turnRate: Self.shieldTurnRate, halfAngle: EnemyEntity.shieldHalfAngle,
                             block: EnemyEntity.shieldBlock)
        let height = type.stats.height
        let arc = FrontShield.groundArc(radius: height * 0.42, halfAngle: EnemyEntity.shieldHalfAngle)
        arc.position = CGPoint(x: 0, y: -height * 0.4)
        arc.yScale = 0.45
        addChild(arc)
        shieldArc = arc
    }

    /// Пуля спереди в поднятый щит
    func shieldCovers(_ origin: CGPoint) -> Bool {
        guard !isDead else { return false }
        return shield?.covers(origin, from: position) ?? false
    }

    /// Полоса здоровья над мини-боссом (у больших боссов — во весь экран, `HUDNode.showBoss`)
    private var healthFill: SKSpriteNode?
    private static let barSize = CGSize(width: 74, height: 7)

    private func addHealthBar() {
        let bar = SKNode()
        bar.name = "miniBar"
        bar.position = CGPoint(x: 0, y: type.stats.height * 0.56)
        bar.zPosition = 5
        let back = SKSpriteNode(color: SKColor(white: 0, alpha: 0.75),
                                size: CGSize(width: Self.barSize.width + 4, height: Self.barSize.height + 4))
        bar.addChild(back)
        let fill = SKSpriteNode(color: SKColor(red: 1, green: 0.45, blue: 0.15, alpha: 1), size: Self.barSize)
        fill.anchorPoint = CGPoint(x: 0, y: 0.5)
        fill.position = CGPoint(x: -Self.barSize.width / 2, y: 0)
        fill.zPosition = 1
        bar.addChild(fill)
        addChild(bar)
        healthFill = fill
    }

    /// Покадровая анимация (если есть кадры босса)
    private(set) var animator: EnemyAnimatorComponent?
    /// Постановка смерти, если у босса есть кадры смерти (ставится перед `onDeath`)
    private(set) var deathScript: BossDeathScript?

    /// Удар, выстрел, атака по площади, призыв — анимация атаки
    func playAttackAnimation() { animator?.playAttack() }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Пока встаёт из своих останков — не ходит, не атакует и неуязвим
    private(set) var isEmerging = false

    /// Выход босса: кадры смерти назад со своими эффектами (`EnemyEmerge.boss`); nil — кадров нет
    func emerge() -> BossDeathScript? {
        guard let animator, let set = EnemyAnimatorComponent.frameSet(boss: "\(type.art)_death") else { return nil }
        let script = EnemyEmerge.boss(type)
        isEmerging = true
        physicsBody?.velocity = .zero
        guard animator.playRise(set, timings: script.timings, completion: { [weak self] in self?.isEmerging = false }) != nil
        else {
            isEmerging = false
            return nil
        }
        return script
    }

    override func updateComponents(deltaTime dt: TimeInterval) {
        guard !isEmerging else { return }
        super.updateComponents(deltaTime: dt)
        exposure.tick(dt)

        if !isDead { updateMechanics(deltaTime: dt) }
    }

    func takeDamage(_ amount: Int) {
        guard !isDead, !isEmerging, !isBlinking else { return }
        #if DEBUG
        Bench.dealt += min(hp, amount)
        #endif
        hp -= amount
        healthFill?.xScale = max(0, CGFloat(hp) / CGFloat(maxHP))
        sprite.run(.sequence([
            .colorize(with: .white, colorBlendFactor: 0.7, duration: 0.05),
            .colorize(withColorBlendFactor: 0, duration: 0.1),
        ]))
        if hp <= 0 {
            isDead = true
            telegraph?.removeFromParent()
            childNode(withName: "phaseMist")?.removeFromParent()
            childNode(withName: "miniBar")?.removeFromParent()
            shieldArc?.removeFromParent()
            physicsBody = nil
            statuses.hideIcons()
            // Своя смерть по кадрам `boss_<тип>_death`: сцена играет эффекты постановки
            // (`deathScript.beats`) в такт кадрам, останки лежат и потом тают
            if let animator, let set = EnemyAnimatorComponent.frameSet(boss: "\(type.art)_death") {
                let script = BossDeathScript.script(for: type)
                deathScript = script
                onDeath?(self)
                sprite.removeAllActions()
                let duration = animator.playDeath(set, timings: script.timings) ?? script.duration
                zPosition = GameConfig.Z.enemies - 0.5
                run(.sequence([
                    .wait(forDuration: duration + script.hold),
                    .fadeOut(withDuration: 0.6),
                    .removeFromParent(),
                ]))
                return
            }
            onDeath?(self)
            // Без кадров смерти — агония: тело мигает белым и дрожит, пока по нему рвутся взрывы
            // (их рисует сцена), потом оседает и тает под финальным взрывом
            animator?.isActive = false
            let blink = SKAction.sequence([
                .colorize(with: .white, colorBlendFactor: 0.8, duration: 0.06),
                .colorize(withColorBlendFactor: 0, duration: 0.1),
            ])
            let shiver = SKAction.sequence([.moveBy(x: 4, y: 0, duration: 0.04), .moveBy(x: -8, y: 0, duration: 0.08),
                                            .moveBy(x: 4, y: 0, duration: 0.04)])
            sprite.run(.group([.repeat(blink, count: 7), .repeat(shiver, count: 7)]))
            run(.sequence([
                .wait(forDuration: 1.15),
                .group([.fadeOut(withDuration: 0.35), .scaleX(to: 1.15, y: 0.7, duration: 0.35)]),
                .removeFromParent(),
            ]))
        }
    }
}

// MARK: - Цель для оружия игрока
extension BossEntity: DamageableTarget {
    var targetPosition: CGPoint { position }
    var bodyRadius: CGFloat { type.stats.height * 0.3 }
    /// Ведьма в переносе — не цель
    var isDeadTarget: Bool { isDead || isBlinking }
    /// Для автоприцела «сначала мини-боссы» (`MetaStore.AimPriority`) мини-босс вдвое ближе, чем на деле. Большие
    /// боссы — как раньше: на их волнах приоритет не замерялся (матка, повелитель орды, мерзость окружены призванными)
    /// Ведьма держится поодаль — для прицела она ещё важнее (0,2), иначе посреди орды в неё не стреляли совсем
    /// (замер 19.12.2026: 0 урона за 89 с на 35-й)
    var aimWeight: CGFloat { type.def.aimWeight ?? (type.isMini ? 0.5 : 1) }
    var aimHP: Int { hp }
    var isBossTarget: Bool { true }

    func receiveDamage(_ amount: Int, isCrit: Bool) {
        guard !isPhased, !isBlinking else { return }
        let amount = exposure.multiplier > 1 ? Int((CGFloat(amount) * exposure.multiplier).rounded()) : amount
        onDamaged?(amount, isCrit, position)
        takeDamage(amount)
    }


    /// Капитан: пуля в поднятый щит теряет 80% (как у щитоносца), в бок, в спину и пока кричит — полностью
    func receiveShot(_ amount: Int, isCrit: Bool, from origin: CGPoint) {
        guard !isPhased, !isBlinking else { return }
        guard shieldCovers(origin), var shield else { receiveDamage(amount, isCrit: isCrit); return }
        onShieldBlock?(self, origin)
        let through = shield.pass(amount)
        self.shield = shield
        guard through > 0 else { return }
        receiveDamage(through, isCrit: false)
    }

    func expose(_ amount: CGFloat, for duration: TimeInterval) {
        guard !isDead else { return }
        exposure.apply(amount, for: duration)
    }

    func receiveStatus(_ kind: StatusKind, duration: TimeInterval) { statuses.apply(kind, duration: duration) }
}
