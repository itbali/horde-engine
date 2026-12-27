import SpriteKit

/// Предмет или гость встречи (`encounters.json`): точка, повозка, гнездо, сундук, торговец, преграда тайника.
/// Кто в него бьёт, решает сцена: гнездо и преграда — цели героя (`DamageableTarget`), точка и повозка — цель налётчиков
/// (`Siege.objective`, удар — `MeleeAttackComponent`)
final class EncounterNode: SKNode, DamageableTarget {
    let sprite: SKSpriteNode
    let maxHP: Int
    private(set) var hp: Int
    /// Разбит. Сцена сама решает, что дальше; предмет уже рассыпается
    var onBroken: (() -> Void)?
    /// Урон героя — для всплывающих цифр
    var onDamaged: ((Int, Bool, CGPoint) -> Void)?
    private let barBack = SKSpriteNode(color: SKColor(white: 0, alpha: 0.7), size: CGSize(width: 64, height: 7))
    private let bar = SKSpriteNode(color: .green, size: CGSize(width: 62, height: 5))
    /// Круг, в который надо встать; дуга — сколько уже простоял
    private var ring: SKShapeNode?
    private var arc: SKShapeNode?
    let ringRadius: CGFloat
    /// Подпись над предметом: что там и зачем туда идти (`setSign`)
    private(set) var sign: WorldSign?
    /// Где низ подписи, когда места хватает. От заданного роста: у вырастающей картинки `size` поначалу впятеро меньше
    private let signHome: CGFloat

    /// `maxHP` 0 — не ломается; `solid` — стоит на дороге; `ring` — радиус круга у предмета
    init(sprite name: String, height: CGFloat, maxHP: Int = 0, solid: Bool = true, ring: CGFloat? = nil) {
        let texture = AssetStore.texture(.encounters, name)
        sprite = SKSpriteNode(texture: texture)
        sprite.size = CGSize(width: height * texture.size().width / max(1, texture.size().height), height: height)
        self.maxHP = maxHP
        hp = maxHP
        ringRadius = ring ?? 0
        signHome = height / 2 + 13
        super.init()
        zPosition = GameConfig.Z.obstacles + 1
        addChild(sprite)
        if solid {
            let body = SKPhysicsBody(rectangleOf: CGSize(width: sprite.size.width * 0.7, height: height * 0.5), center: CGPoint(x: 0, y: -height * 0.15))
            body.isDynamic = false
            body.categoryBitMask = GameConfig.Physics.obstacle
            physicsBody = body
        }
        barBack.position = CGPoint(x: 0, y: height / 2 + 12)
        barBack.zPosition = 2
        bar.anchorPoint = CGPoint(x: 0, y: 0.5)
        bar.position = CGPoint(x: -bar.size.width / 2, y: 0)
        bar.zPosition = 1
        barBack.addChild(bar)
        barBack.isHidden = true
        addChild(barBack)
        if let ring { addRing(ring) }
        // Появление: вырастает на месте
        sprite.setScale(0.2)
        sprite.run(.sequence([.scale(to: 1.12, duration: 0.16), .scale(to: 1, duration: 0.1)]))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func addRing(_ radius: CGFloat) {
        let ring = SKShapeNode(path: CGPath(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2), transform: nil)
            .copy(dashingWithPhase: 0, lengths: [16, 12]))
        ring.strokeColor = DialogOverlay.gold.withAlphaComponent(0.75)
        ring.lineWidth = 2.5
        ring.zPosition = -1
        ring.run(.repeatForever(.rotate(byAngle: .pi / 3, duration: 4)))
        addChild(ring)
        self.ring = ring
        let arc = SKShapeNode()
        arc.strokeColor = DialogOverlay.green
        arc.lineWidth = 5
        arc.zPosition = -1
        addChild(arc)
        self.arc = arc
    }

    func setRing(progress: CGFloat) {
        guard let arc else { return }
        let path = CGMutablePath()
        if progress > 0.01 {
            path.addArc(center: .zero, radius: ringRadius, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi * min(1, progress), clockwise: true)
        }
        arc.path = path
    }

    /// Подпись над предметом, поверх темноты; пустой список — убрать
    func setSign(_ lines: [WorldSign.Line], width: CGFloat) {
        guard !lines.isEmpty else {
            sign?.removeFromParent()
            sign = nil
            return
        }
        if sign == nil {
            let new = WorldSign()
            new.position = CGPoint(x: 0, y: signHome)
            new.zPosition = WorldSign.layer - zPosition
            addChild(new)
            sign = new
        }
        sign?.show(lines, width: width)
    }

    /// Предмет у верхнего края экрана — подпись не прячется под плашки, а сползает вниз, хоть под сам предмет: верх её не выше
    /// `ceiling`, низ не ниже `floor` — там герой. Предмет сам под кнопками — подпись висит под ним чуть поодаль. Высоты — в мире
    func placeSign(above floor: CGFloat, below ceiling: CGFloat) {
        guard let sign else { return }
        sign.position.y = max(-signHome - sign.height - 140, min(signHome, max(ceiling - sign.height, floor) - position.y))
    }

    func removeRing() {
        ring?.removeFromParent()
        arc?.removeFromParent()
        ring = nil
        arc = nil
    }

    // MARK: Прочность

    var isBroken: Bool { maxHP > 0 && hp <= 0 }
    var fraction: CGFloat { maxHP > 0 ? CGFloat(max(0, hp)) / CGFloat(maxHP) : 1 }

    /// От точки до края предмета
    func distance(to point: CGPoint) -> CGFloat {
        let dx = max(abs(point.x - position.x) - sprite.size.width * 0.35, 0)
        let dy = max(abs(point.y - position.y) - sprite.size.height * 0.35, 0)
        return hypot(dx, dy)
    }

    /// Удар врага
    func receiveHit(_ amount: Int) { lose(amount) }

    private func lose(_ amount: Int) {
        guard maxHP > 0, hp > 0 else { return }
        hp -= max(1, amount)
        barBack.isHidden = false
        bar.xScale = max(0.001, fraction)
        bar.color = SKColor(red: 0.4 + 0.55 * (1 - fraction), green: 0.25 + 0.65 * fraction, blue: 0.3, alpha: 1)
        if hp <= 0 {
            shatter()
            onBroken?()
            return
        }
        sprite.removeAction(forKey: "hit")
        sprite.color = SKColor(red: 1, green: 0.55, blue: 0.2, alpha: 1)
        sprite.colorBlendFactor = 0.55
        sprite.run(.colorize(withColorBlendFactor: 0, duration: 0.12), withKey: "hit")
    }

    // MARK: DamageableTarget

    var targetPosition: CGPoint { position }
    var bodyRadius: CGFloat { sprite.size.width * 0.38 }
    var isDeadTarget: Bool { hp <= 0 }
    var aimHP: Int { hp }
    /// Как мини-босс: враги вокруг гнезда всегда ближе него, иначе в само гнездо почти не стреляли бы
    var aimWeight: CGFloat { 0.5 }

    func receiveDamage(_ amount: Int, isCrit: Bool) {
        guard hp > 0 else { return }
        onDamaged?(amount, isCrit, CGPoint(x: position.x, y: position.y + sprite.size.height * 0.5))
        lose(amount)
    }

    /// Камни и ульи не горят и не мёрзнут
    func receiveStatus(_ kind: StatusKind, duration: TimeInterval) {}

    // MARK: Уход

    /// Рассыпается на куски своей картинки (3×3)
    private func shatter() {
        physicsBody = nil
        guard let parent, let texture = sprite.texture else { removeFromParent(); return }
        let n = 3
        let piece = CGSize(width: sprite.size.width / CGFloat(n), height: sprite.size.height / CGFloat(n))
        for row in 0..<n {
            for col in 0..<n {
                let rect = CGRect(x: CGFloat(col) / CGFloat(n), y: CGFloat(row) / CGFloat(n), width: 1 / CGFloat(n), height: 1 / CGFloat(n))
                let part = SKSpriteNode(texture: SKTexture(rect: rect, in: texture), size: piece)
                let offset = CGPoint(x: (CGFloat(col) - 1) * piece.width, y: (CGFloat(row) - 1) * piece.height)
                part.position = CGPoint(x: position.x + offset.x, y: position.y + offset.y)
                part.zPosition = zPosition + 1
                parent.addChild(part)
                let land = CGPoint(x: part.position.x + offset.x * .random(in: 0.6...1.3), y: position.y - sprite.size.height * 0.3 + offset.y * 0.3)
                let fly = SKAction.move(to: land, duration: 0.35)
                fly.timingMode = .easeOut
                part.run(.sequence([.group([fly, .rotate(byAngle: .random(in: -2...2), duration: 0.35)]),
                                    .wait(forDuration: 0.6), .fadeOut(withDuration: 0.4), .removeFromParent()]))
            }
        }
        removeFromParent()
    }

    /// Уходит миром: тает
    func leave() {
        physicsBody = nil
        removeRing()
        run(.sequence([.fadeOut(withDuration: 0.5), .removeFromParent()]))
    }
}

/// Что враги ломают, кроме героя: баррикада инженера (`BarricadeEffect.active`) и точка или повозка встречи
enum Siege {
    static weak var objective: EncounterNode?

    /// Сцена кончилась посреди забега — ничего из неё не в счёт
    static func clear() {
        BarricadeEffect.active.removeAll()
        objective = nil
    }
}
