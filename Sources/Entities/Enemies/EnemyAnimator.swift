import SpriteKit

/// Покадровая анимация врагов и боссов: ходьба (`walk`) в такт скорости и удар
/// (`attack`) при атаке. Кадры — в `assets/characters/enemy_<имя>/` (нарезка —
/// скрипты игры), без папки персонаж остаётся статичным.
/// Под статусом враг переключается на набор `enemy_<тип>_<статус>` (`use`), а где
/// его нет (заморозка) — на статичный спрайт 2.0.1, аниматор выключается (`isActive`).
/// Крутится в update, поэтому на паузе стоит вместе с игрой.
final class EnemyAnimatorComponent: Component {
    weak var entity: Entity?

    /// Кадров в секунду ходьбы при базовой скорости типа и удара
    static let walkFPS: Double = 10
    static let attackFPS: Double = 14

    private let sprite: SKSpriteNode
    private var frames: CharacterFrameSet
    private let baseSpeed: CGFloat
    /// Рост персонажа на экране — как у статичного спрайта
    private var visualHeight: CGFloat
    /// Линия земли относительно центра узла (по умолчанию ноги там, где у статичного спрайта)
    private var groundY: CGFloat
    /// Фаза ходьбы; у каждого врага своя, чтобы толпа не шагала в ногу
    private var walkPhase = Double.random(in: 0..<8)
    private var attackPhase: Double?

    /// false — показывается статичный спрайт (статус), кадры не трогаем
    var isActive = true {
        didSet {
            guard isActive != oldValue else { return }
            if isActive { applyGeometry() }
        }
    }

    init(sprite: SKSpriteNode, frames: CharacterFrameSet, baseSpeed: CGFloat, visualHeight: CGFloat) {
        self.sprite = sprite
        self.frames = frames
        self.baseSpeed = max(1, baseSpeed)
        self.visualHeight = visualHeight
        groundY = -visualHeight / 2
        applyGeometry()
        sprite.texture = frames.frames("walk").first
    }

    private static var cache: [String: CharacterFrameSet?] = [:]

    /// Папка кадров врага в `characters/`: `enemy_<name>` (name — `sprite` вида, с суффиксом `_death`, `_fire`…)
    static func enemyFolder(_ name: String) -> String { "enemy_" + name }
    /// Папка кадров босса в `characters/`: `boss_<name>` (`_death`, `_skill`)
    static func bossFolder(_ name: String) -> String { "boss_" + name }

    /// Кадры врага `assets/characters/enemy_<name>/` или nil, если анимации нет; читаются один раз
    static func frameSet(enemy name: String) -> CharacterFrameSet? { frameSet(folder: enemyFolder(name)) }
    /// Кадры босса `assets/characters/boss_<name>/` или nil
    static func frameSet(boss name: String) -> CharacterFrameSet? { frameSet(folder: bossFolder(name)) }

    private static func frameSet(folder: String) -> CharacterFrameSet? {
        if let cached = cache[folder] { return cached }
        let set = CharacterFrameSet.load(skin: folder)
        cache[folder] = set
        return set
    }

    /// Сменить набор кадров (статус), фаза шага сохраняется
    func use(_ set: CharacterFrameSet, visualHeight height: CGFloat, groundY ground: CGFloat? = nil) {
        frames = set
        visualHeight = height
        groundY = ground ?? -height / 2
        attackPhase = nil
        applyGeometry()
        let walk = set.frames("walk")
        if !walk.isEmpty { sprite.texture = walk[Int(walkPhase) % walk.count] }
    }

    /// Смерть: кадры `death` из отдельного набора (`enemy_<тип>_death`), один раз, через SKAction —
    /// мёртвый враг уже не обновляется сценой. Рост — как у базового набора. Возвращает длительность
    /// или nil, если кадров смерти нет.
    /// `timings` — своя длительность каждого кадра (смерть босса: трещины медленно, взрыв быстро).
    @discardableResult
    func playDeath(_ set: CharacterFrameSet, visualHeight height: CGFloat? = nil, fps: Double = 12,
                   timings: [TimeInterval]? = nil) -> TimeInterval? {
        let death = set.frames("death")
        guard !death.isEmpty else { return nil }
        skillPose = nil
        skillSet = nil
        isActive = false
        frames = set
        if let height { visualHeight = height }
        groundY = -visualHeight / 2
        applyGeometry()
        sprite.removeAllActions()
        sprite.colorBlendFactor = 0
        sprite.texture = death[0]
        if let timings, !timings.isEmpty {
            var steps: [SKAction] = []
            for (i, texture) in death.enumerated() {
                steps.append(.setTexture(texture))
                steps.append(.wait(forDuration: timings[min(i, timings.count - 1)]))
            }
            sprite.run(.sequence(steps))
            return death.indices.reduce(0) { $0 + timings[min($1, timings.count - 1)] }
        }
        sprite.run(.animate(with: death, timePerFrame: 1 / fps))
        return Double(death.count) / fps
    }

    /// Появление: кадры смерти задом наперёд — встаёт из своих останков. Потом снова ходьба
    /// прежним набором; `completion` — когда встал. Возвращает длительность или nil без кадров смерти
    @discardableResult
    func playRise(_ set: CharacterFrameSet, timings: [TimeInterval], completion: @escaping () -> Void) -> TimeInterval? {
        let rise = Array(set.frames("death").reversed())
        guard !rise.isEmpty, !timings.isEmpty else { return nil }
        let walkSet = frames
        isActive = false
        frames = set
        applyGeometry()
        sprite.texture = rise[0]
        var steps: [SKAction] = []
        var total: TimeInterval = 0
        for (i, texture) in rise.enumerated() {
            let t = timings[min(i, timings.count - 1)]
            steps.append(.setTexture(texture))
            steps.append(.wait(forDuration: t))
            total += t
        }
        steps.append(.run { [weak self] in
            guard let self else { return }
            self.frames = walkSet
            self.isActive = true
            self.applyGeometry()
            completion()
        })
        sprite.run(.sequence(steps), withKey: "rise")
        return total
    }

    // MARK: Навык босса (18.12.2026, просьба владельца: «отдельные спрайты применения навыка и подготовки к навыку»)

    /// Набор `boss_<тип>_skill`: `prepare` (4 кадра) держится весь замах, `skill` (4 кадра) — один раз.
    /// Рост и линия земли — как у ходьбы (оба набора нарезаны к росту 400 по стойке)
    private enum SkillPose {
        case prepare(elapsed: Double, duration: Double)
        case cast(phase: Double, fps: Double, loop: Bool)
    }
    private var skillSet: CharacterFrameSet?
    private var skillPose: SkillPose?
    static let castFPS: Double = 12

    var isPlayingSkill: Bool { skillPose != nil }

    /// Замах: кадры подготовки нарастают за 80% времени, последний держится до применения
    func playPrepare(_ set: CharacterFrameSet, duration: TimeInterval) {
        guard !set.frames("prepare").isEmpty else { return }
        skillSet = set
        skillPose = .prepare(elapsed: 0, duration: max(0.05, duration))
        attackPhase = nil
        applyGeometry(set)
        sprite.texture = set.frames("prepare")[0]
    }

    /// Применение: четыре кадра по 1/12 с (или растянутые на `duration` — прыжок мерзости), потом снова ходьба;
    /// `loop` — по кругу до `stopSkill` (призрак в фазе)
    func playCast(_ set: CharacterFrameSet, duration: TimeInterval? = nil, loop: Bool = false) {
        let frames = set.frames("skill")
        guard !frames.isEmpty else { return }
        skillSet = set
        let fps = duration.map { Double(frames.count) / max(0.05, $0) } ?? Self.castFPS
        skillPose = .cast(phase: 0, fps: fps, loop: loop)
        attackPhase = nil
        applyGeometry(set)
        sprite.texture = set.frames("skill")[0]
    }

    /// Прервать навык (смерть, оглушение): назад к ходьбе
    func stopSkill() {
        guard skillPose != nil else { return }
        skillPose = nil
        skillSet = nil
        applyGeometry()
    }

    /// Шаг навыка; false — навыка нет, дальше обычная ходьба/удар
    private func updateSkill(_ dt: TimeInterval) -> Bool {
        guard let pose = skillPose, let set = skillSet else { return false }
        switch pose {
        case .prepare(let elapsed, let duration):
            let frames = set.frames("prepare")
            let t = elapsed + dt
            skillPose = .prepare(elapsed: t, duration: duration)
            let index = min(frames.count - 1, Int(t / (duration * 0.8) * Double(frames.count)))
            sprite.texture = frames[index]
        case .cast(let phase, let fps, let loop):
            let frames = set.frames("skill")
            var next = phase + dt * fps
            if Int(next) >= frames.count {
                guard loop else {
                    stopSkill()
                    return false
                }
                next = next.truncatingRemainder(dividingBy: Double(frames.count))
            }
            skillPose = .cast(phase: next, fps: fps, loop: loop)
            sprite.texture = frames[Int(next)]
        }
        return true
    }

    /// Проиграть удар; уже идущий не перезапускается
    /// Удар прерывает доигрывающее применение навыка (приземление мерзости в конце прыжка), но не замах
    func playAttack() {
        if case .cast = skillPose { stopSkill() }
        guard attackPhase == nil, skillPose == nil, !frames.frames("attack").isEmpty else { return }
        attackPhase = 0
    }

    func update(deltaTime dt: TimeInterval) {
        guard isActive else { return }
        if updateSkill(dt) { return }
        if let phase = attackPhase {
            let attack = frames.frames("attack")
            let next = phase + dt * Self.attackFPS
            if Int(next) < attack.count {
                attackPhase = next
                sprite.texture = attack[Int(next)]
                return
            }
            attackPhase = nil
        }
        let walk = frames.frames("walk")
        guard !walk.isEmpty else { return }
        // Ноги перебирают в такт фактической скорости: стоит — замирает на кадре
        let velocity = entity?.physicsBody?.velocity ?? .zero
        let speedFactor = min(1.6, hypot(velocity.dx, velocity.dy) / baseSpeed)
        walkPhase = (walkPhase + dt * Self.walkFPS * Double(speedFactor))
            .truncatingRemainder(dividingBy: Double(walk.count))
        sprite.texture = walk[Int(walkPhase) % walk.count]
    }

    /// Якорь кадров — точка на земле; ноги ставим туда, где были у статичного
    /// спрайта (центр узла — середина фигуры)
    private func applyGeometry(_ set: CharacterFrameSet? = nil) {
        let set = set ?? frames
        sprite.anchorPoint = set.anchor
        let size = set.spriteSize(characterHeight: visualHeight)
        sprite.size = CGSize(width: size.width, height: size.height)
        sprite.position = CGPoint(x: 0, y: groundY)
    }
}
