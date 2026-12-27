import SpriteKit

/// Набор кадров одного вида персонажа (скина): анимации по имени и геометрия кадра.
/// Кадры режет `scripts/sprites/slice_sheet.py` из сгенерированной сетки:
/// все кадры набора на одном холсте, голова на вертикали `anchor.x`,
/// линия земли на высоте `anchor.y`. Лежат в `assets/characters/<скин>/`.
struct CharacterFrameSet {
    let animations: [String: [SKTexture]]
    /// anchorPoint спрайта — точка на земле под головой
    let anchor: CGPoint
    /// Холст кадра, px
    let canvas: CGSize
    /// Рост персонажа внутри кадра, px
    let characterHeight: CGFloat
    /// Доля высоты, которую фигура занимает в прежнем статичном спрайте (враги):
    /// по ней анимированный враг получает тот же рост на экране
    let referenceFill: CGFloat?
    /// Статусный набор врага относительно обычного (`scripts/sprites/align_status.py`):
    /// рост кадра в росте врага и сдвиг линии земли в долях роста — тело и ноги не прыгают
    let baseMatch: (scale: CGFloat, groundShift: CGFloat)?
    /// Набор замаха героя (`<скин>_attack`): для какого оружия нарисован (id из content/weapons.json) —
    /// у остальных стволов взмах рисует оружие в руках
    let weapons: Set<String>

    private struct Meta: Decodable {
        let canvas: [CGFloat]
        let anchor: [CGFloat]
        let character_height_px: CGFloat
        let animations: [String: Int]
        let reference_fill: CGFloat?
        let base_match: BaseMatch?
        let weapons: [String]?

        struct BaseMatch: Decodable {
            let scale: CGFloat
            let ground_shift: CGFloat
        }
    }

    /// nil, если папки скина нет в бандле или кадров не хватает
    static func load(skin: String) -> CharacterFrameSet? {
        let dir = "characters/\(skin)"
        guard
            let data = AssetStore.data(subdirectory: dir, "meta", ext: "json"),
            let meta = try? JSONDecoder().decode(Meta.self, from: data),
            meta.canvas.count == 2, meta.anchor.count == 2
        else { return nil }

        var animations: [String: [SKTexture]] = [:]
        for (name, count) in meta.animations where count > 0 {
            let frames = (1...count).compactMap {
                AssetStore.optionalTexture(subdirectory: dir, name + "_" + String(format: "%02d", $0))
            }
            guard frames.count == count else { return nil }
            animations[name] = frames
        }
        guard !animations.isEmpty else { return nil }

        return CharacterFrameSet(
            animations: animations,
            anchor: CGPoint(x: meta.anchor[0], y: meta.anchor[1]),
            canvas: CGSize(width: meta.canvas[0], height: meta.canvas[1]),
            characterHeight: meta.character_height_px,
            referenceFill: meta.reference_fill,
            baseMatch: meta.base_match.map { ($0.scale, $0.ground_shift) },
            weapons: Set(meta.weapons ?? [])
        )
    }

    /// Размер спрайта в очках сцены, при котором рост персонажа равен `height`
    func spriteSize(characterHeight height: CGFloat) -> CGSize {
        let scale = height / characterHeight
        return CGSize(width: canvas.width * scale, height: canvas.height * scale)
    }

    func frames(_ name: String) -> [SKTexture] {
        animations[name] ?? animations["idle"] ?? animations.values.first ?? []
    }
}

/// Нарисованный замах героя и он же в крови: папка `<замах>_damage`, та же анимация `attack` (необязательна)
final class CharacterAttack {
    let normal: CharacterFrameSet
    /// Кадры в крови нужны не сразу: при входе в забег их готовит фон (`Prewarm`), здесь они берутся готовыми
    private(set) lazy var damaged: CharacterFrameSet? = loadDamaged().flatMap { $0.animations["attack"]?.isEmpty == false ? $0 : nil }
    private let loadDamaged: () -> CharacterFrameSet?

    init(normal: CharacterFrameSet, damaged: @autoclosure @escaping () -> CharacterFrameSet?) {
        self.normal = normal
        loadDamaged = damaged
    }

    static let damagedSuffix = "_damage"

    /// nil — такого замаха у скина нет
    static func load(skin: String) -> CharacterAttack? {
        CharacterFrameSet.load(skin: skin).map { CharacterAttack(normal: $0, damaged: CharacterFrameSet.load(skin: skin + damagedSuffix)) }
    }

    /// Общий замах скина и свои для оружия ближнего боя (`<скин>_attack_<id>`): у колуна — удар сверху, у пилы — тычок
    static func folders(skin: String) -> [String] {
        [skin + "_attack"] + GameContent.current.weapons.filter { $0.melee != nil }.map { skin + "_attack_" + $0.id }
    }
}

/// Покадровая анимация персонажа: стойка на месте, бег в движении,
/// вспышка окровавленным видом при уроне — кадр той же фазы, позы в наборах совпадают.
/// Крутится в update (а не SKAction), поэтому на паузе стоит вместе с игрой.
final class CharacterAnimatorComponent: Component {
    weak var entity: Entity?

    enum State: String {
        case idle, run
    }

    /// Кадров в секунду при базовой скорости
    static let fps: [State: Double] = [.idle: 6, .run: 12]

    private let sprite: SKSpriteNode
    private let normal: CharacterFrameSet
    private let damaged: CharacterFrameSet?
    /// Нарисованные замахи (`<скин>_attack`, `<скин>_attack_<оружие>`, анимация `attack`) — играют поверх бега
    /// и стойки; набор выбирается по оружию (`weapons` в meta набора)
    private let attacks: [CharacterAttack]
    private var attack: CharacterAttack?
    /// Замах сейчас играет окровавленными кадрами
    private var attackWounded = false
    private var attackIndex: Int?
    /// Во время замаха был ещё удар тем же оружием — по окончании замах сразу начнётся снова
    private var repeatAttack = false
    private var attackClock: (elapsed: TimeInterval, duration: TimeInterval)?
    private let height: CGFloat

    private(set) var state: State = .idle
    private var phase: Double = 0
    private var damageRemaining: TimeInterval = 0
    private var showingDamaged = false

    /// Скорость движения относительно базовой (0 — стоит); ставит владелец каждый кадр
    var speedFactor: CGFloat = 0
    /// Мало здоровья: окровавленный вид держится постоянно, а удар вспыхивает красным
    /// (наше; в 2.0.1/TS окровавленный вид был только вспышкой удара)
    var lowHealth = false
    /// Сила красного оттенка на спрайте
    private var tint: CGFloat = 0

    init(sprite: SKSpriteNode, normal: CharacterFrameSet, damaged: CharacterFrameSet?, attacks: [CharacterAttack] = [],
         characterHeight: CGFloat) {
        self.sprite = sprite
        self.normal = normal
        self.damaged = damaged
        self.attacks = attacks
        self.height = characterHeight
        applyGeometry(normal)
        sprite.texture = normal.frames(State.idle.rawValue).first
    }

    /// Показать урон: окровавленные кадры, а без них — красный оттенок
    func flashDamage(duration: TimeInterval) {
        damageRemaining = max(damageRemaining, duration)
    }

    /// Удар нарисованными кадрами замаха, если они есть для этого оружия; true — играют (оружие в руках
    /// на это время прячется — оно уже нарисовано в кадрах)
    func playAttack(weapon: String, duration: TimeInterval) -> Bool {
        guard let index = attacks.firstIndex(where: { $0.normal.weapons.contains(weapon) && $0.normal.animations["attack"]?.isEmpty == false })
        else { return false }
        // Частое оружие (пила бьёт каждые ~0,1 с, замах длится ≥ 0,24 с): пока тот же замах не доиграл, новый удар
        // его не перезапускает — иначе крутились бы только первые кадры
        if attackClock != nil, attackIndex == index {
            repeatAttack = true
            return true
        }
        attackIndex = index
        attack = attacks[index]
        attackClock = (0, max(0.1, duration))
        showAttack(attacks[index], wounded: showsBlood && attacks[index].damaged != nil)
        return true
    }

    var isAttacking: Bool { attackClock != nil }

    /// Кровь видна: удар только что или мало здоровья
    private var showsBlood: Bool { damageRemaining > 0 || lowHealth }

    /// Красный оттенок при ударе: без окровавленных кадров — всегда, с ними — когда кровь уже постоянная
    private func redden(hasBlood: Bool) {
        let hurt = damageRemaining > 0
        let value: CGFloat = hasBlood ? (hurt && lowHealth ? 0.4 : 0) : (hurt ? 0.55 : 0)
        guard value != tint else { return }
        tint = value
        sprite.color = .red
        sprite.colorBlendFactor = value
    }

    private func showAttack(_ attack: CharacterAttack, wounded: Bool) {
        attackWounded = wounded
        applyGeometry(wounded ? attack.damaged ?? attack.normal : attack.normal)
    }

    func update(deltaTime dt: TimeInterval) {
        damageRemaining = max(0, damageRemaining - dt)
        if let clock = attackClock, let attack {
            // Обычный набор сменяется окровавленным и обратно посреди замаха: фаза общая, меняются только кадры
            let hasBlood = showsBlood && attack.damaged != nil
            if hasBlood != attackWounded { showAttack(attack, wounded: hasBlood) }
            let frames = (hasBlood ? attack.damaged ?? attack.normal : attack.normal).animations["attack"] ?? []
            let elapsed = clock.elapsed + dt
            if elapsed < clock.duration {
                attackClock = (elapsed, clock.duration)
                redden(hasBlood: hasBlood)
                sprite.texture = frames[min(frames.count - 1, Int(elapsed / clock.duration * Double(frames.count)))]
                return
            }
            if repeatAttack {
                repeatAttack = false
                attackClock = (0, clock.duration)
                sprite.texture = frames.first
                return
            }
            // Замах кончился — обратно к бегу или стойке со своей геометрией
            attackClock = nil
            applyGeometry(showingDamaged ? (damaged ?? normal) : normal)
        }
        let newState: State = speedFactor > 0.05 ? .run : .idle
        if newState != state {
            state = newState
            phase = 0
        }
        // Ноги перебирают в такт скорости: адреналин — чаще, замедление — реже
        let rate = (Self.fps[state] ?? 8) * (state == .run ? Double(min(max(speedFactor, 0.6), 1.6)) : 1)
        phase += dt * rate

        let showDamaged = damaged != nil && showsBlood
        let set = showDamaged ? (damaged ?? normal) : normal
        if showDamaged != showingDamaged {
            showingDamaged = showDamaged
            applyGeometry(set)
        }
        redden(hasBlood: showDamaged)

        let frames = set.frames(state.rawValue)
        guard !frames.isEmpty else { return }
        phase = phase.truncatingRemainder(dividingBy: Double(frames.count))
        sprite.texture = frames[Int(phase) % frames.count]
    }

    #if DEBUG
    /// Номер показанного кадра (покадровый журнал `-demoFrameLog`)
    var debugFrame: String { "\(state.rawValue)\(Int(phase))\(showingDamaged ? "d" : "")" }
    #endif

    /// Снова на ногах (возрождение после кадров смерти): стойка, обычные кадры, без красного
    func restart() {
        attackClock = nil
        repeatAttack = false
        damageRemaining = 0
        showingDamaged = false
        attackWounded = false
        tint = 0
        state = .idle
        phase = 0
        sprite.removeAllActions()
        sprite.colorBlendFactor = 0
        applyGeometry(normal)
        sprite.texture = normal.frames(State.idle.rawValue).first
    }

    private func applyGeometry(_ set: CharacterFrameSet) {
        sprite.anchorPoint = set.anchor
        sprite.size = set.spriteSize(characterHeight: height)
    }
}
