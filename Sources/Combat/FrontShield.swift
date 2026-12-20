import SpriteKit

/// Щит спереди (щитоносец, капитан ОМОНа): пули со стороны щита (±`halfAngle` от его направления) теряют
/// долю `block` урона; взрывы, цепные молнии и яд идут мимо щита (`receiveDamage`, а не `receiveShot`).
/// Щит поворачивается к герою не быстрее `turnRate` рад/с — обойти можно рывком или бегом по кругу
struct FrontShield {
    let turnRate: CGFloat
    let halfAngle: CGFloat
    let block: CGFloat
    /// Куда смотрит щит (рад, мировое направление)
    private(set) var angle: CGFloat = 0
    /// Развёрнут к герою на первом кадре (позицию спавнер ставит уже после init)
    private(set) var aimed = false
    /// Опущен (капитан кричит в мегафон): пули проходят полностью
    var isLowered = false
    /// Дробная часть урона сквозь щит: у пистолета пуля — 1 урона, без остатка щит не гасил бы ничего
    private var carry: CGFloat = 0

    init(turnRate: CGFloat, halfAngle: CGFloat, block: CGFloat) {
        self.turnRate = turnRate
        self.halfAngle = halfAngle
        self.block = block
    }

    /// Повернуть к точке не быстрее `turnRate`; первый вызов — сразу к ней
    mutating func turn(from position: CGPoint, toward point: CGPoint, dt: TimeInterval) {
        let want = atan2(point.y - position.y, point.x - position.x)
        guard aimed else {
            aimed = true
            angle = want
            return
        }
        let step = turnRate * CGFloat(dt)
        angle += max(-step, min(step, Self.wrap(want - angle)))
    }

    /// Пуля со стороны `origin` попадает в щит
    func covers(_ origin: CGPoint, from position: CGPoint) -> Bool {
        guard aimed, !isLowered else { return false }
        return abs(Self.wrap(atan2(origin.y - position.y, origin.x - position.x) - angle)) <= halfAngle
    }

    /// Сколько урона пули проходит сквозь щит (остаток копится: при уроне 1 и щите 80% проходит каждая пятая)
    mutating func pass(_ amount: Int) -> Int {
        carry += CGFloat(amount) * (1 - block)
        let through = Int(carry + 1e-6)  // 1 − 0,8 в плавающей точке — 0,1999…
        carry -= CGFloat(through)
        return through
    }

    private static func wrap(_ value: CGFloat) -> CGFloat {
        var diff = value
        while diff > .pi { diff -= 2 * .pi }
        while diff < -.pi { diff += 2 * .pi }
        return diff
    }

    /// Сектор щита на земле (полупрозрачный клин с краем): видно, с какой стороны пули не берут.
    /// Тонкая дуга читалась как белый хвост. Сплюснут узлом — поворачивать нужно сам клин (`zRotation`)
    static func groundArc(radius: CGFloat, halfAngle: CGFloat) -> SKShapeNode {
        let path = CGMutablePath()
        path.move(to: .zero)
        path.addArc(center: .zero, radius: radius, startAngle: -halfAngle, endAngle: halfAngle, clockwise: false)
        path.closeSubpath()
        let arc = SKShapeNode(path: path)
        arc.fillColor = SKColor(red: 0.6, green: 0.75, blue: 1, alpha: 0.16)
        arc.strokeColor = SKColor(red: 0.75, green: 0.85, blue: 1, alpha: 0.45)
        arc.lineWidth = 1.5
        arc.zPosition = -1
        return arc
    }
}
