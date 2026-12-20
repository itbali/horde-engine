import SpriteKit

/// Движение сущности по нормализованному вектору ввода (джойстик).
final class MovementComponent: Component {
    weak var entity: Entity?

    /// Вектор ввода в диапазоне [-1; 1] по осям; ставит GameScene из джойстика
    var input: CGVector = .zero
    var speed: CGFloat
    /// Сцепление, 1/с: бесконечность — скорость сразу как у джойстика; на льду (`IceSlickHazard.grip`) —
    /// догоняет его плавно, герой скользит
    var grip: CGFloat = .infinity

    init(speed: CGFloat) {
        self.speed = speed
    }

    func update(deltaTime dt: TimeInterval) {
        guard let entity else { return }
        if let body = entity.physicsBody {
            // Через физику — коллизии с толпой и препятствиями работают сами
            let desired = CGVector(dx: input.dx * speed, dy: input.dy * speed)
            if grip.isFinite {
                let blend = min(1, grip * CGFloat(dt))
                body.velocity = CGVector(dx: body.velocity.dx + (desired.dx - body.velocity.dx) * blend,
                                         dy: body.velocity.dy + (desired.dy - body.velocity.dy) * blend)
            } else {
                body.velocity = desired
            }
        } else if input != .zero {
            entity.position.x += input.dx * speed * CGFloat(dt)
            entity.position.y += input.dy * speed * CGFloat(dt)
        }
    }
}
