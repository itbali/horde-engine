import SpriteKit

/// Плавающий джойстик 2.0.1 (`VirtualJoystick`: restPosition, touchOrigin): в покое
/// еле заметен слева внизу, под пальцем переезжает в точку касания, отпущенный
/// возвращается в restPosition. Рисуется программно (ассетов для него нет).
final class VirtualJoystick: SKNode {

    /// Нормализованный вектор отклонения [-1; 1]; .zero в мёртвой зоне
    private(set) var velocity: CGVector = .zero

    private let base: SKShapeNode
    private let knob: SKShapeNode
    /// Идентификатор пальца, которым управляется джойстик
    private(set) var trackedTouch: UITouch?
    /// Где джойстик ждёт касания (ставит сцена)
    var restPosition: CGPoint = .zero {
        didSet { if trackedTouch == nil { position = restPosition } }
    }
    private static let restAlpha: CGFloat = 0.22

    override init() {
        base = SKShapeNode(circleOfRadius: GameConfig.joystickBaseRadius)
        base.strokeColor = SKColor(white: 1, alpha: 0.5)
        base.fillColor = SKColor(white: 1, alpha: 0.08)
        base.lineWidth = 2

        knob = SKShapeNode(circleOfRadius: GameConfig.joystickKnobRadius)
        knob.strokeColor = SKColor(white: 1, alpha: 0.7)
        knob.fillColor = SKColor(white: 1, alpha: 0.35)
        knob.lineWidth = 1.5

        super.init()
        addChild(base)
        addChild(knob)
        alpha = Self.restAlpha
        zPosition = GameConfig.Z.hud
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Управление касаниями (зовёт сцена)

    func begin(touch: UITouch, at position: CGPoint) {
        guard trackedTouch == nil else { return }
        trackedTouch = touch
        self.position = position
        knob.position = .zero
        velocity = .zero
        alpha = 1
    }

    func move(touch: UITouch, to position: CGPoint) {
        guard touch === trackedTouch else { return }

        let dx = position.x - self.position.x
        let dy = position.y - self.position.y
        let distance = sqrt(dx * dx + dy * dy)
        let radius = GameConfig.joystickBaseRadius

        // Кноб не выходит за пределы базы
        let clamped = min(distance, radius)
        let angle = atan2(dy, dx)
        knob.position = CGPoint(x: cos(angle) * clamped, y: sin(angle) * clamped)

        let magnitude = clamped / radius
        if magnitude < GameConfig.joystickDeadZone {
            velocity = .zero
        } else {
            velocity = CGVector(dx: cos(angle) * magnitude, dy: sin(angle) * magnitude)
        }
    }

    func end(touch: UITouch) {
        guard touch === trackedTouch else { return }
        cancel()
    }

    /// Принудительный сброс (пауза, сворачивание приложения)
    func cancel() {
        trackedTouch = nil
        velocity = .zero
        knob.position = .zero
        position = restPosition
        alpha = Self.restAlpha
    }
}
