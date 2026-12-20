import SpriteKit

/// Разрушаемый ящик с лутом (2.0.1: `isDestructible` у пропа crate; TS: DestructibleObject).
/// Стоит на месте как препятствие (герой и враги обходят), пули о него гаснут,
/// взрывы задевают. Автоприцел бьёт по ящику, только когда рядом нет врагов.
/// Разбитый ящик рассыпается щепками и зовёт `onBreak` — сцена бросает лут.
final class CrateNode: SKSpriteNode, DamageableTarget {
    /// Ключ «участок/номер»: разбитый ящик не возвращается, когда участок грузится снова
    let key: String
    private(set) var hp: Int
    var onBreak: ((CrateNode) -> Void)?
    /// Дерево (`crush` у препятствия биома): не разваливается, а падает от героя — «TIMBER!» — и давит
    /// врагов по длине ствола этим уроном
    var crush: Int?
    /// Упавший ствол коснулся земли: отрезок от основания к верхушке, полуширина, урон
    var onFell: ((_ from: CGPoint, _ to: CGPoint, _ halfWidth: CGFloat, _ damage: Int) -> Void)?
    /// Откуда пришёл последний удар — дерево падает в другую сторону
    private var lastHitFrom: CGPoint?

    /// TS: 15 HP при уроне пистолета TS. У нас стартовый урон 1–3, поэтому 8 — 3–6 выстрелов
    static let maxHP = 8

    init(key: String, texture: SKTexture, size: CGSize, hp: Int = CrateNode.maxHP) {
        self.key = key
        self.hp = hp
        // Цвет вспышки попадания: белый на текстуре почти не виден, тёплый — заметен
        super.init(texture: texture, color: SKColor(red: 1, green: 0.55, blue: 0.2, alpha: 1), size: size)
        zPosition = GameConfig.Z.obstacles
        let body = SKPhysicsBody(rectangleOf: CGSize(width: size.width * 0.8, height: size.height * 0.7))
        body.isDynamic = false
        body.categoryBitMask = GameConfig.Physics.obstacle
        physicsBody = body
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: DamageableTarget

    var targetPosition: CGPoint { position }
    var bodyRadius: CGFloat { size.width * 0.4 }
    var isDeadTarget: Bool { hp <= 0 }

    func receiveShot(_ amount: Int, isCrit: Bool, from origin: CGPoint) {
        lastHitFrom = origin
        receiveDamage(amount, isCrit: isCrit)
    }

    func receiveDamage(_ amount: Int, isCrit: Bool) {
        guard hp > 0 else { return }
        hp -= max(1, amount)
        if hp <= 0 {
            if let crush { fell(damage: crush) } else { shatter() }
            onBreak?(self)
            return
        }
        // Вспышка и встряска от попадания
        removeAction(forKey: "hit")
        colorBlendFactor = 0.6
        run(.sequence([.group([.colorize(withColorBlendFactor: 0, duration: 0.12),
                               .sequence([.moveBy(x: 2, y: 0, duration: 0.03), .moveBy(x: -4, y: 0, duration: 0.05),
                                          .moveBy(x: 2, y: 0, duration: 0.03)])])]), withKey: "hit")
    }

    func receiveStatus(_ kind: StatusKind, duration: TimeInterval) {}

    /// Дерево падает: поворот на 90° вокруг основания в сторону от удара, с разгоном, отскок о землю,
    /// щепки и пыль по длине ствола, урон по стволу (`onFell`); бревно полежит и растает
    private func fell(damage: Int) {
        physicsBody = nil
        guard let parent, let texture else {
            removeFromParent()
            return
        }
        let baseShare: CGFloat = 0.08
        let trunk = SKSpriteNode(texture: texture, size: size)
        trunk.anchorPoint = CGPoint(x: 0.5, y: baseShare)
        let base = CGPoint(x: position.x, y: position.y - size.height * (0.5 - baseShare))
        trunk.position = base
        trunk.zPosition = zPosition
        parent.addChild(trunk)
        removeFromParent()
        // Удар слева — падает вправо (по часовой), иначе влево; без источника — случайно
        let right = lastHitFrom.map { $0.x <= position.x } ?? Bool.random()
        let side: CGFloat = right ? 1 : -1
        let fall = SKAction.rotate(toAngle: -side * .pi / 2, duration: 0.55)
        fall.timingMode = .easeIn
        let length = size.height * (1 - baseShare) * 0.92
        let top = CGPoint(x: base.x + side * length, y: base.y)
        // Сам узел уже снят со сцены и из списков участка — к касанию земли его нет: всё нужное берём заранее
        let width = size.width
        let onFell = self.onFell
        let landed = SKAction.run { [weak trunk] in
            guard let trunk, let parent = trunk.parent else { return }
            let wood = [SKColor(red: 0.55, green: 0.36, blue: 0.2, alpha: 1), SKColor(red: 0.8, green: 0.62, blue: 0.38, alpha: 1),
                        SKColor(red: 0.3, green: 0.5, blue: 0.22, alpha: 1)]
            for i in 1...5 {
                let t = CGFloat(i) / 5
                let point = CGPoint(x: base.x + side * length * t, y: base.y + 4)
                VFX.chips(at: point, away: .pi / 2, colors: wood, count: 4, in: parent)
                Self.dust(at: point, scale: width, z: trunk.zPosition + 1, in: parent)
            }
            onFell?(base, top, max(18, width * 0.22), damage)
        }
        trunk.run(.sequence([
            .wait(forDuration: 0.08),
            fall,
            landed,
            .rotate(byAngle: side * 0.1, duration: 0.07),
            .rotate(byAngle: -side * 0.1, duration: 0.09),
            .wait(forDuration: 1.6),
            .fadeOut(withDuration: 0.6),
            .removeFromParent(),
        ]))
    }

    private static func dust(at point: CGPoint, scale: CGFloat, z: CGFloat, in parent: SKNode) {
        let puff = SKSpriteNode(texture: MenuAmbience.dotTexture)
        puff.color = SKColor(red: 0.7, green: 0.65, blue: 0.55, alpha: 1)
        puff.colorBlendFactor = 1
        puff.alpha = 0.55
        puff.setScale(scale / 16 * 0.3)
        puff.position = point
        puff.zPosition = z
        parent.addChild(puff)
        puff.run(.sequence([
            .group([.moveBy(x: .random(in: -10...10), y: .random(in: 6...14), duration: 0.6),
                    .scale(by: 1.8, duration: 0.6), .fadeOut(withDuration: 0.6)]),
            .removeFromParent(),
        ]))
    }

    /// Ящик разваливается на куски своей же картинки (сетка 3×3): доски разлетаются дугой,
    /// кувыркаются, падают на землю вокруг и гаснут; между ними — мелкие щепки и пыль
    private func shatter() {
        physicsBody = nil
        guard let parent, let texture else {
            removeFromParent()
            return
        }
        let n = 3
        let piece = CGSize(width: size.width / CGFloat(n), height: size.height / CGFloat(n))
        let ground = position.y - size.height * 0.35
        for row in 0..<n {
            for col in 0..<n {
                // SKTexture(rect:in:) — доли текстуры, начало внизу слева
                let rect = CGRect(x: CGFloat(col) / CGFloat(n), y: CGFloat(row) / CGFloat(n),
                                  width: 1 / CGFloat(n), height: 1 / CGFloat(n))
                let part = SKSpriteNode(texture: SKTexture(rect: rect, in: texture), size: piece)
                let offset = CGPoint(x: (CGFloat(col) - 1) * piece.width, y: (CGFloat(row) - 1) * piece.height)
                part.position = CGPoint(x: position.x + offset.x, y: position.y + offset.y)
                part.zPosition = zPosition + 1
                parent.addChild(part)
                let push = CGFloat.random(in: 0.8...1.6)
                let landX = part.position.x + (offset.x == 0 ? .random(in: -12...12) : offset.x * push)
                let landY = ground + .random(in: -10...8) + offset.y * 0.3
                let up = SKAction.moveTo(y: part.position.y + .random(in: 14...30), duration: 0.16)
                up.timingMode = .easeOut
                let down = SKAction.moveTo(y: landY, duration: 0.26)
                down.timingMode = .easeIn
                part.run(.sequence([
                    .group([.moveTo(x: landX, duration: 0.42), .sequence([up, down]),
                            .rotate(byAngle: .random(in: -5...5), duration: 0.42)]),
                    .moveBy(x: 0, y: 3, duration: 0.05), .moveBy(x: 0, y: -3, duration: 0.07),
                    .wait(forDuration: .random(in: 0.5...0.9)),
                    .fadeOut(withDuration: 0.4),
                    .removeFromParent(),
                ]))
            }
        }
        // Щепки цвета досок и облачко пыли
        let wood = [SKColor(red: 0.2, green: 0.45, blue: 0.2, alpha: 1),
                    SKColor(red: 0.13, green: 0.3, blue: 0.13, alpha: 1),
                    SKColor(red: 0.35, green: 0.6, blue: 0.3, alpha: 1)]
        for _ in 0..<10 {
            let chip = SKSpriteNode(color: wood.randomElement()!,
                                    size: CGSize(width: .random(in: 3...7), height: .random(in: 2...4)))
            chip.position = position
            chip.zPosition = zPosition + 2
            chip.zRotation = .random(in: 0...(.pi))
            parent.addChild(chip)
            let angle = CGFloat.random(in: 0...(2 * .pi))
            let distance = CGFloat.random(in: 20...55)
            chip.run(.sequence([
                .group([.moveBy(x: cos(angle) * distance, y: sin(angle) * distance, duration: 0.3),
                        .rotate(byAngle: .random(in: -6...6), duration: 0.3)]),
                .wait(forDuration: 0.4),
                .fadeOut(withDuration: 0.4),
                .removeFromParent(),
            ]))
        }
        for _ in 0..<5 {
            let puff = SKSpriteNode(texture: MenuAmbience.dotTexture)
            puff.color = SKColor(red: 0.7, green: 0.65, blue: 0.55, alpha: 1)
            puff.colorBlendFactor = 1
            puff.alpha = 0.5
            puff.setScale(size.width / 16 * 0.35)
            puff.position = CGPoint(x: position.x + .random(in: -0.3...0.3) * size.width, y: ground + 4)
            puff.zPosition = zPosition + 2
            parent.addChild(puff)
            puff.run(.sequence([
                .group([.moveBy(x: .random(in: -14...14), y: .random(in: 6...16), duration: 0.6),
                        .scale(by: 1.8, duration: 0.6), .fadeOut(withDuration: 0.6)]),
                .removeFromParent(),
            ]))
        }
        removeFromParent()
    }
}
