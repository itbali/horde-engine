import SpriteKit

/// Погоня за целью: задаёт скорость физического тела в сторону цели,
/// останавливается на дистанции атаки. Учитывает статусы (slow/frozen).
/// Разворачивает спрайт по направлению.
final class ChaseComponent: Component {
    weak var entity: Entity?
    weak var target: SKNode?

    /// Обходить стены по карте `NavField`: она построена вокруг героя, поэтому идущему к другой цели не поможет
    var usesNav = true
    var speed: CGFloat
    var stopDistance: CGFloat
    /// Держать дистанцию: ближе этого — отходит (spitter 350–450, screamer 105–135)
    var retreatDistance: CGFloat = 0
    /// Спрайт для горизонтального флипа. Весь арт врагов и боссов (и статичный 2.0.1, и кадры
    /// анимации) — вид 3/4 лицом вправо или анфас, влево не смотрит никто. Поэтому зеркалим,
    /// только когда цель слева. Раньше «вправо» были только runner и construct, и ходок,
    /// крикун, взрывной, плевальщик шли к герою спиной.
    weak var sprite: SKSpriteNode?

    /// Застревание: если за полсекунды почти не сдвинулся, хотя должен идти, — отходит вбок
    private var probeTimer: TimeInterval = 0
    private var probeStart: CGPoint?
    private var sidestep: TimeInterval = 0
    private var sideSign: CGFloat = 1
    private var navTimer: TimeInterval = .random(in: 0..<0.15)
    private var navDirection: CGVector?
    #if DEBUG
    private var debugTimer: TimeInterval = 0
    #endif

    init(target: SKNode, speed: CGFloat, stopDistance: CGFloat, sprite: SKSpriteNode?) {
        self.target = target
        self.speed = speed
        self.stopDistance = stopDistance
        self.sprite = sprite
    }

    func update(deltaTime dt: TimeInterval) {
        guard let entity, let target, let body = entity.physicsBody else { return }

        let statusMult = entity.component(ofType: StatusEffectsComponent.self)?.speedMultiplier ?? 1
        guard statusMult > 0 else {
            body.velocity = .zero
            return
        }

        let dx = target.position.x - entity.position.x
        let dy = target.position.y - entity.position.y
        let distance = sqrt(dx * dx + dy * dy)

        let effectiveSpeed = speed * statusMult
        if retreatDistance > 0, distance < retreatDistance, distance > 0.001 {
            body.velocity = CGVector(dx: -dx / distance * effectiveSpeed, dy: -dy / distance * effectiveSpeed)
            return
        }
        guard distance > stopDistance, distance > 0.001 else {
            body.velocity = .zero
            return
        }
        // Стена между врагом и героем — в обход по карте (`NavField`, решение раз в 0,15 с), иначе по прямой
        navTimer -= dt
        if navTimer <= 0 {
            navTimer = 0.15
            navDirection = usesNav ? NavField.shared.direction(from: entity.position, to: target.position) : nil
        }
        var dir = navDirection ?? CGVector(dx: dx / distance, dy: dy / distance)
        if sidestep > 0 {
            sidestep -= dt
            dir = CGVector(dx: dir.dx * 0.3 - dir.dy * sideSign, dy: dir.dy * 0.3 + dir.dx * sideSign)
            let l = max(0.001, hypot(dir.dx, dir.dy))
            dir = CGVector(dx: dir.dx / l, dy: dir.dy / l)
        } else {
            probeTimer += dt
            if probeStart == nil { probeStart = entity.position }
            if probeTimer >= 0.5, let start = probeStart {
                let moved = hypot(entity.position.x - start.x, entity.position.y - start.y)
                // Прошёл меньше пятой части пути — упёрся (в угол, в другого врага у стены)
                if moved < effectiveSpeed * CGFloat(probeTimer) * 0.2, distance > stopDistance * 1.5 {
                    sidestep = 0.45
                    sideSign = -sideSign
                }
                probeTimer = 0
                probeStart = entity.position
            }
        }
        body.velocity = CGVector(dx: dir.dx * effectiveSpeed, dy: dir.dy * effectiveSpeed)
        #if DEBUG
        if entity is BossEntity, ProcessInfo.processInfo.arguments.contains("-demoNavLog") {
            debugTimer += dt
            if debugTimer > 0.5 {
                debugTimer = 0
                let nav = navDirection
                print(String(format: "[chase] boss at %.0f,%.0f rel %.0f,%.0f nav %@ dir %.2f,%.2f speed %.0f side %.2f",
                             entity.position.x, entity.position.y, -dx, -dy, nav.map { String(format: "%.2f,%.2f", $0.dx, $0.dy) } ?? "nil",
                             dir.dx, dir.dy, effectiveSpeed, sidestep))
            }
        }
        #endif

        if let sprite, abs(dx) > 1 {
            sprite.xScale = dx > 0 ? abs(sprite.xScale) : -abs(sprite.xScale)
        }
    }
}
