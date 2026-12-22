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
    /// Радиус крупного тела (босс): путь — по широким проходам, а застрял у стены — продавливается сквозь неё
    var bodyRadius: CGFloat = 0
    private var wedgeTimer: TimeInterval = 0
    private var wedgeStart: CGPoint?
    private(set) var squeezing: TimeInterval = 0
    private var squeezeStart = CGPoint.zero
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

    /// Долго не выходит из круга в 110 pt и упирается в стену (шаги вбок не в счёт): стены на время перестают его
    /// держать. Время стоянок (замах, оглушение) не считается. Баррикада инженера держит всегда — её ломают
    private func updateWedge(_ entity: Entity, _ body: SKPhysicsBody, speed: CGFloat, far: Bool, dt: TimeInterval) {
        guard squeezing <= 0, far else { wedgeTimer = 0; wedgeStart = nil; return }
        guard speed > 1 else { return }
        let start = wedgeStart ?? entity.position
        wedgeStart = start
        if hypot(entity.position.x - start.x, entity.position.y - start.y) > 110 {
            wedgeTimer = 0
            wedgeStart = entity.position
            return
        }
        wedgeTimer += dt
        guard wedgeTimer >= max(1.5, 240 / TimeInterval(speed)), body.collisionBitMask & GameConfig.Physics.obstacle != 0 else { return }
        let walls = body.allContactedBodies().filter { $0.categoryBitMask & GameConfig.Physics.obstacle != 0 }
        guard !walls.isEmpty, !walls.contains(where: { $0.node is BarricadeEffect }) else { return }
        body.collisionBitMask &= ~GameConfig.Physics.obstacle
        wedgeTimer = 0
        wedgeStart = nil
        squeezeStart = entity.position
        squeezing = 0.001
    }

    /// Прошёл стену и выбрался на свободное место — стены снова держат
    private func finishSqueeze(_ entity: Entity, _ body: SKPhysicsBody, dt: TimeInterval) {
        squeezing += dt
        let passed = hypot(entity.position.x - squeezeStart.x, entity.position.y - squeezeStart.y) > bodyRadius
        guard passed || squeezing > 4, let world = entity.scene?.physicsWorld,
              NavField.isFree(entity.position, radius: bodyRadius, world: world, points: 24),
              NavField.isFree(entity.position, radius: bodyRadius / 2, world: world) else { return }
        body.collisionBitMask |= GameConfig.Physics.obstacle
        squeezing = 0
    }

    func update(deltaTime dt: TimeInterval) {
        guard let entity, let target, let body = entity.physicsBody else { return }

        if squeezing > 0 { finishSqueeze(entity, body, dt: dt) }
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
            navDirection = usesNav ? NavField.shared.direction(from: entity.position, to: target.position, radius: bodyRadius) : nil
        }
        if bodyRadius > 0 { updateWedge(entity, body, speed: effectiveSpeed, far: distance > stopDistance * 1.5, dt: dt) }
        var dir = navDirection ?? CGVector(dx: dx / distance, dy: dy / distance)
        if sidestep > 0, squeezing <= 0 {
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
                             dir.dx, dir.dy, effectiveSpeed, sidestep) + (squeezing > 0 ? " squeeze" : ""))
            }
        }
        #endif

        if let sprite, abs(dx) > 1 {
            sprite.xScale = dx > 0 ? abs(sprite.xScale) : -abs(sprite.xScale)
        }
    }
}
