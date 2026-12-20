import SpriteKit

/// Ствол в руках героя: картинка текущего оружия (`assets/weapons/<ствол>.webp`, профиль стволом вправо),
/// повёрнутая к цели, с отдачей при выстреле. Хват, дуло и длина — из `assets/weapons/grips.json`
/// (`scripts/sprites/weapon_grips.py`). Узел — ребёнок героя, а не его спрайта: зеркало спрайта по
/// направлению бега не должно крутить оружие.
final class WeaponHoldNode: SKNode {

    private struct Grip: Decodable {
        let crop: [CGFloat]
        let grip: [CGFloat]
        let muzzle: [CGFloat]
        let length: CGFloat
    }

    private static let grips: [String: Grip] = {
        guard let data = AssetStore.data(subdirectory: "weapons", "grips", ext: "json"),
              let grips = try? JSONDecoder().decode([String: Grip].self, from: data) else { return [:] }
        return grips
    }()

    /// Рука относительно центра героя, в долях роста (центр — середина тела, ноги на −0,5). Скин с другим
    /// героем задаёт свою в `weapons/hold.json`: `{"hand": [0.22, -0.24]}` — у лесоруба большая голова,
    /// и на −0,12 топорище выходило из бороды
    private static let hand: CGPoint = {
        struct Hold: Decodable { let hand: [CGFloat] }
        guard let data = AssetStore.data(subdirectory: "weapons", "hold", ext: "json"),
              let hold = try? JSONDecoder().decode(Hold.self, from: data), hold.hand.count == 2
        else { return CGPoint(x: 0.1, y: -0.12) }
        return CGPoint(x: hold.hand[0], y: hold.hand[1])
    }()
    /// Угол покоя: ствол чуть вниз по направлению взгляда
    private static let restDrop: CGFloat = -0.25

    private let heroHeight: CGFloat
    private let pivot = SKNode()
    private let sprite = SKSpriteNode()
    private(set) var weapon: WeaponType?
    /// Дуло относительно хвата (без поворота), в единицах мира
    private var muzzleOffset = CGPoint.zero

    private var aimAngle: CGFloat = 0
    /// Сколько ещё держим прицел после последнего выстрела, потом — опускаем ствол по ходу движения
    private(set) var aimHold: TimeInterval = 0
    private var facingLeft = false

    init(heroHeight: CGFloat) {
        self.heroHeight = heroHeight
        super.init()
        addChild(pivot)
        pivot.addChild(sprite)
        pivot.position = CGPoint(x: Self.hand.x * heroHeight, y: Self.hand.y * heroHeight)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Есть ли картинка и хват для ствола (без них герой стреляет «из тела», как раньше)
    var hasWeapon: Bool { weapon != nil && !sprite.isHidden }

    func show(_ type: WeaponType) {
        guard type != weapon else { return }
        weapon = type
        guard let grip = Self.grips[type.iconName], grip.crop.count == 4 else {
            sprite.isHidden = true
            return
        }
        sprite.isHidden = false
        // Фильтр меняем только у вырезки: общая текстура ствола в кэше нужна HUD и арсеналу как есть
        let full = AssetStore.texture(.weapons, type.iconName)
        let texture = SKTexture(rect: CGRect(x: grip.crop[0], y: grip.crop[1], width: grip.crop[2], height: grip.crop[3]),
                                in: full)
        texture.filteringMode = .nearest
        sprite.texture = texture
        let length = grip.length * heroHeight
        let aspect = texture.size().height / max(1, texture.size().width)
        sprite.size = CGSize(width: length, height: length * aspect)
        sprite.anchorPoint = CGPoint(x: grip.grip[0], y: grip.grip[1])
        muzzleOffset = CGPoint(x: (grip.muzzle[0] - grip.grip[0]) * sprite.size.width,
                               y: (grip.muzzle[1] - grip.grip[1]) * sprite.size.height)
        applyAngle()
    }

    /// Направление взгляда по бегу (когда не стреляем)
    func setFacing(left: Bool) {
        guard aimHold <= 0, left != facingLeft else { return }
        facingLeft = left
        applyAngle()
    }

    /// Выстрел в направлении `angle`: прицел, отдача, герой смотрит в сторону цели.
    /// `holdFor` — сколько держать прицел (до следующего выстрела), чтобы между выстрелами
    /// герой не разворачивался по ходу бега и обратно
    func fire(angle: CGFloat, holdFor: TimeInterval = 0.45) {
        aim(angle, holdFor: holdFor)
        applyAngle()
        // Отдача: короткий рывок ствола назад, к руке
        sprite.removeAction(forKey: "recoil")
        let kick = heroHeight * 0.07
        sprite.position = CGPoint(x: -kick, y: 0)
        let back = SKAction.move(to: .zero, duration: 0.09)
        back.timingMode = .easeOut
        sprite.run(back, withKey: "recoil")
    }

    /// Взмах оружия ближнего боя: из-за плеча через цель дугой `arc` (градусы) за `duration`
    func swing(angle: CGFloat, arc: CGFloat, duration: TimeInterval, holdFor: TimeInterval) {
        aim(angle, holdFor: holdFor)
        applyAngle()
        let left = cos(angle) < 0
        let half = arc * .pi / 360
        // Сверху вниз по ту сторону, куда смотрит герой: справа — по часовой, слева — зеркально
        let from = angle + (left ? -half : half), to = angle + (left ? half : -half)
        pivot.removeAction(forKey: "swing")
        pivot.zRotation = from
        let sweep = SKAction.customAction(withDuration: max(0.05, duration)) { [weak self] node, elapsed in
            let t = min(1, elapsed / CGFloat(max(0.05, duration)))
            let eased = 1 - (1 - t) * (1 - t)
            node.zRotation = from + (to - from) * eased
            if t >= 1 { self?.applyAngle() }
        }
        pivot.run(.sequence([sweep, .run { [weak self] in self?.applyAngle() }]), withKey: "swing")
    }

    /// Держать прицел без выстрела (перезарядка): герой не отворачивается от цели
    func keepAim(angle: CGFloat, holdFor: TimeInterval) {
        aim(angle, holdFor: holdFor)
        applyAngle()
    }

    /// Сторона меняется, только если цель заметно по другую сторону: у вертикали (враг прямо
    /// над или под героем) угол колеблется около 90°, и без запаса героя зеркалило на каждом выстреле
    private func aim(_ angle: CGFloat, holdFor: TimeInterval) {
        aimAngle = angle
        aimHold = max(aimHold, holdFor)
        let c = cos(angle)
        let wantLeft: Bool? = c < -Self.turnMargin ? true : (c > Self.turnMargin ? false : nil)
        // Не чаще раза в turnLock: когда герой пробегает сквозь толпу, цель на миг перескакивает
        // с одной стороны на другую — без паузы его дёргало туда-сюда
        if let wantLeft, wantLeft != facingLeft, turnLock <= 0 {
            facingLeft = wantLeft
            turnLock = Self.turnLockTime
        }
    }

    private var turnLock: TimeInterval = 0
    private static let turnLockTime: TimeInterval = 0.3

    /// cos угла, за которым герой поворачивается к цели (~75° от горизонтали)
    private static let turnMargin: CGFloat = 0.25

    func update(deltaTime dt: TimeInterval) {
        turnLock = max(0, turnLock - dt)
        guard aimHold > 0 else { return }
        aimHold -= dt
        if aimHold <= 0 { applyAngle() }
    }

    /// Смотрит ли герой влево (по прицелу или по бегу)
    var isFacingLeft: Bool { facingLeft }

    /// Дуло относительно центра героя при выстреле под углом `angle`
    func muzzlePoint(angle: CGFloat) -> CGPoint {
        // Сторона — как в applyAngle: у вертикали по взгляду героя, иначе по направлению выстрела
        let c = cos(angle)
        let left = abs(c) > Self.turnMargin ? c < 0 : facingLeft
        let offset = CGPoint(x: muzzleOffset.x, y: left ? -muzzleOffset.y : muzzleOffset.y)
        let s = sin(angle)
        // Рука — по той же стороне (pivot мог ещё не развернуться к этому углу)
        let handX = Self.hand.x * heroHeight * (left ? -1 : 1)
        return CGPoint(x: handX + offset.x * c - offset.y * s,
                       y: pivot.position.y + offset.x * s + offset.y * c)
    }

    private func applyAngle() {
        let angle: CGFloat = aimHold > 0 ? aimAngle : (facingLeft ? .pi - Self.restDrop : Self.restDrop)
        // Ствол зеркалим по стороне взгляда; но если цель явно позади (герой ещё не успел
        // развернуться) — по направлению ствола, иначе он был бы вверх ногами
        let c = cos(angle)
        let left = abs(c) > Self.turnMargin ? c < 0 : facingLeft
        // Влево — зеркалим по вертикали, иначе оружие окажется вверх ногами
        sprite.yScale = left ? -1 : 1
        pivot.position.x = Self.hand.x * heroHeight * (left ? -1 : 1)
        pivot.zRotation = angle
        // Ствол вверх — за спиной (дальняя рука), иначе — перед телом
        zPosition = sin(angle) > 0.75 ? -0.5 : 1
    }
}
