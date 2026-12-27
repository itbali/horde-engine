import SpriteKit

/// HUD забега в виде 2.0.1 (горизонтальный экран). Ребёнок камеры — живёт в
/// экранных координатах (центр экрана — 0,0).
///
/// Вёрстка снята со скриншотов 2.0.1 (iPhone Pro Max, 932×430 pt, @3x):
/// - слева сверху: полоса здоровья, рядом полоса патронов, под ними миникарта;
/// - по центру сверху: счётчик волны «Wave N / Hostiles: убито/всего»;
/// - справа сверху: монеты, под ними кнопки рюкзака и настроек (пауза);
/// - справа снизу: кнопки навыков в рамках skill_bg со счётчиком «xN».
/// Левый край отсчитывается от safe area (+10.6 pt), правый — от края экрана,
/// как в оригинале.
final class HUDNode: SKNode {

    // MARK: Замеры 2.0.1 (pt)

    private enum Layout {
        static let barSize = CGSize(width: 150.3, height: 37.3)
        static let healthBarSize = CGSize(width: 161.7, height: 37.3)
        static let barCenterY: CGFloat = 22.3
        static let leftMargin: CGFloat = 10.6
        static let barGap: CGFloat = 3.7
        // Заливка здоровья внутри полосы
        static let hpFillX: CGFloat = 42.7
        // До внутреннего края рамки: при 118.3 полная заливка заезжала на правый скос
        static let hpFillWidth: CGFloat = 112
        static let hpFillHeight: CGFloat = 8.7
        static let hpFillCenterY: CGFloat = 21.7
        // Текст в полосах патронов и монет — 62% ширины
        static let barTextX: CGFloat = 0.62
        // Перезарядка: полупрозрачная оранжевая заливка тёмного поля полосы патронов,
        // позади надписи. В 2.0.1 была полоска 4 pt на нижней кромке рамки — налезала на рамку
        static let reloadX: CGFloat = 37
        static let reloadWidth: CGFloat = 103
        static let reloadHeight: CGFloat = 13
        static let reloadCenterY: CGFloat = 22.3
        // Счётчик волны
        static let waveSize = CGSize(width: 130, height: 60)
        static let waveCenterY: CGFloat = 33
        static let waveTitleY: CGFloat = 20.5
        static let waveHostilesY: CGFloat = 37.5
        // Справа: центры от правого края экрана
        static let coinsCenterFromRight: CGFloat = 142.8
        static let squareButton: CGFloat = 75.3
        static let backpackFromRight: CGFloat = 118.7
        static let settingsFromRight: CGFloat = 48
        static let squareCenterY: CGFloat = 81.5
        // Миникарта
        static let minimapSize = CGSize(width: 75, height: 74)
        static let minimapTop: CGFloat = 46.7
        // Навыки: центры от правого края, от низа экрана
        static let skillSize: CGFloat = 52.5
        // Рывок — крупная кнопка в углу, навыки дугой вокруг неё (большой палец достаёт до
        // каждого, не перехватывая телефон). В 2.0.1 был ряд навыков внизу и бледный круг
        // рывка над ним — круг не читался как кнопка.
        static let dashRadius: CGFloat = 38
        static let dashCenterFromRight: CGFloat = 66
        static let dashCenterFromBottom: CGFloat = 62
        static let skillArcRadius: CGFloat = 114
    }

    private static let green = Skin.color("hud.green", SKColor(red: 25 / 255, green: 140 / 255, blue: 25 / 255, alpha: 1))
    private static let orange = Skin.color("hud.orange", SKColor(red: 1, green: 0.6, blue: 0, alpha: 1))
    private static let gold = Skin.color("hud.gold", SKColor(red: 1, green: 217 / 255, blue: 0, alpha: 1))

    private let sceneSize: CGSize
    private let insets: UIEdgeInsets

    private let hpFill: SKSpriteNode
    private let hpLabel: SKLabelNode
    private let ammoLabel: SKLabelNode
    private let reloadFill: SKSpriteNode
    private let waveLabel: SKLabelNode
    private let hostilesLabel: SKLabelNode
    private let coinsLabel: SKLabelNode
    private let statusRow = SKNode()
    let minimap: MinimapNode

    // Босс
    private let bossBar = SKNode()
    private let bossFill: SKSpriteNode
    private let bossNameLabel: SKLabelNode
    private let bossBarWidth: CGFloat = 180

    // Кнопки
    private(set) var abilityButtons: [AbilityButton] = []
    /// Шестерёнка: пауза с настройками (как в 2.0.1)
    var onPause: (() -> Void)?
    /// Рюкзак: инвентарь
    var onBackpack: (() -> Void)?
    /// Хит-зона полосы патронов: тап по ней переключает ствол лоадаута
    private(set) var weaponBarFrame: CGRect = .zero
    /// Ячейки стволов лоадаута под полосой патронов (видны, если стволов больше одного)
    private var weaponSlots: [(frame: CGRect, back: SKShapeNode)] = []
    private var weaponSlotsLeft: CGFloat = 0
    /// Миникарта, рюкзак и настройки (`depth(over:)`)
    private var sidePlates: [CGRect] = []
    /// Рывок 2.0.1 (`DashButton`): полупрозрачный круг справа над навыками
    let dashButton: DashButton
    /// Стрелки у края экрана на врагов за кадром (`DirectionArrows`)
    private var arrows: [SKShapeNode] = []
    /// Стрелки к добыче за кадром (веб-версия: showLootArrows) — шевроны с обводкой, чуть глубже от края
    private var lootArrows: [SKShapeNode] = []
    private var lastStatusKey = ""

    init(sceneSize: CGSize, insets: UIEdgeInsets = .zero) {
        self.sceneSize = sceneSize
        self.insets = insets
        hpFill = SKSpriteNode(color: HUDNode.green, size: CGSize(width: Layout.hpFillWidth, height: Layout.hpFillHeight))
        hpLabel = HUDNode.makeLabel(size: 11)
        ammoLabel = HUDNode.makeLabel(size: 12.5)
        reloadFill = SKSpriteNode(color: HUDNode.orange, size: CGSize(width: Layout.reloadWidth, height: Layout.reloadHeight))
        waveLabel = HUDNode.makeLabel(size: 15)
        hostilesLabel = HUDNode.makeLabel(size: 11.5, bold: false)
        coinsLabel = HUDNode.makeLabel(size: 14)
        minimap = MinimapNode(size: Layout.minimapSize)
        bossFill = SKSpriteNode(color: SKColor(red: 0.75, green: 0.1, blue: 0.3, alpha: 1),
                                size: CGSize(width: 180, height: 8))
        bossNameLabel = HUDNode.makeLabel(size: 11)
        dashButton = DashButton(radius: Layout.dashRadius)

        super.init()
        zPosition = GameConfig.Z.hud

        let left = -sceneSize.width / 2 + insets.left + Layout.leftMargin
        let right = sceneSize.width / 2

        // Здоровье
        let healthBar = SKSpriteNode(texture: AssetStore.texture(.hud, "health_bar"), size: Layout.healthBarSize)
        healthBar.position = CGPoint(x: left + Layout.healthBarSize.width / 2, y: top(Layout.barCenterY))
        addChild(healthBar)
        hpFill.anchorPoint = CGPoint(x: 0, y: 0.5)
        hpFill.position = CGPoint(x: left + Layout.hpFillX, y: top(Layout.hpFillCenterY))
        hpFill.zPosition = 1
        addChild(hpFill)
        hpLabel.position = CGPoint(x: left + Layout.hpFillX + Layout.hpFillWidth / 2, y: top(Layout.barCenterY))
        hpLabel.zPosition = 2
        addChild(hpLabel)

        // Патроны
        let weaponLeft = left + Layout.healthBarSize.width + Layout.barGap
        let weaponBar = SKSpriteNode(texture: AssetStore.texture(.hud, "weapon_bar"), size: Layout.barSize)
        weaponBar.position = CGPoint(x: weaponLeft + Layout.barSize.width / 2, y: top(Layout.barCenterY))
        addChild(weaponBar)
        weaponBarFrame = weaponBar.frame
        ammoLabel.position = CGPoint(x: weaponLeft + Layout.barSize.width * Layout.barTextX, y: top(Layout.barCenterY))
        ammoLabel.zPosition = 2
        addChild(ammoLabel)
        reloadFill.anchorPoint = CGPoint(x: 0, y: 0.5)
        reloadFill.position = CGPoint(x: weaponLeft + Layout.reloadX, y: top(Layout.reloadCenterY))
        reloadFill.zPosition = 1
        reloadFill.alpha = 0.35
        // Игра только с оружием ближнего боя (топоры, мечи): патронов нет — полоска не нужна
        if GameContent.current.weapons.allSatisfy({ $0.melee != nil }) {
            weaponBar.isHidden = true
            ammoLabel.isHidden = true
            reloadFill.alpha = 0
        }
        reloadFill.isHidden = true
        addChild(reloadFill)
        weaponSlotsLeft = weaponLeft

        // Волна — по центру; на узком экране (iPad mini в портрете, 744 pt) центр занят
        // полосой патронов, тогда плашка встаёт посередине между патронами и монетами
        let weaponRight = weaponLeft + Layout.barSize.width
        let coinsLeft = right - Layout.coinsCenterFromRight - Layout.barSize.width / 2
        let waveX = weaponRight + 4 > -Layout.waveSize.width / 2 ? (weaponRight + coinsLeft) / 2 : 0
        let waveBack = SKSpriteNode(texture: AssetStore.texture(.hud, "wave_counter"), size: Layout.waveSize)
        waveBack.position = CGPoint(x: waveX, y: top(Layout.waveCenterY))
        addChild(waveBack)
        waveLabel.position = CGPoint(x: waveX, y: top(Layout.waveTitleY))
        waveLabel.zPosition = 1
        addChild(waveLabel)
        hostilesLabel.fontColor = Skin.ink(0.75, alpha: 1)
        hostilesLabel.position = CGPoint(x: waveX, y: top(Layout.waveHostilesY))
        hostilesLabel.zPosition = 1
        addChild(hostilesLabel)

        // Статусы игрока и полоса босса — под счётчиком волны
        bossNameLabel.position = CGPoint(x: 0, y: 10)
        bossBar.addChild(bossNameLabel)
        let bossBack = SKSpriteNode(color: Skin.ink(0, alpha: 0.6), size: CGSize(width: bossBarWidth + 4, height: 12))
        bossBar.addChild(bossBack)
        bossFill.anchorPoint = CGPoint(x: 0, y: 0.5)
        bossFill.position = CGPoint(x: -bossBarWidth / 2, y: 0)
        bossFill.zPosition = 1
        bossBar.addChild(bossFill)
        bossBar.isHidden = true
        addChild(bossBar)
        addChild(statusRow)

        // Монеты
        let coinsBar = SKSpriteNode(texture: AssetStore.texture(.hud, "coins_bar"), size: Layout.barSize)
        let coinsCenterX = right - Layout.coinsCenterFromRight
        coinsBar.position = CGPoint(x: coinsCenterX, y: top(Layout.barCenterY))
        addChild(coinsBar)
        coinsLabel.fontColor = HUDNode.gold
        coinsLabel.position = CGPoint(x: coinsCenterX - Layout.barSize.width / 2 + Layout.barSize.width * Layout.barTextX,
                                      y: top(Layout.barCenterY))
        coinsLabel.zPosition = 1
        addChild(coinsLabel)

        // Рюкзак и настройки
        let backpack = GameButton(texture: AssetStore.texture(.hud, "bagpack"), height: Layout.squareButton)
        backpack.position = CGPoint(x: right - Layout.backpackFromRight, y: top(Layout.squareCenterY))
        backpack.onTap = { [weak self] in self?.onBackpack?() }
        addChild(backpack)
        let settings = GameButton(texture: AssetStore.texture(.hud, "settings"), height: Layout.squareButton)
        settings.position = CGPoint(x: right - Layout.settingsFromRight, y: top(Layout.squareCenterY))
        settings.onTap = { [weak self] in self?.onPause?() }
        addChild(settings)

        sidePlates = [backpack, settings].map { $0.calculateAccumulatedFrame() }

        // Миникарта
        minimap.position = CGPoint(x: left - 0.6 + Layout.minimapSize.width / 2,
                                   y: top(Layout.minimapTop + Layout.minimapSize.height / 2))
        addChild(minimap)
        sidePlates.append(CGRect(x: minimap.position.x - Layout.minimapSize.width / 2, y: minimap.position.y - Layout.minimapSize.height / 2,
                                 width: Layout.minimapSize.width, height: Layout.minimapSize.height))

        // Под счётчиком волны, по центру: цель забега и серия убийств (иконки `UIIcon`, текст с тенью).
        // Слева под миникартой их закрывала тестовая панель. Высота — в `layoutInfoRows`
        for (node, label, icon) in [(taskNode, taskLabel, "target"), (goalNode, goalLabel, "target"), (comboNode, comboLabel, "flame")] {
            node.position = CGPoint(x: waveX, y: 0)
            if let sprite = UIIcon.sprite(icon, size: 15) {
                sprite.name = "icon"
                node.addChild(sprite)
            }
            label.horizontalAlignmentMode = .left
            TextPlate.addShadow(to: label)
            node.addChild(label)
            node.isHidden = true
            addChild(node)
        }
        comboLabel.fontColor = SKColor(red: 1, green: 0.7, blue: 0.3, alpha: 1)
        layoutInfoRows()

        dashButton.position = dashCenter
        addChild(dashButton)

        update(hp: GameConfig.playerMaxHP, maxHP: GameConfig.playerMaxHP, elapsed: 0, kills: 0, coins: 0)
        setWave(1, killed: 0, total: 0)
    }

    /// Крупная надпись по центру («BOSS IS COMING...», «BOSS DEFEATED! +500»)
    func showBanner(_ text: String, color: SKColor = Skin.ink(1), duration: TimeInterval = 2) {
        // Два баннера сразу (событие волны и мини-босс, босс и цель забега) не накладываются:
        // прежние уходят строкой выше
        enumerateChildNodes(withName: "banner") { old, _ in
            old.run(.moveBy(x: 0, y: 44, duration: 0.15))
        }
        let label = HUDNode.makeLabel(size: 30)
        label.name = "banner"
        label.text = text
        label.fontColor = color
        label.fit(width: sceneSize.width - 90)
        label.position = CGPoint(x: 0, y: sceneSize.height * 0.16)
        label.zPosition = 12
        TextPlate.attach(to: label, padding: CGSize(width: 48, height: 20))
        label.setScale(0.6)
        addChild(label)
        label.run(.sequence([
            .scale(to: 1, duration: 0.2),
            .repeat(.sequence([.fadeAlpha(to: 0.55, duration: 0.25), .fadeAlpha(to: 1, duration: 0.25)]),
                    count: max(1, Int(duration / 0.5) - 1)),
            .fadeOut(withDuration: 0.4),
            .removeFromParent(),
        ]))
    }

    /// Красные треугольники у края экрана в сторону ближайших врагов за кадром.
    /// offsets — смещения врагов от центра камеры в координатах HUD (уже делённые на зум)
    func updateArrows(offsets: [CGPoint]) {
        let maxArrows = 8
        let halfW = sceneSize.width / 2 - 14, halfH = sceneSize.height / 2 - 14
        let offscreen = offsets.filter { abs($0.x) > halfW || abs($0.y) > halfH }
            .sorted { $0.x * $0.x + $0.y * $0.y < $1.x * $1.x + $1.y * $1.y }
            .prefix(maxArrows)
        while arrows.count < offscreen.count {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 9, y: 0))
            path.addLine(to: CGPoint(x: -6, y: 6))
            path.addLine(to: CGPoint(x: -6, y: -6))
            path.closeSubpath()
            let arrow = SKShapeNode(path: path)
            arrow.fillColor = SKColor(red: 0.95, green: 0.2, blue: 0.2, alpha: 0.8)
            arrow.strokeColor = .clear
            arrow.zPosition = 3
            addChild(arrow)
            arrows.append(arrow)
        }
        for (index, arrow) in arrows.enumerated() {
            guard index < offscreen.count else { arrow.isHidden = true; continue }
            let p = offscreen[offscreen.startIndex + index]
            let scale = min(halfW / max(abs(p.x), 0.001), halfH / max(abs(p.y), 0.001))
            arrow.isHidden = false
            arrow.position = CGPoint(x: p.x * scale, y: p.y * scale)
            arrow.zRotation = atan2(p.y, p.x)
        }
    }

    /// Шевроны к ближайшей добыче за кадром (не больше четырёх), цвет — у каждой свой. Первые `pinned` целей (задача волны)
    /// важнее добычи: место им есть всегда
    func updateLootArrows(_ targets: [(offset: CGPoint, color: SKColor, mark: ColorMark)], pinned: Int = 0) {
        let maxArrows = 4
        let inset: CGFloat = 30
        // Сверху — ниже ряда HUD (плашка волны, цель, кнопки рюкзака и паузы), иначе стрелка ложится на них
        let halfW = sceneSize.width / 2 - inset
        let topH = sceneSize.height / 2 - 130, bottomH = sceneSize.height / 2 - inset
        func nearest(_ some: ArraySlice<(offset: CGPoint, color: SKColor, mark: ColorMark)>) -> [(offset: CGPoint, color: SKColor, mark: ColorMark)] {
            some.filter { abs($0.offset.x) > sceneSize.width / 2 - 14 || abs($0.offset.y) > sceneSize.height / 2 - 14 }
                .sorted { hypot($0.offset.x, $0.offset.y) < hypot($1.offset.x, $1.offset.y) }
        }
        let offscreen = (nearest(targets.prefix(pinned)) + nearest(targets.dropFirst(pinned))).prefix(maxArrows)
        while lootArrows.count < offscreen.count {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 11, y: 0))
            path.addLine(to: CGPoint(x: -6, y: 8))
            path.addLine(to: CGPoint(x: -2, y: 0))
            path.addLine(to: CGPoint(x: -6, y: -8))
            path.closeSubpath()
            let arrow = SKShapeNode(path: path)
            arrow.strokeColor = Skin.ink(0, alpha: 0.75)
            arrow.lineWidth = 1.5
            arrow.zPosition = 3
            arrow.run(.repeatForever(.sequence([.scale(to: 1.15, duration: 0.4), .scale(to: 1, duration: 0.4)])))
            addChild(arrow)
            lootArrows.append(arrow)
        }
        for (index, arrow) in lootArrows.enumerated() {
            guard index < offscreen.count else { arrow.isHidden = true; markArrow(index, nil, at: .zero); continue }
            let target = offscreen[offscreen.startIndex + index]
            let p = target.offset
            let scale = min(halfW / max(abs(p.x), 0.001), (p.y > 0 ? topH : bottomH) / max(abs(p.y), 0.001))
            arrow.isHidden = false
            arrow.fillColor = target.color
            markArrow(index, target.mark, at: CGPoint(x: p.x * scale - p.x / max(1, hypot(p.x, p.y)) * 20, y: p.y * scale - p.y / max(1, hypot(p.x, p.y)) * 20))
            arrow.position = CGPoint(x: p.x * scale, y: p.y * scale)
            arrow.zRotation = atan2(p.y, p.x)
        }
    }

    /// Знаки у шевронов добычи (`ColorMark`): что там — без цвета
    private var arrowMarks: [(mark: ColorMark, node: SKNode)?] = []

    private func markArrow(_ index: Int, _ mark: ColorMark?, at point: CGPoint) {
        guard ColorMark.isOn || !arrowMarks.isEmpty else { return }
        while arrowMarks.count <= index { arrowMarks.append(nil) }
        if arrowMarks[index]?.mark != mark || !ColorMark.isOn {
            arrowMarks[index]?.node.removeFromParent()
            arrowMarks[index] = nil
            guard ColorMark.isOn, let mark else { return }
            let node = mark.node(size: 14)
            node.zPosition = 4
            addChild(node)
            arrowMarks[index] = (mark, node)
        }
        arrowMarks[index]?.node.position = point
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Отступ от верха экрана (pt) → координата HUD
    private func top(_ y: CGFloat) -> CGFloat { sceneSize.height / 2 - y }

    private var dashCenter: CGPoint {
        let x = sceneSize.width / 2 - Layout.dashCenterFromRight
        return CGPoint(x: leftHand ? -x : x, y: -sceneSize.height / 2 + Layout.dashCenterFromBottom)
    }
    /// Настройка LEFT HAND: рывок и навыки — слева
    private let leftHand = MetaStore.isOn(.leftHand)

    // MARK: Стволы лоадаута

    /// Ряд ячеек под полосой патронов: иконка каждого взятого ствола, тап — взять его.
    /// В 2.0.1 смена была только тапом по полосе патронов, и её никто не находил.
    func installWeaponSlots(_ weapons: [WeaponType]) {
        weaponSlots.forEach { $0.back.removeFromParent() }
        weaponSlots = []
        guard weapons.count > 1 else { return }
        let side: CGFloat = 34, gap: CGFloat = 4
        let centerY = top(Layout.barCenterY + Layout.barSize.height / 2 + 6 + side / 2)
        for (index, weapon) in weapons.enumerated() {
            let back = SKShapeNode(rectOf: CGSize(width: side, height: side), cornerRadius: 5)
            back.fillColor = Skin.ink(0.06, alpha: 0.7)
            back.lineWidth = 1.5
            back.position = CGPoint(x: weaponSlotsLeft + side / 2 + CGFloat(index) * (side + gap), y: centerY)
            let icon = SKSpriteNode(texture: AssetStore.texture(.weapons, weapon.iconName))
            let fit = (side - 6) / max(icon.size.width, icon.size.height, 1)
            icon.size = CGSize(width: icon.size.width * fit, height: icon.size.height * fit)
            icon.name = "icon"
            back.addChild(icon)
            let number = HUDNode.makeLabel(size: 8)
            number.text = "\(index + 1)"
            number.fontColor = Skin.ink(1, alpha: 0.6)
            number.position = CGPoint(x: -side / 2 + 5, y: side / 2 - 6)
            back.addChild(number)
            addChild(back)
            // Хит-зона чуть больше ячейки: по маленькой иконке на бегу трудно попасть
            weaponSlots.append((back.frame.insetBy(dx: -gap / 2, dy: -6), back))
        }
    }

    func setCurrentWeaponSlot(_ current: Int) {
        for (index, slot) in weaponSlots.enumerated() {
            let active = index == current
            slot.back.strokeColor = active ? HUDNode.gold : Skin.ink(1, alpha: 0.25)
            // Иконки стволов тёмные — подложка светлая, иначе силуэт теряется
            slot.back.fillColor = Skin.ink(active ? 0.62 : 0.4, alpha: active ? 0.75 : 0.5)
            slot.back.childNode(withName: "icon")?.alpha = active ? 1 : 0.7
        }
    }

    func weaponSlot(at point: CGPoint) -> Int? {
        weaponSlots.firstIndex { $0.frame.contains(point) }
    }

    // MARK: Навыки

    /// Кнопки навыков — дугой вокруг рывка: первый слева от него, последний над ним
    func installAbilities(_ slots: [AbilitySlot]) {
        let center = dashCenter
        let n = slots.count
        for (index, slot) in slots.enumerated() {
            // 180° (слева) … 90° (сверху); один навык — по диагонали
            let degrees = n == 1 ? 135 : 180 - 90 * CGFloat(index) / CGFloat(n - 1)
            let angle = (leftHand ? 180 - degrees : degrees) * .pi / 180
            let button = AbilityButton(slot: slot, size: Layout.skillSize)
            button.position = CGPoint(x: center.x + cos(angle) * Layout.skillArcRadius,
                                      y: center.y + sin(angle) * Layout.skillArcRadius)
            addChild(button)
            abilityButtons.append(button)
        }
    }

    // MARK: Обновления

    /// coins — сколько показать в полосе монет (в 2.0.1 — весь банк игрока)
    func update(hp: Int, maxHP: Int, elapsed: TimeInterval, kills: Int, coins: Int) {
        let fraction = max(0, min(1, CGFloat(hp) / CGFloat(max(1, maxHP))))
        hpFill.size.width = Layout.hpFillWidth * fraction
        hpLabel.setText("\(max(0, hp))/\(maxHP)")
        coinsLabel.setText("\(coins)")
        for button in abilityButtons {
            button.refresh()
        }
    }

    private let taskNode = SKNode()
    private var infoDepth: CGFloat = 0
    private var taskText: String?
    private var taskRows = 1
    private let taskLabel = HUDNode.makeLabel(size: 12.5)
    private var taskIcon = "target"
    private let goalNode = SKNode()
    private let goalLabel = HUDNode.makeLabel(size: 10.5)
    private let comboNode = SKNode()
    private let comboLabel = HUDNode.makeLabel(size: 12)

    /// Ряды под счётчиком волны сверху вниз: полоса босса, задача волны, цель забега, серия убийств, иконки
    /// статусов. Скрытый ряд места не занимает. Иконки — последними: мигающие баффы не двигают текст.
    /// Зовётся только при смене видимости рядов (цель и серия обновляются каждый кадр)
    private func layoutInfoRows() {
        var y = Layout.waveCenterY + Layout.waveSize.height / 2
        if !bossBar.isHidden {
            bossBar.position.y = top(y + 23)  // имя босса — на 10 pt выше полосы
            y += 29
        }
        for node in [taskNode, goalNode, comboNode] where !node.isHidden && !isChoosing {
            // Вторая строка задачи (`setTask`) — ещё 13 pt
            let extra = node === taskNode ? CGFloat(taskRows - 1) * 13 : 0
            node.position.y = top(y + 12 + extra / 2)
            y += 19 + extra
        }
        statusRow.position.y = top(y + 13)
        infoDepth = y
    }

    /// Этаж мини-карты зачищен, герой выбирает ход: задача, цель забега и серия уступают место подписям ходов (`WorldSign`)
    var isChoosing = false {
        didSet {
            guard isChoosing != oldValue else { return }
            for node in [taskNode, goalNode, comboNode] { node.alpha = isChoosing ? 0 : 1 }
            layoutInfoRows()
        }
    }

    /// Окно второго шанса: его заголовок — на месте и этих строк, и значков состояний
    var isUnderTitle = false {
        didSet {
            guard isUnderTitle != oldValue else { return }
            isChoosing = isUnderTitle
            statusRow.alpha = isUnderTitle ? 0 : 1
        }
    }

    /// Докуда сверху по центру экрана заняли плашка волны, строки под ней и значки состояний, точек
    var topDepth: CGFloat { sceneSize.height / 2 - top(infoDepth + (statusRow.children.isEmpty ? 0 : 24)) }

    /// Докуда сверху занято над полосой экрана `span` (точек от середины по горизонтали). Под миникартой, рюкзаком, настройками
    /// и ячейками стволов — глубже; к ним спуск начинается за 40 pt, чтобы подпись в мире не прыгала
    func depth(over span: ClosedRange<CGFloat>) -> CGFloat {
        var depth = topDepth
        for plate in sidePlates + weaponSlots.map(\.back.frame) {
            let gap = max(0, plate.minX - span.upperBound, span.lowerBound - plate.maxX)
            depth = max(depth, topDepth + (sceneSize.height / 2 - plate.minY - topDepth) * max(0, 1 - gap / 40))
        }
        return depth
    }

    /// Задача волны: «Удержать колодец  0:18»; `urgent` — время или прочность на исходе; nil — скрыть
    func setTask(_ text: String?, icon: String? = nil, urgent: Bool = false) {
        if taskNode.isHidden != (text == nil) {
            taskNode.isHidden = text == nil
            layoutInfoRows()
        }
        guard let text else { return }
        if let icon, icon != taskIcon, let texture = UIIcon.texture(icon) {
            taskIcon = icon
            (taskNode.childNode(withName: "icon") as? SKSpriteNode)?.texture = texture
        }
        if taskText != text {
            taskText = text
            // Справа от строки — кнопка рюкзака: длинное название на узком экране сжимается, а не лезет под неё.
            // Мельче 9 pt не прочесть — тогда второй строкой
            taskLabel.numberOfLines = 1
            taskLabel.text = text
            taskLabel.fontSize = 12.5
            let room = 2 * (sceneSize.width / 2 - Layout.backpackFromRight - Layout.squareButton / 2 - taskNode.position.x) - 12 - 19
            taskLabel.fit(width: room, minScale: 0.72)
            var rows = 1
            if taskLabel.frame.width > room {
                let lines = ChoiceCard.wrap([text], font: Skin.boldFont, size: 10.5, width: room)
                rows = lines.count
                taskLabel.numberOfLines = 0
                taskLabel.fontSize = 10.5
                taskLabel.text = lines.joined(separator: "\n")
            }
            if let shadow = taskLabel.children.first as? SKLabelNode {
                (shadow.numberOfLines, shadow.fontSize, shadow.text) = (taskLabel.numberOfLines, taskLabel.fontSize, taskLabel.text)
            }
            Self.center(taskNode, taskLabel)
            if rows != taskRows {
                taskRows = rows
                layoutInfoRows()
            }
        }
        taskLabel.setColor(urgent ? SKColor(red: 1, green: 0.45, blue: 0.35, alpha: 1) : HUDNode.gold)
    }

    /// Цель забега: «Убить 3 элиты 1/3»; выполнена — зелёная; nil — скрыть
    func setGoal(_ text: String?, done: Bool) {
        if goalNode.isHidden != (text == nil) {
            goalNode.isHidden = text == nil
            layoutInfoRows()
        }
        guard let text else { return }
        if goalLabel.text != text {
            goalLabel.text = text
            (goalLabel.children.first as? SKLabelNode)?.text = text
            Self.center(goalNode, goalLabel)
        }
        goalLabel.setColor(done ? SKColor(red: 0.45, green: 1, blue: 0.5, alpha: 1) : Skin.ink(1))
    }

    /// Иконка + надпись по центру узла
    private static func center(_ node: SKNode, _ label: SKLabelNode) {
        let width = 19 + label.frame.width
        node.childNode(withName: "icon")?.position = CGPoint(x: -width / 2 + 7.5, y: 0)
        label.position = CGPoint(x: -width / 2 + 19, y: 0)
    }

    /// Серия убийств: видна с 5, «x23  ×1.2» — множитель монет (`CoinMath.comboMultiplier`)
    func setCombo(_ count: Int, multiplier: Double) {
        if comboNode.isHidden != (count < 5) {
            comboNode.isHidden = count < 5
            layoutInfoRows()
        }
        guard count >= 5 else { return }
        let text = multiplier > 1.001 ? String(format: "x%d  ×%.1f", count, multiplier) : "x\(count)"
        if comboLabel.text != text {
            comboLabel.text = text
            (comboLabel.children.first as? SKLabelNode)?.text = text
            Self.center(comboNode, comboLabel)
        }
    }

    /// «Wave N» и «Hostiles: убито/всего»
    func setWave(_ number: Int, killed: Int, total: Int) { setCounter(L("Wave %d", number), killed: killed, total: total) }

    /// `wave` — первая строка плашки: волна или этаж мини-карты
    func setCounter(_ wave: String, killed: Int, total: Int) {
        let hostiles = L("Hostiles: %d/%d", killed, total)
        guard waveLabel.text != wave || hostilesLabel.text != hostiles else { return }
        waveLabel.setText(wave)
        hostilesLabel.setText(hostiles)
        // Крупный текст шире плашки — ужать до неё
        guard MetaStore.textScale > 1 else { return }
        for (label, size) in [(waveLabel, 15), (hostilesLabel, 11.5)] as [(SKLabelNode, CGFloat)] {
            label.fontSize = size * MetaStore.textScale
            label.fit(width: Layout.waveSize.width - 14)
        }
    }

    /// В 2.0.1 полосы опыта нет — уровень показывает только экран выбора скилла
    func updateXP(level: Int, progress: CGFloat) {}

    /// В 2.0.1 значок патрона нарисован в самой полосе, иконки ствола нет
    func setWeapon(_ type: WeaponType) {}

    /// Патроны «18/18»; при перезарядке — «Reloading...» поверх оранжевой заливки прогресса
    /// (надпись белая: оранжевая, как в 2.0.1, на оранжевой заливке терялась)
    /// `endless` — оружие ближнего боя (топор не перезаряжают): «∞»
    func updateAmmo(_ ammo: Int, magazine: Int, reloading: Bool, progress: CGFloat = 0, endless: Bool = false) {
        if endless {
            setAmmoSize()
            ammoLabel.setText("∞")
            ammoLabel.setColor(Skin.ink(1))
            reloadFill.isHidden = true
            return
        }
        if reloading {
            if ammoLabel.text != L("Reloading...") {
                // Перевод длиннее английского — ужимается по заливке; патроны — снова родным кеглем
                ammoLabel.text = L("Reloading...")
                setAmmoSize()
                ammoLabel.fit(width: Layout.reloadWidth + 4)
            }
            ammoLabel.setColor(Skin.ink(1))
            reloadFill.isHidden = false
            reloadFill.size.width = Layout.reloadWidth * max(0, min(1, progress))
        } else {
            setAmmoSize()
            ammoLabel.setText("\(ammo)/\(magazine)")
            ammoLabel.setColor(ammo == 0 ? .red : Skin.ink(1))
            reloadFill.isHidden = true
        }
    }

    /// Кегль патронов без сжатия, которое оставила надпись перезарядки
    private func setAmmoSize() {
        let size = 12.5 * MetaStore.textScale
        if ammoLabel.fontSize != size { ammoLabel.fontSize = size }
    }

    /// Палец на значках баффов (с запасом: значки 20 pt)
    func isStatusRow(at point: CGPoint) -> Bool {
        guard !statusRow.children.isEmpty else { return false }
        let local = convert(point, from: parent ?? self)
        let halfWidth = CGFloat(statusRow.children.count) * 11 + 10
        return abs(local.x - statusRow.position.x) <= halfWidth && abs(local.y - statusRow.position.y) <= 20
    }

    /// Значок погоды или времени суток (`ui_icons`)
    struct FieldIcon {
        let name: String
        let texture: SKTexture
    }

    /// Ряд иконок под счётчиком волны: погода и время суток, статусы игрока (hd_-варианты), баффы.
    /// Перестраивается только при изменении состава — не каждый кадр.
    func updatePlayerStatuses(_ kinds: [StatusKind], extraBuffs: [String], expiring: Set<String> = [], field: [FieldIcon] = []) {
        let key = field.map(\.name).joined(separator: ",") + "|" + kinds.map(\.rawValue).joined(separator: ",") + "|" + extraBuffs.joined(separator: ",")
        // Мигание кончающихся баффов — без перестройки ряда
        for case let icon as SKSpriteNode in statusRow.children {
            let blinking = icon.action(forKey: "expiring") != nil
            let should = icon.name.map(expiring.contains) ?? false
            if should, !blinking {
                icon.run(.repeatForever(.sequence([.fadeAlpha(to: 0.25, duration: 0.18), .fadeAlpha(to: 1, duration: 0.18)])),
                         withKey: "expiring")
            } else if !should, blinking {
                icon.removeAction(forKey: "expiring")
                icon.alpha = 1
            }
        }
        guard key != lastStatusKey else { return }
        let previous = Set(statusRow.children.compactMap(\.name))
        lastStatusKey = key

        statusRow.removeAllChildren()
        let icons = field.map { ($0.name, $0.texture) }
            + (kinds.map(\.hudIconName) + extraBuffs).map { ($0, AssetStore.texture(.buffs, $0)) }
        let step: CGFloat = 22
        let startX = -CGFloat(icons.count - 1) * step / 2
        for (index, (name, texture)) in icons.enumerated() {
            let icon = SKSpriteNode(texture: texture)
            icon.size = CGSize(width: 20, height: 20)
            icon.position = CGPoint(x: startX + CGFloat(index) * step, y: 0)
            icon.name = name
            // Новая иконка выскакивает
            if !previous.contains(name) {
                icon.setScale(0.2)
                icon.run(.sequence([.scale(to: 1.35, duration: 0.12), .scale(to: 1, duration: 0.1)]))
            }
            statusRow.addChild(icon)
        }
    }

    // MARK: Босс

    func showBoss(name: String) {
        bossNameLabel.text = name
        bossFill.size.width = bossBarWidth
        bossBar.isHidden = false
        layoutInfoRows()
    }

    func updateBoss(fraction: CGFloat) {
        bossFill.size.width = bossBarWidth * max(0, min(1, fraction))
    }

    func hideBoss() {
        bossBar.isHidden = true
        layoutInfoRows()
    }

    // MARK: Тосты

    /// Всплывающее уведомление о подборе (иконка + текст) внизу по центру
    /// Видимые тосты — чтобы новые вставали выше уже показанных
    private var toasts: [SKNode] = []

    func showToast(iconCategory: AssetCategory, iconName: String, text: String) {
        showToast(texture: AssetStore.texture(iconCategory, iconName), text: text)
    }

    /// `seconds` — сколько висит: длинное пояснение читается дольше
    func showToast(texture: SKTexture?, text: String, seconds: TimeInterval = 1.6) {
        let toast = SKNode()
        toast.zPosition = 10

        let label = SKLabelNode(fontNamed: Skin.boldFont)
        label.fontSize = 12 * MetaStore.textScale
        label.fontColor = Skin.ink(1)
        label.verticalAlignmentMode = .center
        label.horizontalAlignmentMode = .left
        label.text = text
        // Длинный тост (навык класса по-немецки) — не шире экрана
        label.fit(width: sceneSize.width - 90)

        // Без значка места под него нет: текст по центру
        let width = label.frame.width + (texture == nil ? 28 : 46)
        let back = SKShapeNode(rectOf: CGSize(width: width, height: 32), cornerRadius: 6)
        back.fillColor = Skin.ink(0.08, alpha: 0.8)
        back.strokeColor = Skin.ink(1, alpha: 0.2)
        toast.addChild(back)

        if let texture {
            let icon = SKSpriteNode(texture: texture, size: CGSize(width: 24, height: 24))
            icon.position = CGPoint(x: -width / 2 + 20, y: 0)
            toast.addChild(icon)
        }
        label.position = CGPoint(x: -width / 2 + (texture == nil ? 14 : 38), y: 0)
        toast.addChild(label)

        // Несколько тостов сразу (лут босса — 2–4 вещи) встают столбиком, а не друг на друга
        toasts.removeAll { $0.parent == nil }
        toast.position = CGPoint(x: 0, y: -sceneSize.height / 2 + insets.bottom + 40 + CGFloat(toasts.count) * 38)
        toasts.append(toast)
        addChild(toast)
        toast.run(.sequence([
            .wait(forDuration: seconds),
            .group([.fadeOut(withDuration: 0.4), .moveBy(x: 0, y: 24, duration: 0.4)]),
            .removeFromParent(),
        ]))
    }

    private static func makeLabel(size: CGFloat, bold: Bool = true) -> SKLabelNode {
        let label = SKLabelNode(fontNamed: Skin.font(bold: bold))
        label.fontSize = size * MetaStore.textScale
        label.fontColor = Skin.ink(1)
        label.verticalAlignmentMode = .center
        return label
    }
}

/// Подпись кнопки геймпада или клавиши: светлая плашка с тёмными буквами, как колпачок клавиши
enum KeyHint {
    static func make(_ text: String, at point: CGPoint, size: CGFloat = 10) -> SKNode {
        let label = SKLabelNode(fontNamed: Skin.boldFont)
        label.text = text
        label.fontSize = size
        label.fontColor = SKColor(white: 0.08, alpha: 1)
        label.verticalAlignmentMode = .center
        label.zPosition = 1
        let cap = SKShapeNode(rectOf: CGSize(width: max(size + 8, label.frame.width + 9), height: size + 7), cornerRadius: 4)
        cap.fillColor = SKColor(white: 0.93, alpha: 0.95)
        cap.strokeColor = SKColor(white: 0.08, alpha: 0.8)
        cap.lineWidth = 1
        cap.position = point
        cap.zPosition = 8
        cap.addChild(label)
        return cap
    }
}

/// Кнопка навыка: круглая рамка skill_bg, иконка, затемнение-кулдаун с секундами
/// и жёлтый счётчик «xN» снизу справа (в 2.0.1 навыки расходные).
final class AbilityButton: SKNode {
    let slot: AbilitySlot
    private let overlay: SKShapeNode
    private let countdown: SKLabelNode
    private let countLabel: SKLabelNode
    private let buttonRadius: CGFloat

    init(slot: AbilitySlot, size: CGFloat = 52.5) {
        self.slot = slot
        buttonRadius = size / 2
        overlay = SKShapeNode(circleOfRadius: size * 0.4)
        countdown = SKLabelNode(fontNamed: Skin.boldFont)
        countLabel = SKLabelNode(fontNamed: Skin.boldFont)

        super.init()

        let back = SKSpriteNode(texture: AssetStore.texture(.hud, "skill_bg"), size: CGSize(width: size, height: size))
        addChild(back)

        let icon = SKSpriteNode(texture: AssetStore.texture(.abilities, slot.type.rawValue))
        icon.size = CGSize(width: size * 0.65, height: size * 0.65)
        icon.zPosition = 1
        addChild(icon)

        overlay.fillColor = Skin.ink(0, alpha: 0.6)
        overlay.strokeColor = .clear
        overlay.isHidden = true
        overlay.zPosition = 2
        addChild(overlay)

        countdown.fontSize = 16 * MetaStore.textScale
        countdown.fontColor = Skin.ink(1)
        countdown.verticalAlignmentMode = .center
        countdown.isHidden = true
        countdown.zPosition = 3
        addChild(countdown)

        // «x3» — смещение снято со скриншота: (+21.3, −20.5) pt от центра
        countLabel.fontSize = 12 * MetaStore.textScale
        countLabel.fontColor = SKColor(red: 1, green: 0.86, blue: 0, alpha: 1)
        countLabel.verticalAlignmentMode = .center
        countLabel.position = CGPoint(x: size * 0.406, y: -size * 0.39)
        countLabel.zPosition = 3
        countLabel.isHidden = true
        addChild(countLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var keyHint: SKNode?
    /// Кнопка геймпада или клавиша — слева сверху; nil — играют пальцем
    func setHint(_ text: String?) {
        keyHint?.removeFromParent()
        keyHint = text.map { KeyHint.make($0, at: CGPoint(x: -buttonRadius * 0.78, y: buttonRadius * 0.78)) }
        keyHint.map(addChild)
    }

    /// Счётчик «xN» расходного навыка; nil — скрыть
    func setCount(_ count: Int?) {
        countLabel.isHidden = count == nil
        if let count { countLabel.text = "x\(count)" }
    }

    func refresh() {
        let onCooldown = !slot.isReady
        overlay.isHidden = !onCooldown
        countdown.isHidden = !onCooldown
        if onCooldown {
            countdown.setText("\(Int(ceil(slot.cooldownRemaining)))")
        }
    }

    /// Попадание тапа (точка в координатах HUD)
    func isTapInside(_ point: CGPoint) -> Bool {
        let local = CGPoint(x: point.x - position.x, y: point.y - position.y)
        return local.x * local.x + local.y * local.y <= buttonRadius * buttonRadius * 1.4
    }
}

/// Миникарта 2.0.1: тёмный квадрат слева сверху, игрок — голубая точка в
/// центре, враги — красные точки, босс — крупная. Обновляется ~10 раз в секунду.
final class MinimapNode: SKNode {
    /// Сколько мировых единиц помещается от центра до края карты
    var worldRadius: CGFloat = 1400

    private let mapSize: CGSize
    private let dotsLayer = SKNode()
    private var pool: [SKShapeNode] = []
    private var bossPool: [SKShapeNode] = []
    private var markPool: [SKShapeNode] = []
    private var lastUpdate: TimeInterval = 0

    init(size: CGSize) {
        mapSize = size
        super.init()
        let back = SKShapeNode(rectOf: size, cornerRadius: 5)
        back.fillColor = Skin.ink(0, alpha: 0.55)
        back.strokeColor = Skin.ink(1, alpha: 0.14)
        back.lineWidth = 1
        addChild(back)
        addChild(dotsLayer)
        let player = SKShapeNode(circleOfRadius: 2.4)
        player.fillColor = SKColor(red: 0.1, green: 0.85, blue: 1, alpha: 1)
        player.strokeColor = .clear
        player.zPosition = 2
        addChild(player)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(time: TimeInterval, center: CGPoint, enemies: [CGPoint], bosses: [CGPoint], marks: [CGPoint] = []) {
        guard time - lastUpdate > 0.1 else { return }
        lastUpdate = time
        let scale = (mapSize.width / 2) / worldRadius
        let halfW = mapSize.width / 2 - 2, halfH = mapSize.height / 2 - 2

        func place(_ points: [CGPoint], in pool: inout [SKShapeNode], radius: CGFloat, color: SKColor) {
            var used = 0
            for point in points {
                let x = (point.x - center.x) * scale, y = (point.y - center.y) * scale
                guard abs(x) <= halfW, abs(y) <= halfH else { continue }
                if used == pool.count {
                    let dot = SKShapeNode(circleOfRadius: radius)
                    dot.fillColor = color
                    dot.strokeColor = .clear
                    dotsLayer.addChild(dot)
                    pool.append(dot)
                }
                pool[used].position = CGPoint(x: x, y: y)
                pool[used].isHidden = false
                used += 1
            }
            for index in used..<pool.count { pool[index].isHidden = true }
        }
        place(enemies, in: &pool, radius: 1.3, color: SKColor(red: 0.85, green: 0.15, blue: 0.15, alpha: 1))
        place(bosses, in: &bossPool, radius: 3, color: SKColor(red: 1, green: 0.3, blue: 0.1, alpha: 1))
        place(marks, in: &markPool, radius: 2.6, color: SKColor(red: 1, green: 0.85, blue: 0.2, alpha: 1))
    }
}

/// Кнопка рывка: рамка навыков 2.0.1 (`hud/skill_bg`), иконка бегущего во всю яркость,
/// подпись DASH и голубое кольцо. На перезарядке — затемнение, секунды и кольцо,
/// которое дорастает до полного круга. Тап ловит сама и зовёт onDash.
final class DashButton: SKNode {
    var onDash: (() -> Void)?
    private let radius: CGFloat
    private let overlay: SKShapeNode
    private let ring = SKShapeNode()
    private let label = SKLabelNode(fontNamed: Skin.boldFont)
    private var shownProgress: CGFloat = -1
    private static let cyan = SKColor(red: 0.35, green: 0.85, blue: 1, alpha: 1)

    init(radius: CGFloat) {
        self.radius = radius
        overlay = SKShapeNode(circleOfRadius: radius * 0.8)
        super.init()
        isUserInteractionEnabled = true

        let glow = SKShapeNode(circleOfRadius: radius * 0.78)
        glow.fillColor = SKColor(red: 0.1, green: 0.45, blue: 0.6, alpha: 0.55)
        glow.strokeColor = .clear
        addChild(glow)

        let back = SKSpriteNode(texture: AssetStore.texture(.hud, "skill_bg"), size: CGSize(width: radius * 2, height: radius * 2))
        back.zPosition = 1
        addChild(back)

        let icon = SKSpriteNode(texture: AssetStore.texture(.abilities, "dash"))
        icon.size = CGSize(width: radius * 1.25, height: radius * 1.25)
        icon.position = CGPoint(x: 0, y: radius * 0.08)
        icon.zPosition = 2
        addChild(icon)

        let caption = SKLabelNode(fontNamed: Skin.boldFont)
        caption.text = L("DASH")
        caption.fontSize = 9 * MetaStore.textScale
        caption.fontColor = Self.cyan
        caption.verticalAlignmentMode = .center
        caption.position = CGPoint(x: 0, y: -radius * 0.58)
        caption.zPosition = 3
        addChild(caption)

        ring.strokeColor = Self.cyan
        ring.lineWidth = 3
        ring.lineCap = .round
        ring.zPosition = 4
        addChild(ring)

        overlay.fillColor = Skin.ink(0, alpha: 0.55)
        overlay.strokeColor = .clear
        overlay.zPosition = 5
        overlay.isHidden = true
        addChild(overlay)

        label.fontSize = 16
        label.verticalAlignmentMode = .center
        label.zPosition = 6
        label.isHidden = true
        addChild(label)

        setCooldown(remaining: 0, total: 1)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var keyHint: SKNode?
    /// Кнопка геймпада или клавиша — слева сверху; nil — играют пальцем
    func setHint(_ text: String?) {
        keyHint?.removeFromParent()
        keyHint = text.map { KeyHint.make($0, at: CGPoint(x: -radius * 0.78, y: radius * 0.78)) }
        keyHint.map(addChild)
    }

    func setCooldown(remaining: TimeInterval, total: TimeInterval) {
        let on = remaining > 0
        overlay.isHidden = !on
        label.isHidden = !on
        if on { label.setText(String(format: remaining < 1 ? "%.1f" : "%.0f", remaining)) }
        // Кольцо: доля готовности, шаг 2% — путь не пересобирается каждый кадр
        let progress = on ? (1 - CGFloat(remaining / max(total, 0.01))) : 1
        let stepped = (progress * 50).rounded() / 50
        guard stepped != shownProgress else { return }
        shownProgress = stepped
        let path = CGMutablePath()
        path.addArc(center: .zero, radius: radius * 0.9, startAngle: .pi / 2,
                    endAngle: .pi / 2 - stepped * 2 * .pi, clockwise: true)
        ring.path = path
        ring.alpha = on ? 0.6 : 1
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        run(.sequence([.scale(to: 0.92, duration: 0.05), .scale(to: 1, duration: 0.08)]))
        onDash?()
    }
}


/// HUD обновляется каждый кадр: текст и цвет меняем, только если они другие —
/// новая строка в SKLabelNode заново растеризует надпись
extension SKLabelNode {
    func setText(_ value: String) {
        if text != value { text = value }
    }

    func setColor(_ value: SKColor) {
        if fontColor != value { fontColor = value }
    }
}
