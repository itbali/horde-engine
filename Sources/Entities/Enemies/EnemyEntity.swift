import SpriteKit

/// Обычный враг: спрайт + погоня + контактная атака + приёмник статусов.
final class EnemyEntity: Entity {
    let type: EnemyType
    /// Элементальный вариант (nil — базовый скин)
    let element: EnemyElement?
    let sprite: SKSpriteNode
    let statuses = StatusEffectsComponent()

    private(set) var hp: Int
    let maxHP: Int
    let isElite: Bool
    /// Уязвимость (Стрелок, Алхимик): весь урон больше на долю, пока действует
    private(set) var exposure = Exposure()
    private(set) var isDead = false
    /// Текущий суффикс спрайта по статусу (_fire/_poison/_ice/_frozen), как в 2.0.1
    private var statusSuffix = ""
    /// Размер статичного спрайта (базовый и статусные варианты)
    private let staticSize: CGSize
    /// Покадровая анимация и базовый набор кадров с ростом на экране
    private var animator: EnemyAnimatorComponent?
    private var baseFrames: (set: CharacterFrameSet, height: CGFloat)?
    /// Зовёт сцена/спавнер для учёта убийств, дропа XP и очистки списков
    var onDeath: ((EnemyEntity, _ killedByPlayer: Bool) -> Void)?
    /// Прямое попадание игрока — для всплывающих цифр урона (DoT не шлёт)
    var onDamaged: ((Int, Bool, CGPoint) -> Void)?

    /// wave — номер волны: HP и урон по `Difficulty` (до 30-й — ×(1 + 0.01·(wave−1)) как в 2.0.1/TS),
    /// плюс случайный разброс 0.9–1.1 на размер, HP и урон (2.0.1/TS spawnStore).
    /// isElite — элита поздних волн: крепче, больнее, крупнее, с аурой и втрое большей наградой
    /// generation — поколение делящегося (2.1): 0 — целый, 1 — половинка, 2 — четвертинка (`Split`)
    init(type: EnemyType, element: EnemyElement? = nil, wave: Int = 1, target: PlayerEntity, isElite: Bool = false,
         generation: Int = 0) {
        self.type = type
        self.element = element
        self.isElite = isElite
        self.generation = generation
        let split = Split.of(generation)
        let stats = type.stats
        let randomMod = CGFloat.random(in: 0.9...1.1)
        let eliteHP = isElite ? Difficulty.eliteHP : 1
        let eliteDamage = isElite ? Difficulty.eliteDamage : 1
        // Погода и время суток — здесь: через этот вход проходят все обычные враги (волна, события, свита, половинки)
        let field = target.field
        maxHP = max(1, Int((CGFloat(stats.maxHP) * randomMod * Difficulty.hpMod(wave: wave) * eliteHP * split.hp * field.enemyHP).rounded()))
        self.hp = maxHP
        let damage = max(1, Int((CGFloat(stats.damage) * randomMod * Difficulty.damageMod(wave: wave) * eliteDamage
                                 * split.damage * field.enemyDamage).rounded()))
        let height = stats.height * randomMod * (isElite ? Difficulty.eliteScale : 1) * split.size

        let textureName = element.map { "\(type.art)_\($0.rawValue)" } ?? type.art
        let texture = AssetStore.texture(.enemies, textureName)
        let aspect = texture.size().width / texture.size().height
        sprite = SKSpriteNode(texture: texture)
        sprite.size = CGSize(width: height * aspect, height: height)
        staticSize = sprite.size

        super.init()
        zPosition = GameConfig.Z.enemies
        addChild(sprite)

        if stats.isEthereal {
            sprite.alpha = 0.65
        }
        if isElite { addEliteAura(height: height) }

        // Физика: круг у ног; ghost ни с чем не сталкивается
        let body = SKPhysicsBody(circleOfRadius: stats.height * 0.28 * split.size)
        body.affectedByGravity = false
        body.allowsRotation = false
        body.linearDamping = 0
        body.mass = 0.05
        body.categoryBitMask = GameConfig.Physics.enemy
        body.collisionBitMask = stats.isEthereal
            ? 0
            : GameConfig.Physics.enemy | GameConfig.Physics.player | GameConfig.Physics.obstacle
        body.contactTestBitMask = 0
        physicsBody = body

        statuses.iconAnchorY = stats.height * 0.62
        statuses.dotMultiplier = 0.2
        statuses.showsIcons = false
        statuses.durationMult = field.statuses
        statuses.onTickDamage = { [weak self] damage, _ in self?.takeDamage(damage, fromDoT: true) }

        addComponent(statuses)
        if let frames = EnemyAnimatorComponent.frameSet(enemy: textureName) {
            let visual = height * (frames.referenceFill ?? 1)
            let animator = EnemyAnimatorComponent(sprite: sprite, frames: frames, baseSpeed: stats.speed,
                                                   visualHeight: visual)
            addComponent(animator)
            self.animator = animator
            baseFrames = (frames, visual)
        }
        let chase = ChaseComponent(target: target, speed: stats.speed * split.speed * field.enemySpeed,
                                   stopDistance: stats.attackRange * 0.8 * split.size, sprite: sprite)
        // Держится поодаль (плевальщик, крикун, гранатомётчик, некромант — `keepDistance` в пакете)
        if let keep = type.def.keepDistance {
            chase.stopDistance = keep.stop
            chase.retreatDistance = keep.retreat
        }
        addComponent(chase)
        if type.def.shield { addShieldArc(height: height) }
        let melee = MeleeAttackComponent(
            target: target,
            damage: damage,
            range: stats.attackRange * split.size,
            cooldown: stats.attackCooldown,
            explodesOnAttack: stats.explodesOnAttack,
            inflicts: type.contactStatus.map { ($0.kind, $0.duration) },
            inflictChance: type.contactStatus?.chance ?? 1
        )
        melee.onAttack = { [weak self] in self?.animator?.playAttack() }
        addComponent(melee)
    }

    /// Элита: пульсирующее красно-оранжевое кольцо у ног и два огонька над головой
    private func addEliteAura(height: CGFloat) {
        // Рисованное кольцо адского огня (`effects/aura_elite`); без картинки — прежний эллипс
        if let aura = VFX.groundRing("aura_elite", radius: height * 0.36, squash: 0.34, spin: 4) {
            aura.position = CGPoint(x: 0, y: -height * 0.46)
            aura.zPosition = -1
            addChild(aura)
            return
        }
        let ring = SKShapeNode(ellipseOf: CGSize(width: height * 0.7, height: height * 0.24))
        ring.strokeColor = SKColor(red: 1, green: 0.35, blue: 0.15, alpha: 0.9)
        ring.lineWidth = 2.5
        ring.glowWidth = 3
        ring.fillColor = SKColor(red: 1, green: 0.3, blue: 0.1, alpha: 0.18)
        ring.position = CGPoint(x: 0, y: -height * 0.46)
        ring.zPosition = -1
        addChild(ring)
        ring.run(.repeatForever(.sequence([.group([.scale(to: 1.12, duration: 0.5), .fadeAlpha(to: 0.6, duration: 0.5)]),
                                           .group([.scale(to: 1, duration: 0.5), .fadeAlpha(to: 1, duration: 0.5)])])))
    }

    /// Дальние атаки 2.0.1: spitter плюёт (`onShootRequest`), screamer кричит (`onScreamRequest`)
    var onShootRequest: ((EnemyEntity) -> Void)?
    var onScreamRequest: ((EnemyEntity) -> Void)?
    /// Особые атаки (`EnemyAttacks`): бес дышит огнём, кристальный бьёт лучом, механический кидает гранату
    var onFlameRequest: ((EnemyEntity) -> Void)?
    var onLaserRequest: ((EnemyEntity) -> Void)?
    var onGrenadeRequest: ((EnemyEntity) -> Void)?
    /// Новые (18.12.2026): прыгун просит прыжок, землерой сообщает «ушёл под землю / вылезает / вылез»,
    /// щитоносец — что пуля ушла в щит (искры, звон)
    var onLeapRequest: ((EnemyEntity) -> Void)?
    var onBurrowEvent: ((EnemyEntity, BurrowPhase) -> Void)?
    var onShieldBlock: ((EnemyEntity, CGPoint) -> Void)?
    private(set) var specialCooldown: TimeInterval = .random(in: 0.5...1.5)
    // MARK: Щитоносец

    /// Щит спереди (`FrontShield`): поворачивается к герою не быстрее `shieldTurnRate` — обойти сбоку можно
    /// рывком или бегом по кругу. Спереди (±`shieldHalfAngle`) пули теряют 80% урона
    private(set) var shield: FrontShield?
    var shieldAngle: CGFloat { shield?.angle ?? 0 }
    static let shieldTurnRate: CGFloat = 1.0
    static let shieldHalfAngle: CGFloat = .pi * 0.36
    static let shieldBlock: CGFloat = 0.8
    private(set) var shieldArc: SKShapeNode?

    // MARK: Землерой

    enum BurrowPhase { case down, warning, up }
    /// Под землёй: не цель (`isDeadTarget`), сквозь препятствия, бугор ползёт к герою
    private(set) var isBurrowed = false
    private var burrowTimer: TimeInterval = 0
    private var surfacing = false
    private var mound: SKNode?
    private var burrowSpeed: CGFloat?

    #if DEBUG
    /// Стоит для снимка (`-demoStatuses`): без особых атак
    var isPosing = false
    /// Вылезти сейчас, не дожидаясь SKAction (тесты)
    func debugSurface() { surface() }
    #endif

    /// Замах особой атаки: стоит на месте, скорость погони вернётся по истечении
    private var holdTimer: TimeInterval = 0
    private var heldSpeed: CGFloat?

    /// Замереть на время замаха (прицел луча, выдох огня, бросок)
    func holdStill(for duration: TimeInterval) {
        guard let chase = component(ofType: ChaseComponent.self) else { return }
        if heldSpeed == nil { heldSpeed = chase.speed }
        chase.speed = 0
        physicsBody?.velocity = .zero
        holdTimer = max(holdTimer, duration)
    }

    func playAttackAnimation() { animator?.playAttack() }

    /// Спавнер просит вылезти в кадре (`EnemyEmerge`), а не прийти из-за края
    var wantsEmerge = false
    /// Пока встаёт из земли — не ходит и не бьёт (по нему уже можно стрелять)
    private(set) var isEmerging = false

    /// Вылезти: кадры смерти назад (встаёт из своих останков), у exploder — вспухает из лужи.
    /// Возвращает постановку эффектов — её играет сцена
    func emerge() -> BossDeathScript {
        let (script, fadeIn) = EnemyEmerge.script(for: type)
        isEmerging = true
        physicsBody?.velocity = .zero
        let done: () -> Void = { [weak self] in self?.isEmerging = false }
        var duration: TimeInterval = 0.4
        if let animator, let set = EnemyAnimatorComponent.frameSet(enemy: type.art + "_death"),
           let rise = animator.playRise(set, timings: script.timings, completion: done) {
            duration = rise
        } else {
            sprite.setScale(0.3)
            sprite.run(.sequence([.scale(to: 1, duration: duration), .run(done)]))
        }
        if fadeIn {
            let alpha = sprite.alpha
            sprite.alpha = 0
            sprite.run(.fadeAlpha(to: alpha, duration: duration))
        }
        return script
    }

    override func updateComponents(deltaTime dt: TimeInterval) {
        guard !isEmerging else { return }
        super.updateComponents(deltaTime: dt)
        exposure.tick(dt)
        refreshStatusSprite()
        applyStatusTint()
        updateStatusOverlay(dt)
        if holdTimer > 0 {
            holdTimer -= dt
            if holdTimer <= 0, let speed = heldSpeed {
                component(ofType: ChaseComponent.self)?.speed = speed
                heldSpeed = nil
            }
        }
        guard !isDead, let target = component(ofType: MeleeAttackComponent.self)?.target else { return }
        if shield != nil { turnShield(toward: target.position, dt: dt) }
        if isBurrowed { updateBurrow(dt: dt, target: target); return }
        guard statuses.canAct else { return }
        #if DEBUG
        guard !isPosing else { return }
        #endif
        specialCooldown -= dt
        guard specialCooldown <= 0 else { return }
        let distance = hypot(target.position.x - position.x, target.position.y - position.y)
        // Особая атака вида (блок `special` в пакете): срабатывает строго между min и max до героя
        guard let special = type.def.special,
              distance > special.min,
              distance < (special.reachMultiple.map { type.stats.attackRange * $0 } ?? special.max),
              special.kind != .raise || raisesLeft > 0 else {
            specialCooldown = 0.25
            return
        }
        specialCooldown = special.cooldown
        switch special.kind {
        case .spit: onShootRequest?(self)
        case .scream: onScreamRequest?(self)
        case .flame: onFlameRequest?(self)
        case .laser: onLaserRequest?(self)
        case .grenade: onGrenadeRequest?(self)
        // Прыжок к герою по метке (`EnemyAttacks.leap`)
        case .leap: onLeapRequest?(self)
        // Уходит под землю и ползёт бугром к герою
        case .burrow: burrow()
        case .raise:
            // Поднимает до двух недавно убитых рядом; тел нет — пробует снова через `retry`
            let raised = onRaiseRequest?(self) ?? 0
            if raised > 0 {
                raisesLeft -= raised
                holdStill(for: 0.8)
                animator?.playAttack()
            } else {
                specialCooldown = special.retry
            }
        // Подрыв мгновенный, поэтому «раздувание» (ряд attack) — на подходе к герою
        case .windup: animator?.playAttack()
        }
    }

    /// Спрайт под статусом: frozen > fire > poison > ice (порядок 2.0.1/TS)
    private func refreshStatusSprite() {
        let active = statuses.active
        let suffix: String
        if active[.frozen] != nil { suffix = "_frozen" }
        else if active[.burn] != nil { suffix = "_fire" }
        else if active[.poison] != nil { suffix = "_poison" }
        else if active[.slow] != nil { suffix = "_ice" }
        else { suffix = "" }
        guard suffix != statusSuffix else { return }
        // Оттаял (не умер): ледяная глыба лопается осколками
        if statusSuffix == "_frozen", !isDead, let parent {
            VFX.play("ice_shatter", at: position, extent: type.stats.height * 1.4, in: parent)
        }
        statusSuffix = suffix
        statusTint = nil
        let hasOwnArt = !suffix.isEmpty && (EnemyAnimatorComponent.frameSet(enemy: type.art + suffix) != nil
            || AssetStore.optionalTexture(subdirectory: "enemies", type.art + suffix) != nil)
        showsStatusOver = !suffix.isEmpty && !hasOwnArt
        sprite.colorBlendFactor = 0
        if let animator, let baseFrames {
            // Без статуса — базовые кадры; со статусом — анимированный статусный набор,
            // а где его нет (заморозка) — статичный вариант 2.0.1
            if suffix.isEmpty {
                animator.use(baseFrames.set, visualHeight: baseFrames.height)
                animator.isActive = true
                return
            }
            // Новые враги (18.12.2026) без статусных кадров и спрайтов 2.0.1: те же кадры с подкраской,
            // заморозка — стоп-кадр (иначе под статусом вставал бы неподвижный спрайт без огня и льда)
            if !hasOwnArt {
                animator.use(baseFrames.set, visualHeight: baseFrames.height)
                animator.isActive = suffix != "_frozen"
                statusTint = Self.tint(for: suffix)
                return
            }
            if let set = EnemyAnimatorComponent.frameSet(enemy: type.art + suffix) {
                if let match = set.baseMatch {
                    // Тело того же размера и ноги на той же линии, что у обычного врага
                    let base = baseFrames.height
                    animator.use(set, visualHeight: base * match.scale,
                                 groundY: -base / 2 + match.groundShift * base)
                } else {
                    animator.use(set, visualHeight: staticSize.height * (set.referenceFill ?? 1))
                }
                animator.isActive = true
                return
            }
            animator.isActive = false
            sprite.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            sprite.position = .zero
            sprite.size = staticSize
        }
        let name = type.art + suffix
        sprite.texture = AssetStore.optionalTexture(subdirectory: "enemies", name)
            ?? AssetStore.texture(.enemies, type.art)
    }

    // MARK: Щитоносец

    /// Сектор щита на земле (`FrontShield.groundArc`)
    private func addShieldArc(height: CGFloat) {
        shield = FrontShield(turnRate: Self.shieldTurnRate, halfAngle: Self.shieldHalfAngle, block: Self.shieldBlock)
        let arc = FrontShield.groundArc(radius: height * 0.5, halfAngle: Self.shieldHalfAngle)
        arc.position = CGPoint(x: 0, y: -height * 0.38)
        arc.yScale = 0.45
        addChild(arc)
        shieldArc = arc
    }

    private func turnShield(toward point: CGPoint, dt: TimeInterval) {
        shield?.turn(from: position, toward: point, dt: dt)
        shieldArc?.zRotation = shieldAngle
    }

    /// Пуля спереди: да/нет (угол между щитом и направлением на стрелка)
    func shieldCovers(_ origin: CGPoint) -> Bool {
        guard !isDead else { return false }
        return shield?.covers(origin, from: position) ?? false
    }

    // MARK: Землерой

    /// Под землю: проваливается в землю (сцена — комья), бугор ползёт к герою в 1,7 раза быстрее,
    /// сквозь препятствия; через 3,5 с или у героя вылезает — сначала метка, потом удар
    private func burrow() {
        guard let chase = component(ofType: ChaseComponent.self) else { return }
        isBurrowed = true
        surfacing = false
        burrowTimer = 3.5
        burrowSpeed = chase.speed
        chase.speed *= 1.7
        physicsBody?.collisionBitMask = 0
        statuses.hideIcons()
        clearStatusOverlay()
        onBurrowEvent?(self, .down)
        sprite.run(.group([.scaleY(to: 0.05, duration: 0.3), .fadeOut(withDuration: 0.3)]), withKey: "burrow")
        let heap = SKNode()
        heap.zPosition = -1
        let height = type.stats.height
        for i in 0..<5 {
            let clod = SKShapeNode(ellipseOf: CGSize(width: height * CGFloat.random(in: 0.18...0.3),
                                                     height: height * CGFloat.random(in: 0.08...0.14)))
            clod.fillColor = [SKColor(red: 0.43, green: 0.33, blue: 0.22, alpha: 1),
                              SKColor(red: 0.33, green: 0.25, blue: 0.16, alpha: 1)][i % 2]
            clod.strokeColor = SKColor(red: 0.2, green: 0.14, blue: 0.08, alpha: 1)
            clod.position = CGPoint(x: CGFloat(i - 2) * height * 0.09, y: -height * 0.4 + CGFloat(i % 2) * 4)
            heap.addChild(clod)
        }
        heap.run(.repeatForever(.sequence([.scaleX(to: 1.12, y: 0.9, duration: 0.18), .scaleX(to: 0.92, y: 1.1, duration: 0.18)])))
        addChild(heap)
        mound = heap
    }

    private func updateBurrow(dt: TimeInterval, target: PlayerEntity) {
        guard !surfacing else { return }
        burrowTimer -= dt
        let distance = hypot(target.position.x - position.x, target.position.y - position.y)
        guard burrowTimer <= 0 || distance < 60 else { return }
        // Метка 0,5 с: успеть отойти, потом вылезает с ударом
        surfacing = true
        holdStill(for: 0.7)
        onBurrowEvent?(self, .warning)
        run(.sequence([.wait(forDuration: 0.5), .run { [weak self] in self?.surface() }]), withKey: "surface")
    }

    private func surface() {
        guard isBurrowed, !isDead else { return }
        isBurrowed = false
        surfacing = false
        mound?.removeFromParent()
        mound = nil
        if let speed = burrowSpeed { heldSpeed = speed }
        burrowSpeed = nil
        physicsBody?.collisionBitMask = GameConfig.Physics.enemy | GameConfig.Physics.player | GameConfig.Physics.obstacle
        sprite.removeAction(forKey: "burrow")
        sprite.run(.group([.scaleY(to: 1, duration: 0.18), .fadeIn(withDuration: 0.12)]))
        animator?.playAttack()
        onBurrowEvent?(self, .up)
    }

    /// Подкраска статуса для врага без статусных кадров (цвет, доля)
    private var statusTint: (color: SKColor, factor: CGFloat)?

    private static func tint(for suffix: String) -> (color: SKColor, factor: CGFloat)? {
        switch suffix {
        case "_fire": return (SKColor(red: 1, green: 0.45, blue: 0.1, alpha: 1), 0.45)
        case "_poison": return (SKColor(red: 0.45, green: 1, blue: 0.2, alpha: 1), 0.4)
        case "_ice": return (SKColor(red: 0.55, green: 0.8, blue: 1, alpha: 1), 0.4)
        case "_frozen": return (SKColor(red: 0.7, green: 0.9, blue: 1, alpha: 1), 0.65)
        default: return nil
        }
    }

    // MARK: Статус поверх тела

    /// Статус показывают не свои кадры вида, а подкраска — значит, и эффект поверх (`StatusOverlay`)
    private var showsStatusOver = false
    private(set) var statusOverlay: StatusOverlay?

    /// Огонь, яд, иней и глыба льда на звере. Под землёй и на трупе их нет; тик огня мог убить зверя в этом же кадре
    private func updateStatusOverlay(_ dt: TimeInterval) {
        guard !isDead else { return clearStatusOverlay() }
        if StatusOverlay.isAvailable {
            zPosition = GameConfig.Z.enemies + StatusOverlay.depth(feet: position.y - (baseFrames?.height ?? staticSize.height) / 2)
        }
        guard !isBurrowed else { return clearStatusOverlay() }
        if statusOverlay == nil {
            guard showsStatusOver, StatusOverlay.isAvailable else { return }
            statusOverlay = StatusOverlay(sprite: sprite, body: visibleBody)
        }
        statusOverlay?.update(statuses.active, isOver: showsStatusOver, at: position, dt: dt)
        liftShield()
    }

    private func clearStatusOverlay() {
        statusOverlay?.clear()
        liftShield()
    }

    /// Сектор щита лежит под ногами — под огнём и льдом его не было бы видно: пока они есть, он поверх
    private func liftShield() {
        shieldArc?.zPosition = statusOverlay?.isEmpty == false ? StatusOverlay.top : -1
    }

    /// Видимое тело в координатах спрайта: рамка вида (`EnemyBody`) в росте этого врага
    private var visibleBody: CGRect {
        let box = EnemyBody.box(element.map { "\(type.art)_\($0.rawValue)" } ?? type.art)
        let anchor = baseFrames?.set.anchor ?? CGPoint(x: 0.5, y: 0.5)
        let size = baseFrames.map { $0.set.spriteSize(characterHeight: $0.height) } ?? staticSize
        return CGRect(x: (box.minX - anchor.x) * size.width, y: (box.minY - anchor.y) * size.height,
                      width: box.width * size.width, height: box.height * size.height)
    }

    /// Подкраска держится между вспышками попаданий (они сами гасят цвет в конце)
    private func applyStatusTint() {
        guard let statusTint, !sprite.hasActions() else { return }
        sprite.color = statusTint.color
        sprite.colorBlendFactor = statusTint.factor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Входящий урон от игрока; DoT-тики идут мимо брони
    func takeDamage(_ amount: Int, fromDoT: Bool = false) {
        guard !isDead else { return }
        let scaled = Int((CGFloat(amount) * type.damageTakenMultiplier).rounded())
        #if DEBUG
        Bench.dealt += min(hp, fromDoT ? amount : max(1, scaled))
        #endif
        hp -= fromDoT ? amount : max(1, scaled)

        // Короткая белая вспышка при попадании
        sprite.run(.sequence([
            .colorize(with: .white, colorBlendFactor: 0.8, duration: 0.05),
            .colorize(withColorBlendFactor: 0, duration: 0.1),
        ]))

        if hp <= 0 {
            die(killedByPlayer: true)
        }
    }

    /// Бонусный враг события (золотой): не считается в волне, уходит сам (`despawn`)
    var isBonus = false

    // MARK: Версия 2.1: делящийся, призванные и поднятые, некромант

    /// Поколение делящегося: 0 — целый, 1 — половинка, 2 — четвертинка (дальше не делится)
    let generation: Int

    /// Размер, здоровье, скорость и урон поколения делящегося
    struct Split {
        let size: CGFloat, hp: CGFloat, speed: CGFloat, damage: CGFloat
        static func of(_ generation: Int) -> Split {
            switch generation {
            case 1: return Split(size: 0.72, hp: 0.4, speed: 1.2, damage: 0.7)
            case 2: return Split(size: 0.52, hp: 0.18, speed: 1.45, damage: 0.5)
            default: return Split(size: 1, hp: 1, speed: 1, damage: 1)
            }
        }
        /// Сколько детей при смерти: целый и половинка — по двое, четвертинка — нет
        static func children(of generation: Int) -> Int { generation < 2 ? 2 : 0 }
    }

    /// Пришёл по призыву (щитоносцы капитана) или поднят некромантом: 2 монеты, без вещей — иначе фарм
    var isMinion = false
    /// Не из волны (налётчик, враг гнезда или испытания): волна ждёт и его, но в счётчик «убито/всего» он не идёт
    var isExtra = false
    /// Поднят некромантом: второй раз не встаёт
    var isRaised = false

    /// Некромант просит поднять убитых рядом (сцена ищет тела); вернуть — сколько поднято
    var onRaiseRequest: ((EnemyEntity) -> Int)?
    /// Некромант: сколько ещё может поднять за жизнь — волна конечна (`charges` блока raise)
    private(set) lazy var raisesLeft = type.def.special?.charges ?? 0

    /// Убрать без смерти и без награды (золотой враг сбежал)
    func despawn() {
        guard !isDead else { return }
        isDead = true
        physicsBody = nil
        clearStatusOverlay()
        run(.sequence([.fadeOut(withDuration: 0.4), .removeFromParent()]))
    }

    /// Самоподрыв exploder'а: урон уже нанесён атакой; взрыв (зелёный, `explosion_acid`), звук и
    /// урон по площади — у сцены при его смерти (`GameScene`, смерть exploder'а)
    func explode() {
        guard !isDead else { return }
        die(killedByPlayer: false)
    }

    private func die(killedByPlayer: Bool) {
        guard !isDead else { return }
        isDead = true
        physicsBody = nil
        // Убитый в прыжке падает на месте; умерший под землёй — бугор пропадает, тело показывается
        removeAction(forKey: "leap")
        removeAction(forKey: "surface")
        if isBurrowed {
            isBurrowed = false
            mound?.removeFromParent()
            mound = nil
            sprite.removeAction(forKey: "burrow")
            sprite.yScale = 1
            sprite.alpha = 1
        }
        onDeath?(self, killedByPlayer)
        // Иконки и эффекты статусов не должны висеть над трупом
        statuses.hideIcons()
        clearStatusOverlay()

        // Анимация смерти базового типа (падает и лежит), затем тело тает; без кадров — прежнее таяние.
        // Взрывающийся (подрывник) не падает: трупу на месте взрыва не место
        if type.def.leavesCorpse, let animator, let baseFrames, let deathSet = EnemyAnimatorComponent.frameSet(enemy: type.art + "_death"),
           let duration = animator.playDeath(deathSet, visualHeight: baseFrames.height) {
            zPosition = GameConfig.Z.enemies - 0.5
            run(.sequence([
                .wait(forDuration: duration + 0.35),
                .fadeOut(withDuration: 0.4),
                .removeFromParent(),
            ]))
            return
        }
        run(.sequence([
            .group([.fadeOut(withDuration: 0.25), .scale(to: 0.7, duration: 0.25)]),
            .removeFromParent(),
        ]))
    }
}

// MARK: - Цель для оружия игрока
extension EnemyEntity: DamageableTarget {
    var targetPosition: CGPoint { position }
    var bodyRadius: CGFloat { type.stats.height * 0.28 }
    /// Землерой под землёй — не цель: в него не целятся и не попадают
    var isDeadTarget: Bool { isDead || isBurrowed }
    var aimHP: Int { hp }
    /// Некромант (2.1) стоит за толпой: для автоприцела «сначала мини-боссы» он ближе, чем на деле,
    /// иначе поднятые им заслоняют его, и волна не кончается
    var aimWeight: CGFloat { type.def.aimWeight }
    func hasStatus(_ kind: StatusKind) -> Bool { statuses.active[kind] != nil }

    func receiveDamage(_ amount: Int, isCrit: Bool) {
        let amount = exposure.multiplier > 1 ? Int((CGFloat(amount) * exposure.multiplier).rounded()) : amount
        onDamaged?(amount, isCrit, position)
        takeDamage(amount)
    }


    func expose(_ amount: CGFloat, for duration: TimeInterval) {
        guard !isDead else { return }
        let fresh = exposure.multiplier <= 1
        exposure.apply(amount, for: duration)
        if fresh {
            sprite.run(.sequence([.colorize(with: SKColor(red: 0.75, green: 0.3, blue: 1, alpha: 1), colorBlendFactor: 0.6, duration: 0.08),
                                  .colorize(withColorBlendFactor: 0, duration: 0.25)]))
        }
    }

    /// Щитоносец: пуля спереди теряет 80% урона и высекает искры. Остаток копится: при уроне пули 1
    /// проходит каждая пятая (округление вверх до 1 сводило щит к нулю у пистолета, SMG и дроби)
    func receiveShot(_ amount: Int, isCrit: Bool, from origin: CGPoint) {
        guard shieldCovers(origin), var shield else { receiveDamage(amount, isCrit: isCrit); return }
        onShieldBlock?(self, origin)
        let through = shield.pass(amount)
        self.shield = shield
        guard through > 0 else { return }
        receiveDamage(through, isCrit: false)
    }

    /// Иммунитеты вида (`immune` в пакете: ледяной — к замедлению и заморозке)
    func receiveStatus(_ kind: StatusKind, duration: TimeInterval) {
        if type.def.immune.contains(kind) { return }
        statuses.apply(kind, duration: duration)
    }
}
