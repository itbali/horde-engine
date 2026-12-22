import SpriteKit
import UIKit

/// Итоговые параметры одного снаряда: базовые статы оружия,
/// прогнанные через множители скиллов/экипировки/баффов и крит.
struct ShotSpec {
    let damage: Int
    let speed: CGFloat
    let range: CGFloat
    let pierce: Int
    let aoeRadius: CGFloat
    let color: SKColor
    let isCrit: Bool
    let status: (kind: StatusKind, chance: Double, duration: TimeInterval)?
    let bonusFrozenChance: Double
    /// Покадровый вид снаряда (`VFX`); nil — светящаяся капсула
    var look: ProjectileLook? = nil
    /// Цепная молния (tesla_gun): сколько ещё врагов рядом поражает попадание
    var chain: Int = 0
    /// Эффекты попадания усилений забега (`CombatExtras`); nil — их нет или стреляет не герой (турель)
    var extras: HitExtras? = nil
}

/// Вид снаряда из кадров `assets/effects/<effect>/`: ряд полёта (нарисован стволом вправо,
/// снаряд поворачивается по курсу), попадание и взрыв для оружия по площади.
struct ProjectileLook {
    let effect: String
    var fly = "fly"
    /// Анимация попадания в том же эффекте; nil — общие искры `hits`, "" — ничего
    var impact: String? = "impact"
    /// Больший размер кадра полёта, в единицах мира
    var extent: CGFloat = 40
    /// Пламя: кадры растянуты на время полёта, клуб растёт (огнемёт)
    var burnsOut = false
    /// Взрыв по площади: эффект и анимация (по умолчанию — общий взрыв)
    var blast: (effect: String, anim: String) = ("explosion", "play")
    /// Вспышка у дула при выстреле
    var muzzleFlash = true
    /// Вращение в полёте, оборотов в секунду (метательный топор, сюрикен); 0 — летит носом вперёд
    var spin: CGFloat = 0
    /// Шлейф: за снарядом тают его копии
    var trail = false
}

/// Снаряд. Переиспользуется через пул сцены (configure/при возврате reset
/// не нужен — configure перезаписывает всё). Визуал — запечённая текстура
/// капсулы (SKShapeNode с glow слишком дорог при сотнях снарядов).
/// Столкновения — ручной перебор целей по дистанции.
final class ProjectileEntity: SKNode {

    private let sprite = SKSpriteNode()
    private let hitRadius: CGFloat = 14

    private var spec: ShotSpec!
    private var velocity: CGVector = .zero
    private var pierceLeft = 0
    private var traveled: CGFloat = 0
    /// Уже пробитые цели — чтобы pierce не бил одного врага дважды
    private var hitTargets = Set<ObjectIdentifier>()
    /// Время до следующей копии шлейфа
    private var trailTimer: TimeInterval = 0

    override init() {
        super.init()
        zPosition = GameConfig.Z.projectiles
        addChild(sprite)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Подготовка (нового или взятого из пула) снаряда к полёту
    func configure(position: CGPoint, angle: CGFloat, spec: ShotSpec) {
        self.spec = spec
        self.position = position
        zRotation = angle
        velocity = CGVector(dx: cos(angle) * spec.speed, dy: sin(angle) * spec.speed)
        pierceLeft = spec.pierce
        traveled = 0
        hitTargets.removeAll(keepingCapacity: true)

        sprite.removeAllActions()
        sprite.alpha = 1
        sprite.setScale(1)
        if let look = spec.look, let frames = VFX.frames(look.effect) {
            let textures = frames.textures(look.fly)
            sprite.texture = textures.first
            let extent = look.extent * (spec.isCrit ? 1.25 : 1)
            let scale = extent / max(frames.size.width, frames.size.height)
            sprite.size = CGSize(width: frames.size.width * scale, height: frames.size.height * scale)
            if look.burnsOut {
                // Клуб пламени растёт и прогорает за время полёта
                let lifetime = TimeInterval(spec.range / max(1, spec.speed))
                sprite.setScale(0.5)
                sprite.run(.group([
                    .animate(with: textures, timePerFrame: max(0.01, lifetime / Double(textures.count))),
                    .scale(to: 1.6, duration: lifetime),
                ]))
            } else {
                // Полёт — по кругу, с разной фазой у соседних снарядов
                let offset = Int.random(in: 0..<max(1, textures.count))
                let shifted = Array(textures[offset...] + textures[..<offset])
                sprite.run(.repeatForever(.animate(with: shifted, timePerFrame: 1 / frames.fps)))
            }
        } else {
            sprite.texture = Self.texture(for: spec)
            sprite.size = spec.isCrit ? CGSize(width: 24, height: 9) : CGSize(width: 18, height: 7)
        }
        sprite.zRotation = 0
        trailTimer = 0
        if let spin = spec.look?.spin, spin != 0 {
            sprite.run(.repeatForever(.rotate(byAngle: -2 * .pi * spin, duration: 1)), withKey: "spin")
        }
    }

    /// Копия снаряда на месте, тает за 0,2 с (шлейф метательного топора)
    private func dropTrail() {
        guard let parent, let texture = sprite.texture else { return }
        let ghost = SKSpriteNode(texture: texture, size: sprite.size)
        ghost.position = position
        ghost.zRotation = zRotation + sprite.zRotation
        ghost.alpha = 0.45
        ghost.zPosition = zPosition - 0.1
        ghost.colorBlendFactor = 0.3
        ghost.color = spec.color
        parent.addChild(ghost)
        ghost.run(.sequence([.group([.fadeOut(withDuration: 0.2), .scale(to: 0.7, duration: 0.2)]), .removeFromParent()]))
    }

    /// Шаг симуляции. false — снаряд отработал, сцена вернёт его в пул.
    func update(deltaTime dt: TimeInterval, targets: [DamageableTarget]) -> Bool {
        if spec.look?.trail == true {
            trailTimer -= dt
            if trailTimer <= 0 { trailTimer = 0.03; dropTrail() }
        }
        let step = CGFloat(dt)
        let start = position
        let move = CGVector(dx: velocity.dx * step, dy: velocity.dy * step)
        position.x += move.dx
        position.y += move.dy
        traveled += sqrt(move.dx * move.dx + move.dy * move.dy)

        // Проверяем весь отрезок пути за кадр, а не только конечную точку:
        // railgun/sniper (1400–2000+ pt/с) иначе проскакивают мелких врагов
        // при просадке FPS. Попадания упорядочены по ходу полёта — снаряд
        // без пробития гасится о ближайшую цель, а не о первую в массиве.
        let moveLenSq = move.dx * move.dx + move.dy * move.dy
        var hits: [(t: CGFloat, target: DamageableTarget)] = []
        for target in targets where !target.isDeadTarget {
            guard !hitTargets.contains(ObjectIdentifier(target)) else { continue }
            let px = target.targetPosition.x - start.x
            let py = target.targetPosition.y - start.y
            // Ближайшая к цели точка отрезка: параметр t ∈ [0; 1]
            let t = moveLenSq > 0 ? max(0, min(1, (px * move.dx + py * move.dy) / moveLenSq)) : 0
            let dx = px - move.dx * t
            let dy = py - move.dy * t
            let radius = hitRadius + target.bodyRadius
            if dx * dx + dy * dy <= radius * radius {
                hits.append((t, target))
            }
        }
        hits.sort { $0.t < $1.t }

        for (t, target) in hits {
            if spec.aoeRadius > 0 {
                // Взрыв в точке контакта, а не в конце шага
                let impact = CGPoint(x: start.x + move.dx * t, y: start.y + move.dy * t)
                explode(at: impact, targets: targets)
                return false
            }

            hitTargets.insert(ObjectIdentifier(target))
            hit(target)
            if spec.chain > 0 { Self.chain(spec, from: target, struck: hitTargets, targets: targets, in: parent) }

            if pierceLeft <= 0 {
                return false
            }
            pierceLeft -= 1
        }

        if traveled >= spec.range {
            // Гранаты рвутся в конце дальности даже без прямого попадания
            if spec.aoeRadius > 0 {
                explode(at: position, targets: targets)
            }
            return false
        }
        return true
    }

    /// Цепная молния tesla_gun: от поражённого — к ближайшему ещё не задетому врагу в радиусе 130,
    /// и так `spec.chain` раз; урон каждого прыжка ×0.7 от предыдущего (не меньше 1), шанс оглушения
    /// тот же. Молния — ломаная линия с белой сердцевиной, гаснет за 0,15 с. У ближнего боя — то же от цели взмаха
    static func chain(_ spec: ShotSpec, from first: DamageableTarget, struck already: Set<ObjectIdentifier>,
                      targets: [DamageableTarget], in parent: SKNode?) {
        let reach = 130 * EnemyType.worldScale
        var from = first
        var struck = already
        var damage = CGFloat(spec.damage)
        for _ in 0..<spec.chain {
            var best: DamageableTarget?
            var bestDist = reach * reach
            for target in targets where !target.isDeadTarget && !(target is CrateNode) {
                guard !struck.contains(ObjectIdentifier(target)) else { continue }
                let dx = target.targetPosition.x - from.targetPosition.x
                let dy = target.targetPosition.y - from.targetPosition.y
                let d = dx * dx + dy * dy
                if d < bestDist { bestDist = d; best = target }
            }
            guard let next = best else { return }
            struck.insert(ObjectIdentifier(next))
            damage *= 0.7
            let amount = spec.extras.damage(max(1, Int(damage.rounded())), to: next)
            next.receiveDamage(amount, isCrit: false)
            onDamageDealt?(amount)
            if let status = spec.status, Double.random(in: 0..<1) < status.chance {
                next.receiveStatus(status.kind, duration: status.duration)
            }
            spec.extras.inflict(on: next)
            if let parent { drawBolt(from: from.targetPosition, to: next.targetPosition, in: parent) }
            from = next
        }
    }

    private static func drawBolt(from a: CGPoint, to b: CGPoint, in parent: SKNode) {
        let path = CGMutablePath()
        path.move(to: a)
        let segments = 6
        let nx = -(b.y - a.y), ny = b.x - a.x
        let len = max(1, hypot(nx, ny))
        for k in 1..<segments {
            let t = CGFloat(k) / CGFloat(segments)
            let jitter = CGFloat.random(in: -14...14)
            path.addLine(to: CGPoint(x: a.x + (b.x - a.x) * t + nx / len * jitter, y: a.y + (b.y - a.y) * t + ny / len * jitter))
        }
        path.addLine(to: b)
        let glow = SKShapeNode(path: path)
        // Цвет дуги — палитра скина (`chain.glow`, `chain.core`): у первой игры молния, у другой — свой рикошет
        glow.strokeColor = Skin.color("chain.glow", SKColor(red: 0.45, green: 0.85, blue: 1, alpha: 0.9))
        glow.lineWidth = 5
        glow.glowWidth = 4
        glow.blendMode = .add
        glow.zPosition = GameConfig.Z.effects
        let core = SKShapeNode(path: path)
        core.strokeColor = Skin.color("chain.core", .white)
        core.lineWidth = 1.5
        glow.addChild(core)
        parent.addChild(glow)
        glow.run(.sequence([.fadeOut(withDuration: 0.15), .removeFromParent()]))
        VFX.play("tesla_bolt", anim: "impact", at: b, extent: 46, in: parent)
    }

    /// Урон по врагам (не по ящикам) — для баффа «Vampirism»; ставит сцена
    static var onDamageDealt: ((Int) -> Void)?

    private func hit(_ target: DamageableTarget, showImpact: Bool = true) {
        // Откуда прилетел снаряд — против направления полёта
        let speed = max(1, hypot(velocity.dx, velocity.dy))
        let origin = CGPoint(x: position.x - velocity.dx / speed * 200, y: position.y - velocity.dy / speed * 200)
        let amount = spec.extras.damage(spec.damage, to: target)
        target.receiveShot(amount, isCrit: spec.isCrit, from: origin)
        if !(target is CrateNode) { Self.onDamageDealt?(amount) }
        // Вспышка попадания: своя у снаряда, иначе общие искры; у пламени — нет, оно и так горит на цели
        if showImpact, let parent {
            let size: CGFloat = spec.isCrit ? 54 : 38
            switch spec.look?.impact {
            case ""?: break
            case let anim? where spec.look.map({ VFX.frames($0.effect) != nil }) == true:
                VFX.play(spec.look!.effect, anim: anim, at: position, extent: size * 1.2, in: parent, rotation: zRotation)
            default:
                VFX.play("hits", anim: "impact", at: position, extent: size, in: parent, rotation: zRotation + .pi)
            }
        }
        if let status = spec.status, Double.random(in: 0..<1) < status.chance {
            target.receiveStatus(status.kind, duration: status.duration)
        }
        if spec.bonusFrozenChance > 0, Double.random(in: 0..<1) < spec.bonusFrozenChance {
            target.receiveStatus(.frozen, duration: 1.0)
        }
        spec.extras.inflict(on: target)
    }

    private func explode(at point: CGPoint, targets: [DamageableTarget]) {
        for target in targets where !target.isDeadTarget {
            let dx = target.targetPosition.x - point.x
            let dy = target.targetPosition.y - point.y
            if dx * dx + dy * dy <= spec.aoeRadius * spec.aoeRadius {
                // Вспышка одна — сам взрыв, а не по искре на каждого задетого
                hit(target, showImpact: false)
            }
        }

        SFXManager.shared.play(.explosion, volume: 0.9)
        guard let parent else { return }
        let blast: (effect: String, anim: String) = spec.look?.blast ?? (effect: "explosion", anim: "play")
        if VFX.play(blast.effect, anim: blast.anim, at: point, extent: spec.aoeRadius * 2.4, in: parent) != nil { return }
        let flash = SKShapeNode(circleOfRadius: spec.aoeRadius)
        flash.fillColor = SKColor(red: 1, green: 0.65, blue: 0.2, alpha: 0.5)
        flash.strokeColor = SKColor(red: 1, green: 0.8, blue: 0.3, alpha: 0.9)
        flash.zPosition = GameConfig.Z.effects
        flash.position = point
        parent.addChild(flash)
        flash.run(.sequence([.group([.scale(to: 1.4, duration: 0.18), .fadeOut(withDuration: 0.18)]), .removeFromParent()]))
    }

    // MARK: Кэш текстур

    private static var textureCache: [String: SKTexture] = [:]

    /// Капсула со «свечением», запечённая в текстуру один раз на цвет оружия
    private static func texture(for spec: ShotSpec) -> SKTexture {
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        spec.color.getRed(&r, green: &g, blue: &b, alpha: &a)
        let key = "\(Int(r * 255))-\(Int(g * 255))-\(Int(b * 255))-\(spec.isCrit)"
        if let cached = textureCache[key] { return cached }

        let size = CGSize(width: 36, height: 14)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let ctx = context.cgContext
            // Внешний ореол
            ctx.setFillColor(UIColor(red: r, green: g, blue: b, alpha: 0.30).cgColor)
            ctx.fillEllipse(in: CGRect(x: 0, y: 0, width: 36, height: 14))
            // Тело
            ctx.setFillColor(UIColor(red: r, green: g, blue: b, alpha: 0.95).cgColor)
            ctx.fillEllipse(in: CGRect(x: 4, y: 3, width: 28, height: 8))
            // Белое ядро
            ctx.setFillColor(UIColor(white: 1, alpha: spec.isCrit ? 0.95 : 0.7).cgColor)
            ctx.fillEllipse(in: CGRect(x: 10, y: 5, width: 16, height: 4))
        }
        let texture = SKTexture(image: image)
        textureCache[key] = texture
        return texture
    }
}

/// Цель для снарядов/взрывов: враги и боссы реализуют общий интерфейс,
/// чтобы ProjectileEntity не знал конкретных классов.
protocol DamageableTarget: AnyObject {
    var targetPosition: CGPoint { get }
    var bodyRadius: CGFloat { get }
    var isDeadTarget: Bool { get }
    func receiveDamage(_ amount: Int, isCrit: Bool)
    /// Попадание снаряда, прилетевшего со стороны `origin` (щитоносец держит пули щитом спереди);
    /// взрывы, цепные молнии и яд идут через `receiveDamage` — мимо щита
    func receiveShot(_ amount: Int, isCrit: Bool, from origin: CGPoint)
    func receiveStatus(_ kind: StatusKind, duration: TimeInterval)
    /// Множитель расстояния для автоприцела «сначала мини-боссы»: меньше 1 — цель важнее (мини-босс посреди орды)
    var aimWeight: CGFloat { get }
    /// Здоровье для автоприцела «слабейшая»
    var aimHP: Int { get }
    /// Уязвимость: весь урон по цели +доля на `duration` секунд (Стрелок — удар оземь, Алхимик — облако)
    func expose(_ amount: CGFloat, for duration: TimeInterval)
    /// Действует ли на цели статус (`versusStatus` усилений); боссы к статусам невосприимчивы — всегда нет
    func hasStatus(_ kind: StatusKind) -> Bool
    /// Босс или мини-босс (`bossDamageMult`)
    var isBossTarget: Bool { get }
}

extension DamageableTarget {
    func receiveShot(_ amount: Int, isCrit: Bool, from origin: CGPoint) { receiveDamage(amount, isCrit: isCrit) }
    var aimWeight: CGFloat { 1 }
    var aimHP: Int { .max }
    func expose(_ amount: CGFloat, for duration: TimeInterval) {}
    func hasStatus(_ kind: StatusKind) -> Bool { false }
    var isBossTarget: Bool { false }
}

/// Уязвимость цели: сильнейшая из действующих
struct Exposure {
    private(set) var amount: CGFloat = 0
    private(set) var remaining: TimeInterval = 0

    var multiplier: CGFloat { remaining > 0 ? 1 + amount : 1 }

    mutating func apply(_ value: CGFloat, for duration: TimeInterval) {
        if remaining <= 0 || value >= amount { amount = value }
        remaining = max(remaining, duration)
    }

    mutating func tick(_ dt: TimeInterval) { remaining = max(0, remaining - dt) }
}
