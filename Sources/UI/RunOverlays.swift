import SpriteKit

// Оверлеи забега 2.0.1: смерть, победа над боссом, выбор класса, подтверждение,
// настройки и отладочное меню. Скриншотов этих экранов нет — стиль взят с паузы
// (затемнение 70%, Menlo-Bold, кнопки button_bg), тексты — из бинарника 2.0.1
// там, где они сохранились (strings-by-screen.md §2.9–2.12).

/// Общая основа: затемнение на весь экран, заголовок и строки по центру.
/// В портрете iPad окно увеличено (`ScreenLayout.dialogScale`): `sceneSize` — размер
/// экрана в координатах окна, `top` — верх полосы высотой с экран iPhone по центру.
class DialogOverlay: SKNode, FocusLayer {
    let sceneSize: CGSize
    var top: CGFloat { ScreenLayout.frameHeight(sceneSize) / 2 }

    init(sceneSize: CGSize, dim: CGFloat = 0.75) {
        let scale = ScreenLayout.dialogScale(sceneSize)
        self.sceneSize = ScreenLayout.virtualSize(sceneSize, scale: scale)
        super.init()
        setScale(scale)
        isUserInteractionEnabled = true
        addChild(SKSpriteNode(color: Skin.ink(0, alpha: dim), size: self.sceneSize))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @discardableResult
    func addLabel(_ text: String, y: CGFloat, size: CGFloat, bold: Bool = false,
                  color: SKColor = Skin.ink(1)) -> SKLabelNode {
        let label = SKLabelNode(fontNamed: Skin.font(bold: bold))
        label.text = text
        // Заголовки и так крупные — растут строки под ними
        label.fontSize = size < 20 ? size * MetaStore.textScale : size
        label.fontColor = color
        label.verticalAlignmentMode = .center
        label.position = CGPoint(x: 0, y: y)
        label.zPosition = 1
        label.fit(width: sceneSize.width - 60)
        addChild(label)
        return label
    }

    /// Абзац по словам: крупный текст — только если влезает в те же `maxLines` строк, лишнее не обрезается молча
    func addParagraph(_ text: String, y: CGFloat, size: CGFloat, step: CGFloat, width: CGFloat, maxLines: Int, color: SKColor) {
        var size = size * MetaStore.textScale
        var lines = ChoiceCard.wrap([text], font: Skin.font, size: size, width: width)
        while lines.count > maxLines, size > 9 {
            size -= 0.5
            lines = ChoiceCard.wrap([text], font: Skin.font, size: size, width: width)
        }
        let step = max(step, size * 1.25)
        for (i, line) in lines.prefix(maxLines).enumerated() {
            addLabel(line, y: y - CGFloat(i) * step, size: size / MetaStore.textScale, color: color)
        }
    }

    @discardableResult
    func addButton(_ title: String, at point: CGPoint, size: CGSize = CGSize(width: 240, height: 52),
                   tint: SKColor? = nil, role: GameButton.Role = .normal, action: @escaping () -> Void) -> GameButton {
        let button = GameButton(title: title, size: size, tint: tint, fontSize: 14)
        button.role = role
        button.position = point
        button.zPosition = 2
        button.onTap = action
        addChild(button)
        return button
    }

    // MARK: Появление

    /// Что поднимается на место по очереди, когда окно всплыло само посреди боя (карточки, кнопки выбора);
    /// nil — окно открыл игрок, оно появляется сразу
    var entrance: [SKNode]? { nil }
    private var shield: SKNode?
    /// Окно ещё появляется: ни касания, ни кнопки геймпада не считаются
    var isEntering: Bool { shield?.parent != nil }

    private static let rise: TimeInterval = 0.4, riseStep: TimeInterval = 0.14, riseHeight: CGFloat = 28
    /// Не меньше стольких секунд окно закрыто от нажатий: пальцы ещё в бою и жмут вслепую
    static let blindTime: TimeInterval = 0.75
    /// Окно вслед за другим окном: игрок уже выбирает, ждать нечего — но второе касание быстрого двойного не должно выбрать невиденное
    static let secondLook: TimeInterval = 0.35

    /// Плавное появление: окно проявляется, `nodes` поднимаются на свои места одна за другой. До конца касания забирает щит —
    /// и те, что начались до конца, а палец отпущен после. `quick` — окно вслед за другим
    func enter(_ nodes: [SKNode], quick: Bool = false) {
        shield?.removeFromParent()
        let rise = quick ? 0.2 : Self.rise, start = quick ? 0 : 0.1
        // Больше трёх — чаще: окно открывается за одно и то же время
        let step = (quick ? 0.05 : Self.riseStep) * min(1, 2 / Double(max(1, nodes.count - 1)))
        for (index, node) in nodes.enumerated() {
            let home = node.position, visible = node.alpha
            if !UIAccessibility.isReduceMotionEnabled { node.position.y -= Self.riseHeight }
            node.alpha = 0
            let up = SKAction.move(to: home, duration: rise), show = SKAction.fadeAlpha(to: visible, duration: rise)
            up.timingMode = .easeOut
            node.run(.sequence([.wait(forDuration: start + step * Double(index)), .group([up, show])]), withKey: "enter")
        }
        // Не с нуля: невидимое окно касаний не ловит, и первые из них ушли бы в бой
        alpha = 0.05
        run(.fadeAlpha(to: 1, duration: 0.2), withKey: "enter")
        let shield = TouchShield(color: .clear, size: sceneSize)
        shield.isUserInteractionEnabled = true
        shield.zPosition = 100
        addChild(shield)
        self.shield = shield
        let last = start + step * Double(max(0, nodes.count - 1)) + rise
        shield.run(.sequence([.wait(forDuration: max(last, quick ? Self.secondLook : Self.blindTime)), .removeFromParent()]))
    }

    /// Прозрачный, поверх всего окна; забирает касания и ничего с ними не делает
    private final class TouchShield: SKSpriteNode {
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
    }

    static let green = Skin.color("dialog.green", SKColor(red: 0.45, green: 0.85, blue: 0.65, alpha: 1))
    static let blue = Skin.color("dialog.blue", SKColor(red: 0.55, green: 0.6, blue: 1, alpha: 1))
    static let red = Skin.color("dialog.red", SKColor(red: 1, green: 0.45, blue: 0.4, alpha: 1))
    static let gold = Skin.color("dialog.gold", SKColor(red: 1, green: 0.84, blue: 0.3, alpha: 1))
}

/// Смерть: «YOU DIED» / «Survived until Wave N» (TS-предок), итоги забега.
final class GameOverOverlay: DialogOverlay {
    var onArmory: (() -> Void)?
    var onMenu: (() -> Void)?
    /// Заново с волны, на которой погиб (в задании дня — задание с начала, `retryTitle`)
    var onRetry: (() -> Void)?
    /// Видео за награду (`Ads`): продолжить с того же места / удвоить монеты забега
    var onRevive: (() -> Void)?
    var onDoubleCoins: (() -> Void)?

    private var coinsLabel: SKLabelNode!
    private var retryTitle = ""
    private var retryButton: GameButton!
    private var armoryButton: GameButton!
    private var menuButton: GameButton!
    private(set) var reviveButton: GameButton?
    private(set) var doubleButton: GameButton?
    /// С причиной гибели кнопки чуть выше: под ними — совет
    private let hasTip: Bool
    private var firstRow: CGFloat { top - (hasTip ? 229 : 245) }
    private var secondRow: CGFloat { firstRow - 75 }

    /// `death` — кто добил, кто нанёс больше всего и совет (`DamageLog`); нет — экран как раньше. `summary` — итог вместо
    /// «Дожил до волны N» (забег недели). `bottomInset` — безопасный отступ снизу
    init(sceneSize: CGSize, wave: Int, coins: Int, kills: Int, retryTitle: String? = nil, death: DeathReport? = nil,
         summary: String? = nil, bottomInset: CGFloat = 0) {
        hasTip = death != nil
        super.init(sceneSize: sceneSize, dim: 0.8)
        // С причиной гибели заголовок и итоги — выше и теснее: под ними ещё две строки
        let compact = death != nil
        addLabel(L("YOU DIED"), y: top - (compact ? 54 : 90), size: compact ? 40 : 46, bold: true, color: DialogOverlay.red)
        addLabel(summary ?? L("Survived until Wave %d", wave), y: top - (compact ? 94 : 145), size: compact ? 16 : 17, bold: true)
        coinsLabel = addLabel(L("+%d coins   |   %d kills", coins, kills), y: top - (compact ? 117 : 175), size: 13, color: DialogOverlay.gold)
        if let death {
            addCause(death)
            addTip(death.tip, bottomInset: bottomInset / yScale)
        }
        self.retryTitle = retryTitle ?? L("RETRY WAVE %d", wave)
        retryButton = addButton(self.retryTitle, at: CGPoint(x: 0, y: firstRow),
                                size: CGSize(width: 300, height: 56), tint: DialogOverlay.green, role: .main) { [weak self] in self?.onRetry?() }
        armoryButton = addButton(L("GO TO ARMORY"), at: CGPoint(x: -148, y: secondRow), size: CGSize(width: 276, height: 56),
                                 tint: DialogOverlay.blue) { [weak self] in self?.onArmory?() }
        menuButton = addButton(L("MAIN MENU"), at: CGPoint(x: 148, y: secondRow), size: CGSize(width: 276, height: 56)) { [weak self] in
            self?.onMenu?()
        }
    }

    /// Кто добил и кто нанёс больше всего за последние секунды
    private func addCause(_ death: DeathReport) {
        var y = top - 145
        if let line = death.killerLine {
            addLabel(line, y: y, size: 14, bold: true, color: DialogOverlay.red).name = "deathCause"
            y -= 21
        }
        if let line = death.topLine {
            addLabel(line, y: y, size: 11, color: Skin.ink(0.8, alpha: 1)).name = "deathCause"
        }
    }

    /// Что с этим делать — у нижнего края экрана, как совет на загрузке. Длинный — в две строки; не помещается под
    /// кнопками — мельче
    private func addTip(_ tip: String, bottomInset: CGFloat) {
        let bottom = -sceneSize.height / 2 + bottomInset + 6
        let room = secondRow - 28 - 6 - bottom
        let width = min(572, sceneSize.width - 60)
        var size = 12 * MetaStore.textScale
        var lines = ChoiceCard.wrap([tip], size: size, width: width)
        while size > 9, lines.count > 2 || CGFloat(lines.count) * size * 1.3 > room {
            size -= 0.5
            lines = ChoiceCard.wrap([tip], size: size, width: width)
        }
        for (i, line) in lines.enumerated() {
            let y = bottom + (CGFloat(lines.count - 1 - i) + 0.5) * size * 1.3
            addLabel(line, y: y, size: size / MetaStore.textScale, color: DialogOverlay.green).name = "deathTip"
        }
    }

    /// Кнопки видео за награду — только когда ролик загружен и правила разрешают. Без новых рядов (на iPhone SE
    /// места нет): «второй шанс» встаёт рядом с «Заново», «×2 монеты» — третьей в нижний ряд
    func setAdOffers(revive: Bool, doubleCoins: Bool) {
        guard revive != (reviveButton != nil) || doubleCoins != (doubleButton != nil) else { return }
        reviveButton?.removeFromParent(); reviveButton = nil
        doubleButton?.removeFromParent(); doubleButton = nil
        // Ряды — по общим краям (±286) и с одним зазором 20: две кнопки по 276 или три по 177
        if revive {
            retryButton.removeFromParent()
            retryButton = addButton(retryTitle, at: CGPoint(x: -148, y: firstRow), size: CGSize(width: 276, height: 56),
                                    tint: DialogOverlay.green, role: .main) { [weak self] in self?.onRetry?() }
            reviveButton = addButton(L("AD: SECOND CHANCE"), at: CGPoint(x: 148, y: firstRow), size: CGSize(width: 276, height: 56),
                                     tint: DialogOverlay.gold) { [weak self] in self?.onRevive?() }
            Ads.offered(.revive)
        } else {
            retryButton.removeFromParent()
            retryButton = addButton(retryTitle, at: CGPoint(x: 0, y: firstRow), size: CGSize(width: 300, height: 56),
                                    tint: DialogOverlay.green, role: .main) { [weak self] in self?.onRetry?() }
        }
        // Нижний ряд: две широкие кнопки или три узкие
        let rowY = secondRow
        let width: CGFloat = doubleCoins ? 177 : 276
        let xs: [CGFloat] = doubleCoins ? [-197, 0, 197] : [-148, 148]
        armoryButton.removeFromParent()
        menuButton.removeFromParent()
        armoryButton = addButton(L("GO TO ARMORY"), at: CGPoint(x: xs[0], y: rowY), size: CGSize(width: width, height: 56),
                                 tint: DialogOverlay.blue) { [weak self] in self?.onArmory?() }
        menuButton = addButton(L("MAIN MENU"), at: CGPoint(x: xs[1], y: rowY), size: CGSize(width: width, height: 56)) { [weak self] in
            self?.onMenu?()
        }
        if doubleCoins {
            doubleButton = addButton(L("AD: ×2 COINS"), at: CGPoint(x: xs[2], y: rowY), size: CGSize(width: width, height: 56),
                                     tint: DialogOverlay.gold) { [weak self] in self?.onDoubleCoins?() }
            Ads.offered(.doubleCoins)
        }
    }

    /// Монеты после удвоения
    func showCoins(_ coins: Int, kills: Int) {
        coinsLabel.text = L("+%d coins   |   %d kills", coins, kills)
        setAdOffers(revive: reviveButton != nil, doubleCoins: false)
    }
}

/// Второй шанс после видео: бой стоит, пока игрок не нажмёт сам. Затемнение слабее обычного, а середина экрана свободна:
/// видно героя и кто вокруг него
final class SecondChanceOverlay: DialogOverlay {
    var onContinue: (() -> Void)?

    /// `shield` — сколько секунд неуязвимости начнётся с нажатия
    init(sceneSize: CGSize, shield: TimeInterval) {
        super.init(sceneSize: sceneSize, dim: 0.65)
        addLabel(L("SECOND CHANCE!"), y: top - 58, size: 36, bold: true, color: DialogOverlay.gold)
        addLabel(L("No rush: the fight is paused"), y: top - 94, size: 15, bold: true)
        if shield >= 1 { addLabel(L("You are invulnerable for the first %d s", Int(shield)), y: top - 121, size: 15, color: DialogOverlay.green) }
        addButton(L("CONTINUE"), at: CGPoint(x: 0, y: -top + 66), size: CGSize(width: 300, height: 56), tint: DialogOverlay.green, role: .main) { [weak self] in
            self?.onContinue?()
        }
    }
}

/// Победа над боссом (`BossVictoryOverlay`: onArmory / onContinue).
final class BossVictoryOverlay: DialogOverlay {
    var onArmory: (() -> Void)?
    var onContinue: (() -> Void)?
    override var entrance: [SKNode]? { children.filter { $0 is GameButton } }

    init(sceneSize: CGSize, bossName: String, reward: Int) {
        super.init(sceneSize: sceneSize, dim: 0.72)
        addLabel(L("BOSS DEFEATED!"), y: top - 80, size: 38, bold: true, color: DialogOverlay.gold)
        addLabel(L("%@  +%d coins", bossName, reward), y: top - 122, size: 14, color: Skin.ink(0.85, alpha: 1))
        addLabel(L("Return to the Armory to resupply,"), y: top - 160, size: 15)
        addLabel(L("or continue fighting?"), y: top - 182, size: 15)
        addButton(L("ARMORY"), at: CGPoint(x: -150, y: top - 260), tint: DialogOverlay.blue) { [weak self] in
            self?.onArmory?()
        }
        addButton(L("CONTINUE"), at: CGPoint(x: 150, y: top - 260), tint: DialogOverlay.green, role: .main) { [weak self] in
            self?.onContinue?()
        }
    }
}

/// Подтверждение (NEW GAME: «All progress will be reset»). `icons` — ряд значков под текстом
/// (что пропадёт: усиления забега перед «Волной заново»), число — сколько раз взято
final class ConfirmOverlay: DialogOverlay {
    var onConfirm: (() -> Void)?
    var onCancel: (() -> Void)?
    static let iconSize: CGFloat = 28
    static let iconStep: CGFloat = 36
    static let iconsY: CGFloat = -5

    init(sceneSize: CGSize, title: String, message: String, confirmTitle: String = L("CONFIRM"),
         icons: [(name: String, count: Int)] = []) {
        super.init(sceneSize: sceneSize, dim: 0.75)
        addLabel(title, y: 70, size: 30, bold: true)
        addLabel(message, y: 25, size: 15, color: Skin.ink(0.85, alpha: 1))
        // Усилений бывает много (выбор между волнами) — ряд ужимается в экран
        let step = min(Self.iconStep, (self.sceneSize.width - 60) / CGFloat(max(1, icons.count)))
        let iconSize = min(Self.iconSize, step - 2)
        if !icons.isEmpty {
            // В забеге под центром окна всегда герой — без подложки значки сливаются с ним
            let plate = SKSpriteNode(color: Skin.ink(0, alpha: 0.85),
                                     size: CGSize(width: CGFloat(icons.count) * step + 12, height: Self.iconSize + 12))
            plate.position = CGPoint(x: 0, y: Self.iconsY)
            plate.zPosition = 0.5
            addChild(plate)
        }
        for (index, icon) in icons.enumerated() {
            guard let sprite = UIIcon.sprite(icon.name, size: iconSize) else { continue }
            sprite.position = CGPoint(x: (CGFloat(index) - CGFloat(icons.count - 1) / 2) * step, y: Self.iconsY)
            sprite.zPosition = 1
            sprite.name = "confirmIcon"
            addChild(sprite)
            guard icon.count > 1 else { continue }
            let badge = SKLabelNode(fontNamed: Skin.boldFont)
            badge.text = "×\(icon.count)"
            badge.fontSize = 10
            badge.fontColor = DialogOverlay.gold
            badge.horizontalAlignmentMode = .right
            badge.verticalAlignmentMode = .bottom
            badge.position = CGPoint(x: iconSize / 2 + 3, y: -iconSize / 2 - 2)
            badge.zPosition = 1
            sprite.addChild(badge)
        }
        addButton(L("CANCEL"), at: CGPoint(x: -140, y: -60), role: .back) { [weak self] in self?.onCancel?() }
        addButton(confirmTitle, at: CGPoint(x: 140, y: -60), tint: DialogOverlay.red) { [weak self] in
            self?.onConfirm?()
        }
    }
}

/// Карточка выбора в рамке `checkbox_container` — класс (`ClassChoiceOverlay`) и усиление
/// (`PerkChoiceOverlay`): иконка, название, описание, строка снизу. Края рамки толстые — около
/// 22% карточки с каждой стороны, поэтому всё кладётся во внутреннюю панель (`contentRect`).
/// Ряд карточек верстается вместе: один кегль описания и одно место под название и описание, чтобы
/// они стояли на одной высоте. Описание сначала чуть ужимается, потом переносится по словам и только
/// потом уменьшается дальше; длинное название переносится на вторую строку (узкие карточки iPad в
/// портрете, русский); иконка занимает то, что осталось над названием.
enum ChoiceCard {
    struct Content {
        let icon: SKSpriteNode?
        let title: String
        /// Строки описания; не влезающие в ширину переносятся по словам
        let lines: [String]
        var footer: String?
        /// Последняя, золотая строка описания: «+ X = Y» — усиление закроет сочетание
        var hint: String?
        /// Цвет названия, строки снизу и рамки (редкость усиления); nil — обычные
        var accent: SKColor?

        fileprivate var allLines: [String] { lines + (hint.map { [$0] } ?? []) }
    }

    static let titleFont = Skin.boldFont
    static let textFont = Skin.font
    static let titleSize: CGFloat = 15
    /// Кегль названия, перенесённого на две строки
    static let wrappedTitleSize: CGFloat = 12
    static let footerSize: CGFloat = 9
    private static let footerHeight: CGFloat = 13
    private static let gap: CGFloat = 4
    private static let minTextSize: CGFloat = 6.5

    /// Размер карточки для ряда из трёх (три карточки с зазорами по 18 pt — не шире 94% экрана)
    static func size(_ sceneSize: CGSize) -> CGSize {
        CGSize(width: min(250, sceneSize.width * 0.3), height: min(270, sceneSize.height * 0.66))
    }

    /// Внутренняя панель рамки (центр карточки — 0,0). Замер по текстуре 245×250:
    /// светлая панель — x 54…190, y 55…190; отступ 3 pt по краям, чтобы буквы не касались тёмной линии
    static func contentRect(_ size: CGSize) -> CGRect {
        let left = -size.width / 2 + size.width * 0.225 + 3
        let bottom = -size.height / 2 + size.height * 0.24 + 2
        let top = size.height / 2 - size.height * 0.22 - 2
        return CGRect(x: left, y: bottom, width: -2 * left, height: top - bottom)
    }

    /// Рамка выбора без пальца — по видимому краю карточки: у картинки рамки прозрачные поля
    static func focusRect(_ card: SKNode, _ size: CGSize) -> CGRect {
        CGRect(x: card.position.x - size.width * 0.46, y: card.position.y - size.height * 0.46, width: size.width * 0.92, height: size.height * 0.92)
    }

    static func textWidth(_ text: String, font: String, size: CGFloat) -> CGFloat {
        let probe = SKLabelNode(fontNamed: font)
        probe.fontSize = size
        probe.text = text
        return probe.frame.width
    }

    /// Строки описания под ширину: каждая строка `lines` — свой абзац, длинный переносится по словам.
    /// Слово шире ширины остаётся целым (его ужмёт `fit`)
    static func wrap(_ lines: [String], font: String = textFont, size: CGFloat, width: CGFloat) -> [String] {
        let probe = SKLabelNode(fontNamed: font)
        probe.fontSize = size
        func fits(_ text: String) -> Bool {
            probe.text = text
            return probe.frame.width <= width
        }
        var result: [String] = []
        for line in lines {
            var current = ""
            for word in line.split(separator: " ") {
                let candidate = current.isEmpty ? String(word) : current + " " + word
                if current.isEmpty || fits(candidate) {
                    current = candidate
                } else {
                    result.append(current)
                    current = String(word)
                }
            }
            if !current.isEmpty { result.append(current) }
        }
        return result
    }

    private static func lineHeight(_ size: CGFloat) -> CGFloat { (size * 1.45).rounded(.up) }
    private static func titleLineHeight(_ size: CGFloat) -> CGFloat { (size * 1.25).rounded(.up) }

    /// Название одной строкой, если влезает хотя бы в 75% кегля, иначе — по словам кеглем 12
    static func titleLayout(_ title: String, width: CGFloat) -> (size: CGFloat, lines: [String]) {
        if textWidth(title, font: titleFont, size: titleSize * 0.75) <= width { return (titleSize, [title]) }
        return (wrappedTitleSize, wrap([title], font: titleFont, size: wrappedTitleSize, width: width))
    }

    /// Кегль описания и строки каждой карточки: самый крупный, при котором самое длинное описание
    /// ряда влезает в `maxHeight`. Сначала без переносов (не мельче 85% от `base`), потом с ними
    static func fitText(_ contents: [Content], base: CGFloat, width: CGFloat,
                        maxHeight: CGFloat) -> (size: CGFloat, lines: [[String]]) {
        func height(_ lines: [[String]], _ size: CGFloat) -> CGFloat {
            CGFloat(lines.map(\.count).max() ?? 0) * lineHeight(size)
        }
        for size in stride(from: base, through: base * 0.85, by: -0.25) {
            let lines = contents.map(\.allLines)
            let wrapped = contents.map { wrap($0.allLines, size: size, width: width) }
            if wrapped.map(\.count) == lines.map(\.count), height(lines, size) <= maxHeight { return (size, lines) }
        }
        var size = base
        while true {
            let wrapped = contents.map { wrap($0.allLines, size: size, width: width) }
            if height(wrapped, size) <= maxHeight || size <= minTextSize { return (size, wrapped) }
            size -= 0.25
        }
    }

    /// Карточки ряда (ещё без позиции). У каждой — рамка и содержимое внутри `contentRect`
    /// `iconShare` — доля панели под иконку (по умолчанию треть; в окне развилки текста больше — меньше).
    /// `tightShare` — до какой доли иконка уступает, если текст иначе вышел бы мельче 8,5
    static func build(_ contents: [Content], size: CGSize, textSize: CGFloat, iconShare: CGFloat = 1.0 / 3, tightShare: CGFloat? = nil) -> [SKNode] {
        let area = contentRect(size)
        let footerSpace = contents.contains { $0.footer != nil } ? footerHeight + gap : 0
        let titles = contents.map { titleLayout($0.title, width: area.width) }
        let titleHeight = titles.map { CGFloat($0.lines.count) * titleLineHeight($0.size) }.max() ?? 0
        // Крупный текст: кегль растёт, пока описание влезает в карточку, а иконке остаётся не меньше доли `share`
        func fit(_ share: CGFloat) -> (size: CGFloat, lines: [[String]]) {
            fitText(contents, base: textSize * MetaStore.textScale, width: area.width,
                    maxHeight: area.height - footerSpace - titleHeight - 2 * gap - area.height * share)
        }
        var text = fit(iconShare)
        if text.size < 8.5, let tightShare { text = fit(tightShare) }
        let lineH = lineHeight(text.size)
        let textTop = area.minY + footerSpace + CGFloat(text.lines.map(\.count).max() ?? 0) * lineH
        let titleMid = textTop + gap + titleHeight / 2
        let iconBottom = textTop + gap + titleHeight + gap

        return contents.enumerated().map { index, content in
            let card = SKNode()
            let frame = SKSpriteNode(texture: AssetStore.texture(.mainMenu, "checkbox_container"), size: size)
            frame.zPosition = 1
            if let accent = content.accent {
                frame.color = accent
                frame.colorBlendFactor = 0.45
            }
            card.addChild(frame)

            if let icon = content.icon {
                let aspect = icon.size.width / max(1, icon.size.height)
                let height = min(size.height * 0.38, area.maxY - iconBottom, area.width / aspect)
                icon.size = CGSize(width: height * aspect, height: height)
                icon.position = CGPoint(x: 0, y: (iconBottom + area.maxY) / 2)
                icon.zPosition = 2
                card.addChild(icon)
            }

            let title = titles[index], titleLineH = titleLineHeight(title.size)
            for (row, line) in title.lines.enumerated() {
                let y = titleMid + CGFloat(title.lines.count - 1) * titleLineH / 2 - CGFloat(row) * titleLineH
                let titleLabel = Self.label(line, font: titleFont, size: title.size, color: content.accent ?? Skin.ink(1), y: y)
                titleLabel.fit(width: area.width, minScale: 0.5)
                card.addChild(titleLabel)
            }

            let hintRows = content.hint.map { wrap([$0], size: text.size, width: area.width).count } ?? 0
            for (row, line) in text.lines[index].enumerated() {
                let isHint = row >= text.lines[index].count - hintRows
                let rowLabel = Self.label(line, font: textFont, size: text.size,
                                          color: isHint ? DialogOverlay.gold : SKColor(red: 0.6, green: 0.95, blue: 0.6, alpha: 1),
                                          y: textTop - lineH * (CGFloat(row) + 0.5))
                rowLabel.fit(width: area.width, minScale: 0.5)
                card.addChild(rowLabel)
            }

            if let footer = content.footer {
                let note = Self.label(footer, font: textFont, size: footerSize * MetaStore.textScale, color: content.accent ?? Skin.ink(0.6, alpha: 1),
                                      y: area.minY + footerHeight / 2)
                note.fit(width: area.width)
                card.addChild(note)
            }
            return card
        }
    }

    private static func label(_ text: String, font: String, size: CGFloat, color: SKColor, y: CGFloat) -> SKLabelNode {
        let label = SKLabelNode(fontNamed: font)
        label.text = text
        label.fontSize = size
        label.fontColor = color
        label.verticalAlignmentMode = .center
        label.position = CGPoint(x: 0, y: y)
        label.zPosition = 2
        return label
    }
}

/// Выбор класса после первого босса: «CHOOSE YOUR CLASS» / «This choice is permanent
/// for this save». Описания — дословно из 2.0.1 (`PlayerClassDef.description`).
final class ClassChoiceOverlay: DialogOverlay, FocusHost {
    var onSelect: ((PlayerClass) -> Void)?
    private var cards: [(PlayerClass, SKNode, CGSize)] = []
    override var entrance: [SKNode]? { cards.map(\.1) }

    /// Строки карточки — из пакета (`card` класса); у зомби-игры — описания 2.0.1 (`PlayerClassDef.description`)
    static func descriptionLines(_ playerClass: PlayerClass) -> [String] { playerClass.def.card.map { L($0) } }

    init(sceneSize: CGSize) {
        super.init(sceneSize: sceneSize, dim: 0.8)
        addLabel(L("CHOOSE YOUR CLASS"), y: top - 45, size: 28, bold: true)
        addLabel(L("This choice is permanent for this save"), y: top - 75, size: 12,
                 color: Skin.ink(0.7, alpha: 1))

        let cardSize = ChoiceCard.size(self.sceneSize)
        let classes = PlayerClass.allCases
        let contents = classes.map { playerClass in
            ChoiceCard.Content(icon: SKSpriteNode(texture: AssetStore.texture(.classes, "\(playerClass.rawValue)_icon")),
                               title: playerClass.title, lines: Self.descriptionLines(playerClass))
        }
        for (index, card) in ChoiceCard.build(contents, size: cardSize, textSize: 9).enumerated() {
            card.position = CGPoint(x: CGFloat(index - 1) * (cardSize.width + 18), y: -cardSize.height * 0.12)
            addChild(card)
            cards.append((classes[index], card, cardSize))
        }
    }

    var focusAreas: [FocusArea] {
        cards.map { choice, card, size in
            FocusArea(rect: ChoiceCard.focusRect(card, size), space: self) { [weak self] in self?.choose(choice) }
        }
    }

    private func choose(_ choice: PlayerClass) {
        Haptics.success()
        onSelect?(choice)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let point = touches.first?.location(in: self) else { return }
        let hit = cards.first { _, card, size in
            abs(point.x - card.position.x) < size.width / 2 && abs(point.y - card.position.y) < size.height / 2
        }
        if let hit { choose(hit.0) }
    }
}

/// Развилка специализации класса (после боссов 30-й и 100-й волн, `ClassSpecs`): одна из двух.
/// Сменить можно потом в Арсенале (вкладка CLASS) за монеты
final class SpecChoiceOverlay: DialogOverlay, FocusHost {
    var onSelect: ((ClassSpec) -> Void)?
    private var cards: [(ClassSpec, SKNode, CGSize)] = []
    override var entrance: [SKNode]? { cards.map(\.1) }

    init(sceneSize: CGSize, options: [ClassSpec], tier: Int) {
        super.init(sceneSize: sceneSize, dim: 0.8)
        addLabel(L("CHOOSE A SPECIALIZATION"), y: top - 45, size: 24, bold: true)
        addLabel(L("Wave %d passed. You can switch later in the Armory.", tier), y: top - 75, size: 12,
                 color: Skin.ink(0.75, alpha: 1))
        // Две карточки, а не три — шире и выше обычных: до четырёх строк бонусов не мельче 9 pt даже на iPhone SE.
        // Описание-характер — только в Арсенале: с ним в карточке выходило пять строк по 6,5 pt
        let cardSize = CGSize(width: min(310, self.sceneSize.width * 0.42), height: min(300, self.sceneSize.height * 0.74))
        let contents = options.map { spec in
            ChoiceCard.Content(icon: AssetStore.optionalTexture(subdirectory: "classes", spec.icon).map { SKSpriteNode(texture: $0) },
                               title: L(spec.name),
                               // Первой — как меняется навык класса: это главное отличие вариантов
                               lines: [L(spec.skillNote)] + spec.stats.nonZero.map { ItemStats.statText($0.key, $0.value) })
        }
        for (index, card) in ChoiceCard.build(contents, size: cardSize, textSize: 10, iconShare: 0.18).enumerated() {
            let x = (CGFloat(index) - CGFloat(options.count - 1) / 2) * (cardSize.width + 30)
            card.position = CGPoint(x: x, y: -cardSize.height * 0.12)
            addChild(card)
            cards.append((options[index], card, cardSize))
        }
    }

    var focusAreas: [FocusArea] {
        cards.map { choice, card, size in
            FocusArea(rect: ChoiceCard.focusRect(card, size), space: self) { [weak self] in self?.choose(choice) }
        }
    }

    private func choose(_ choice: ClassSpec) {
        Haptics.success()
        onSelect?(choice)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let point = touches.first?.location(in: self) else { return }
        let hit = cards.first { _, card, size in
            abs(point.x - card.position.x) < size.width / 2 && abs(point.y - card.position.y) < size.height / 2
        }
        if let hit { choose(hit.0) }
    }
}

/// Настройки 2.0.1: слайдеры Music и SFX (main_menu/settings_scroll_bar + _button)
/// со значением в процентах и чекбокс Haptics (checkbox_container). Общая панель
/// для SettingsScene и оверлея в игре (`settings_overlay`, `ig_music`, `ig_sfx`).
final class SettingsPanel: SKNode, FocusHost {
    var onBack: (() -> Void)?
    /// Сменили язык (кнопка есть только в настройках из главного меню): сцена пересоздаёт экран
    var onLanguageChange: (() -> Void)?

    private struct Slider {
        let track: SKSpriteNode
        let fill: SKSpriteNode
        let knob: SKSpriteNode
        let value: SKLabelNode
        let width: CGFloat
    }

    /// Флажок: квадрат с галочкой; `flip` меняет настройку и возвращает новое значение
    private struct Toggle {
        let box: SKSpriteNode
        let mark: SKLabelNode
        let page: Int
        let flip: () -> Bool
    }

    private var music: Slider!
    private var sfx: Slider!
    private var dragging: Int?
    private var toggles: [Toggle] = []
    /// Вкладки (17.12.2026): GENERAL — звук, вибрация, FPS, стоп-кадр, слабый телефон;
    /// SCREEN — что показывать в бою (`MetaStore.Display`, как в настройках веб-версии);
    /// AIM (18.12.2026, просьба владельца) — автоприцел: кого выбирать целью, держать ли её, метка
    /// CONTROLS — геймпад и клавиатура, COMFORT — знаки у цвета, крупный текст, левая рука, замедление (22.12.2026)
    private var pages = [SKNode(), SKNode(), SKNode()]
    private(set) var controls: ControlsPage!
    /// Строки вкладки AIM — для теста раскладки
    private(set) var aimLabels: [SKLabelNode] = []
    private var aimHint: [SKLabelNode] = []
    private var tabs: [GameButton] = []
    private var page = 0
    /// Шаг строк: от высоты кадра, чтобы на iPhone SE (375 pt) нижний ряд не наезжал на BACK
    private var rowStep: CGFloat = 52

    init(sceneSize: CGSize, languagePicker: Bool = false) {
        super.init()
        isUserInteractionEnabled = true
        // Внутри SettingsOverlay размер уже в координатах окна — масштаб там выходит 1
        let scale = ScreenLayout.dialogScale(sceneSize)
        setScale(scale)
        let frameHeight = ScreenLayout.frameHeight(ScreenLayout.virtualSize(sceneSize, scale: scale))

        let title = SKLabelNode(fontNamed: Skin.boldFont)
        title.text = L("SETTINGS")
        title.fontSize = 40
        title.verticalAlignmentMode = .center
        title.position = CGPoint(x: 0, y: frameHeight / 2 - 60)
        addChild(title)

        // Язык: по кругу АВТО → English → Русский → … (только из главного меню — HUD забега не пересоздаётся)
        if languagePicker {
            let auto = Localization.choice == nil
            let name = auto ? L("AUTO") + " · " + Localization.systemLanguage.nativeName : Localization.current.nativeName
            let language = GameButton(title: name, size: CGSize(width: 200, height: 40), fontSize: 13, icon: "globe")
            let half = CGSize(width: sceneSize.width / scale / 2, height: sceneSize.height / scale / 2)
            if half.width < 345, half.height > title.position.y + 90 {
                // iPad стоя: справа от заголовка кнопка вышла бы за край — ставим над ним
                language.position = CGPoint(x: 0, y: title.position.y + 60)
            } else {
                language.position = CGPoint(x: min(245, half.width - 108), y: title.position.y)
                title.position.x = min(0, language.position.x - 112 - title.frame.width / 2)
            }
            language.onTap = { [weak self] in
                let order: [Language?] = [nil] + Language.allCases.map { $0 }
                let index = order.firstIndex(where: { $0 == Localization.choice }) ?? 0
                Localization.choice = order[(index + 1) % order.count]
                self?.onLanguageChange?()
            }
            addChild(language)
        }

        // Вкладки под заголовком
        let tabsY = frameHeight / 2 - 100
        let names = [L("GENERAL"), L("SCREEN"), L("AIM"), L("CONTROLS"), L("COMFORT")]
        let tabStep = min(124, (sceneSize.width / scale - 30) / CGFloat(names.count))
        for (index, name) in names.enumerated() {
            let tab = GameButton(title: name, size: CGSize(width: tabStep - 8, height: 30), fontSize: 12)
            tab.position = CGPoint(x: (CGFloat(index) - CGFloat(names.count - 1) / 2) * tabStep, y: tabsY)
            tab.onTap = { [weak self] in
                Haptics.light()
                self?.show(page: index)
            }
            addChild(tab)
            tabs.append(tab)
        }
        let back = GameButton(title: L("BACK"), size: CGSize(width: 200, height: 48), fontSize: 14)
        back.position = CGPoint(x: 0, y: -frameHeight / 2 + 60)
        back.role = .back
        back.onTap = { [weak self] in self?.onBack?() }
        addChild(back)

        // Четыре строки между вкладками и BACK
        let contentTop = tabsY - 15
        let contentBottom = back.position.y + 24
        rowStep = min(52, (contentTop - contentBottom) / 4)
        func row(_ index: Int) -> CGFloat { contentTop - rowStep * (CGFloat(index) + 0.5) }
        controls = ControlsPage(top: contentTop, bottom: max(contentBottom, contentTop - 5 * 40))
        let comfort = ComfortPage()
        pages += [controls, comfort]
        pages.forEach(addChild)

        // GENERAL
        music = makeSlider(title: L("MUSIC"), y: row(0), value: MetaStore.musicVolume, in: pages[0])
        sfx = makeSlider(title: L("SFX"), y: row(1), value: MetaStore.sfxVolume, in: pages[0])
        addToggle(L("HAPTICS"), column: 0, y: row(2), page: 0, on: MetaStore.hapticsEnabled) {
            MetaStore.hapticsEnabled.toggle()
            return MetaStore.hapticsEnabled
        }
        // HIT STOP и LOW-END MODE — наши, в 2.0.1 не было
        addToggle(L("HIT STOP"), column: 1, y: row(2), page: 0, on: MetaStore.hitStop) {
            MetaStore.hitStop.toggle()
            return MetaStore.hitStop
        }
        addToggle(L("LOW-END MODE"), column: 0, y: row(3), page: 0, on: MetaStore.lowEndMode) { [weak self] in
            MetaStore.lowEndMode.toggle()
            GameViewController.applyFPS(to: self?.scene?.view)
            return MetaStore.lowEndMode
        }
        #if DEBUG
        addToggle(L("SHOW FPS"), column: 1, y: row(3), page: 0, on: MetaStore.showFPS) { [weak self] in
            MetaStore.showFPS.toggle()
            GameViewController.applyFPS(to: self?.scene?.view)
            return MetaStore.showFPS
        }
        #endif

        // SCREEN: два столбца по три
        for (index, option) in MetaStore.Display.allCases.enumerated() {
            addToggle(option.title, column: index % 2, y: row(index / 2), page: 1, on: MetaStore.isOn(option)) {
                let on = !MetaStore.isOn(option)
                MetaStore.set(option, on)
                return on
            }
        }

        // Напоминание о задании дня — только если игра его включила; место — свободный ряд вкладки SCREEN
        if DailyReminder.config != nil {
            addToggle(L("DAILY REMINDER"), column: 0, y: row(3), page: 1, on: DailyReminder.isOn) { [weak self] in
                self?.flipReminder() ?? false
            }
            reminderMark = toggles.last?.mark
        }

        // AIM: приоритет (кнопка по кругу), пояснение к нему, два флажка
        let priorityLabel = SKLabelNode(fontNamed: Skin.boldFont)
        priorityLabel.text = L("TARGET")
        priorityLabel.fontSize = 16
        priorityLabel.horizontalAlignmentMode = .left
        priorityLabel.verticalAlignmentMode = .center
        priorityLabel.position = CGPoint(x: -230, y: row(0))
        priorityLabel.fit(width: 150)
        pages[2].addChild(priorityLabel)
        aimLabels.append(priorityLabel)
        let priority = GameButton(title: MetaStore.aimPriority.title, size: CGSize(width: 260, height: min(40, rowStep - 8)),
                                  fontSize: 14)
        priority.position = CGPoint(x: 100, y: row(0))
        let hintTop = row(1) + rowStep * 0.3
        priority.onTap = { [weak self, weak priority] in
            let all = MetaStore.AimPriority.allCases
            let next = all[((all.firstIndex(of: MetaStore.aimPriority) ?? 0) + 1) % all.count]
            MetaStore.aimPriority = next
            priority?.label?.text = next.title
            priority?.label?.fit(width: 236)
            Haptics.light()
            self?.showAimHint(top: hintTop)
        }
        priority.label?.fit(width: 236)
        pages[2].addChild(priority)
        showAimHint(top: hintTop)
        addToggle(L("LOCK TARGET"), column: 0, y: row(2) - rowStep * 0.15, page: 2, on: MetaStore.aimLock) {
            MetaStore.aimLock.toggle()
            return MetaStore.aimLock
        }
        addToggle(L("TARGET MARKER"), column: 1, y: row(2) - rowStep * 0.15, page: 2, on: MetaStore.aimMarker) {
            MetaStore.aimMarker.toggle()
            return MetaStore.aimMarker
        }

        // COMFORT: два ряда флажков с пояснениями; замедление — только если оно есть в игре
        var comforts: [(title: String, hint: String, on: Bool, flip: () -> Bool)] = MetaStore.Comfort.allCases.map { option in
            (option.title, option.hint, MetaStore.isOn(option), {
                MetaStore.set(option, !MetaStore.isOn(option))
                return MetaStore.isOn(option)
            })
        }
        if GameRules.current.slowMotion != nil {
            comforts.append((L("SLOW MOTION"), L("The world slows down at key moments"), MetaStore.slowMotion, {
                MetaStore.slowMotion.toggle()
                return MetaStore.slowMotion
            }))
        }
        for (index, item) in comforts.enumerated() {
            let y = row(index / 2 * 2)
            addToggle(item.title, column: index % 2, y: y, page: 4, on: item.on, flip: item.flip)
            comfort.addHint(item.hint, x: index % 2 == 0 ? -230 : 30, y: y - rowStep * 0.62, width: 205)
        }

        show(page: 0)
        #if DEBUG
        // `-demoSettingsScreen` / `-demoSettingsAim` / `-demoSettingsPage N` — сразу эта вкладка (снимки)
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-demoSettingsPage"), i + 1 < args.count, let n = Int(args[i + 1]), pages.indices.contains(n) { show(page: n) }
        if ProcessInfo.processInfo.arguments.contains("-demoSettingsScreen") { show(page: 1) }
        if ProcessInfo.processInfo.arguments.contains("-demoSettingsAim") { show(page: 2) }
        #endif
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var reminderMark: SKLabelNode?

    /// Включение ждёт ответа системы; уведомления запрещены в настройках iOS — открыть их, флажок остаётся снятым
    private func flipReminder() -> Bool {
        guard !DailyReminder.isOn else { DailyReminder.turnOff(); return false }
        DailyReminder.turnOn { [weak self] granted in
            self?.reminderMark?.isHidden = !granted
            if !granted, let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
        }
        return false
    }

    /// Пояснение к приоритету: до двух строк по 12 pt под кнопкой
    private func showAimHint(top: CGFloat) {
        aimHint.forEach { $0.removeFromParent() }
        aimLabels.removeAll { label in aimHint.contains { $0 === label } }
        aimHint = ChoiceCard.wrap([MetaStore.aimPriority.hint], font: Skin.font, size: 12, width: 460).prefix(2).enumerated().map { i, line in
            let label = SKLabelNode(fontNamed: Skin.font)
            label.text = line
            label.fontSize = 12
            label.fontColor = Skin.ink(0.78, alpha: 1)
            label.verticalAlignmentMode = .center
            label.position = CGPoint(x: 0, y: top - 8 - CGFloat(i) * 16)
            label.fit(width: 470)
            pages[2].addChild(label)
            return label
        }
        aimLabels += aimHint
    }

    func show(page index: Int) {
        page = index
        dragging = nil
        controls.stopWaiting()
        for (i, node) in pages.enumerated() { node.isHidden = i != index }
        for (i, tab) in tabs.enumerated() {
            tab.setTint(i == index ? SKColor(red: 0.45, green: 0.85, blue: 0.55, alpha: 1) : Skin.ink(0.35, alpha: 1),
                        strength: i == index ? 0.45 : 0.6)
            tab.alpha = i == index ? 1 : 0.75
        }
    }

    /// Флажок в столбце 0 (подпись с −230, квадрат на −60) или 1 (с 30, квадрат на 190)
    private func addToggle(_ title: String, column: Int, y: CGFloat, page: Int, on: Bool, flip: @escaping () -> Bool) {
        let x: CGFloat = column == 0 ? -230 : 30
        let boxX: CGFloat = column == 0 ? -60 : 190
        let label = SKLabelNode(fontNamed: Skin.boldFont)
        label.text = title
        label.fontSize = title.count > 10 ? 14 : 16
        label.fit(width: boxX - x - 26)
        label.horizontalAlignmentMode = .left
        label.verticalAlignmentMode = .center
        label.position = CGPoint(x: x, y: y)
        pages[page].addChild(label)
        if page == 2 { aimLabels.append(label) }
        let side = min(40, rowStep - 6)
        let box = SKSpriteNode(texture: AssetStore.texture(.mainMenu, "checkbox_container"), size: CGSize(width: side, height: side * 41 / 40))
        box.position = CGPoint(x: boxX, y: y)
        pages[page].addChild(box)
        let mark = SKLabelNode(fontNamed: Skin.boldFont)
        mark.text = "✓"
        mark.fontSize = side * 0.65
        mark.fontColor = SKColor(red: 0.45, green: 0.95, blue: 0.5, alpha: 1)
        mark.verticalAlignmentMode = .center
        mark.position = box.position
        mark.zPosition = 1
        mark.isHidden = !on
        pages[page].addChild(mark)
        toggles.append(Toggle(box: box, mark: mark, page: page, flip: flip))
    }

    private func makeSlider(title: String, y: CGFloat, value: Float, in page: SKNode) -> Slider {
        let label = SKLabelNode(fontNamed: Skin.boldFont)
        label.text = title
        label.fontSize = 16
        label.horizontalAlignmentMode = .left
        label.verticalAlignmentMode = .center
        label.position = CGPoint(x: -230, y: y)
        label.fit(width: 125)
        page.addChild(label)

        // Видимая часть полосы — 78% высоты картинки; на низком экране (шаг строки 44 pt) полоса
        // уменьшается целиком, чтобы соседние строки и вкладки не наезжали
        let fit = min(1, (rowStep - 4) / (65 * 0.78))
        let width: CGFloat = 260 * fit
        let track = SKSpriteNode(texture: AssetStore.texture(.mainMenu, "settings_scroll_bar"),
                                 size: CGSize(width: width, height: width / 4))
        track.position = CGPoint(x: 40, y: y)
        page.addChild(track)

        let fill = SKSpriteNode(color: SKColor(red: 0.35, green: 0.75, blue: 0.4, alpha: 0.75),
                                size: CGSize(width: 0, height: width / 4 * 0.28))
        fill.anchorPoint = CGPoint(x: 0, y: 0.5)
        fill.position = CGPoint(x: track.position.x - width * 0.44, y: y)
        fill.zPosition = 1
        page.addChild(fill)

        let knob = SKSpriteNode(texture: AssetStore.texture(.mainMenu, "settings_scroll_button"),
                                size: CGSize(width: 36 * fit, height: 35 * fit))
        knob.zPosition = 2
        page.addChild(knob)

        let valueLabel = SKLabelNode(fontNamed: Skin.boldFont)
        valueLabel.fontSize = 15
        valueLabel.horizontalAlignmentMode = .left
        valueLabel.verticalAlignmentMode = .center
        valueLabel.position = CGPoint(x: track.position.x + width / 2 + 14, y: y)
        page.addChild(valueLabel)

        let slider = Slider(track: track, fill: fill, knob: knob, value: valueLabel, width: width * 0.88)
        set(slider, value: value)
        return slider
    }

    private func set(_ slider: Slider, value: Float) {
        let v = CGFloat(max(0, min(1, value)))
        slider.fill.size.width = slider.width * v
        slider.knob.position = CGPoint(x: slider.fill.position.x + slider.width * v, y: slider.track.position.y)
        slider.value.text = "\(Int((v * 100).rounded()))%"
    }

    private func value(of slider: Slider, at x: CGFloat) -> Float {
        Float(max(0, min(1, (x - slider.fill.position.x) / slider.width)))
    }

    // MARK: Выбор без пальца

    var focusAreas: [FocusArea] {
        let boxes = toggles.filter { $0.page == page }.map { toggle in
            FocusArea(rect: toggle.box.frame.insetBy(dx: -3, dy: -1), space: self) {
                toggle.mark.isHidden = !toggle.flip()
                Haptics.light()
            }
        }
        guard page == 0 else { return boxes }
        // Ползунок: влево и вправо — по 10%
        return boxes + [music!, sfx!].enumerated().map { index, slider in
            FocusArea(rect: slider.track.frame.insetBy(dx: 0, dy: slider.track.frame.height * 0.16), space: self, action: {}, adjust: { [weak self] in
                self?.update(index, x: slider.knob.position.x + $0 * slider.width * 0.1)
            })
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let point = touches.first?.location(in: self) else { return }
        if page == 0 {
            for (index, slider) in [music!, sfx!].enumerated()
            where abs(point.y - slider.track.position.y) < rowStep / 2 && abs(point.x - slider.track.position.x) < slider.width / 2 + 30 {
                dragging = index
                update(index, x: point.x)
                return
            }
        }
        // Ближайший флажок открытой вкладки (зоны соседних строк не перекрываются)
        let hit = toggles.filter { $0.page == page }
            .filter { abs(point.x - $0.box.position.x) < 44 && abs(point.y - $0.box.position.y) < rowStep / 2 }
            .min { abs(point.y - $0.box.position.y) < abs(point.y - $1.box.position.y) }
        guard let hit else { return }
        hit.mark.isHidden = !hit.flip()
        Haptics.light()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let index = dragging, let point = touches.first?.location(in: self) else { return }
        update(index, x: point.x)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { dragging = nil }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { dragging = nil }

    private func update(_ index: Int, x: CGFloat) {
        if index == 0 {
            let v = value(of: music, at: x)
            MetaStore.musicVolume = v
            set(music, value: v)
            MusicManager.shared.applyVolume()
        } else {
            let v = value(of: sfx, at: x)
            MetaStore.sfxVolume = v
            set(sfx, value: v)
        }
    }
}

/// Настройки поверх паузы
final class SettingsOverlay: DialogOverlay {
    var onBack: (() -> Void)?

    init(sceneSize: CGSize) {
        super.init(sceneSize: sceneSize, dim: 0.85)
        // Размер уже в координатах окна: панель не увеличивается второй раз
        let panel = SettingsPanel(sceneSize: self.sceneSize)
        panel.zPosition = 1
        panel.onBack = { [weak self] in self?.onBack?() }
        addChild(panel)
    }
}

/// Испытание дня (`DailyChallenge`): правило, ствол, волны, награда; START / CLOSE
final class DailyOverlay: DialogOverlay {
    var onStart: (() -> Void)?
    var onClose: (() -> Void)?

    init(sceneSize: CGSize, challenge: DailyChallenge, claimed: Bool, streak: Int) {
        super.init(sceneSize: sceneSize, dim: 0.85)
        addLabel(L("DAILY CHALLENGE"), y: top - 55, size: 30, bold: true, color: DialogOverlay.gold)
        addLabel(challenge.rule.title, y: top - 100, size: 20, bold: true)
        addLabel(challenge.rule.details, y: top - 125, size: 13, color: Skin.ink(0.85, alpha: 1))
        addLabel(L("Task: %@", challenge.goal.title), y: top - 156, size: 15, bold: true, color: DialogOverlay.green)
        addLabel(L("Weapon: %@ · enemies of wave %d", challenge.weapon.title, challenge.startWave), y: top - 178, size: 12)
        addLabel(L("Separate mode: only coins count, no progress or loot"), y: top - 196, size: 10,
                 color: Skin.ink(0.65, alpha: 1))
        if claimed {
            addLabel(L("Reward claimed today — come back tomorrow"), y: top - 220, size: 13,
                     color: Skin.ink(0.65, alpha: 1))
        } else {
            addLabel(L("Reward: %d coins", challenge.reward(streak: streak)), y: top - 220, size: 15, bold: true, color: DialogOverlay.gold)
            let bonus = Int((DailyStreak.bonus(streak: streak) * 100).rounded())
            if bonus > 0 {
                addLabel(L("Daily streak: %d (+%d%% reward)", streak, bonus), y: top - 242, size: 12,
                         color: SKColor(red: 1, green: 0.7, blue: 0.3, alpha: 1))
            }
        }
        addButton(L("START"), at: CGPoint(x: -140, y: top - 290), tint: DialogOverlay.green, role: .main) { [weak self] in
            self?.onStart?()
        }
        addButton(L("CLOSE"), at: CGPoint(x: 140, y: top - 290), role: .back) { [weak self] in self?.onClose?() }
    }
}

/// Итог задания дня: выполнено (награда или «уже получена сегодня») или время вышло; монеты и
/// убийства забега. Задание — отдельный режим, поэтому дальше только меню или повтор
final class DailyResultOverlay: DialogOverlay {
    override var entrance: [SKNode]? { children.filter { $0 is GameButton } }
    var onMenu: (() -> Void)?
    var onRetry: (() -> Void)?

    init(sceneSize: CGSize, won: Bool, goal: String, reward: Int, coins: Int, kills: Int) {
        super.init(sceneSize: sceneSize, dim: 0.8)
        addLabel(won ? L("DAILY COMPLETE!") : L("TIME'S UP"), y: top - 60, size: 30, bold: true,
                 color: won ? DialogOverlay.gold : DialogOverlay.red)
        addLabel(goal, y: top - 100, size: 14, color: Skin.ink(0.85, alpha: 1))
        if won {
            if reward > 0 {
                addLabel(L("Reward: %d coins", reward), y: top - 140, size: 18, bold: true, color: DialogOverlay.gold)
            } else {
                addLabel(L("Reward claimed today — come back tomorrow"), y: top - 140, size: 13,
                         color: Skin.ink(0.65, alpha: 1))
            }
        }
        addLabel(L("+%d coins   |   %d kills", coins, kills), y: top - 172, size: 13, color: DialogOverlay.gold)
        if won {
            addButton(L("MAIN MENU"), at: CGPoint(x: 0, y: top - 260), tint: DialogOverlay.green) { [weak self] in self?.onMenu?() }
        } else {
            addButton(L("TRY AGAIN"), at: CGPoint(x: -140, y: top - 260), tint: DialogOverlay.green, role: .main) { [weak self] in self?.onRetry?() }
            addButton(L("MAIN MENU"), at: CGPoint(x: 140, y: top - 260)) { [weak self] in self?.onMenu?() }
        }
    }
}

extension PerkRarity {
    var title: String {
        switch self {
        case .common: return L("COMMON")
        case .rare: return L("RARE")
        case .epic: return L("EPIC")
        }
    }

    /// Цвет карточки; у обычных — прежний вид
    var accent: SKColor? {
        switch self {
        case .common: return nil
        case .rare: return Skin.color("perk.rare", SKColor(red: 0.45, green: 0.75, blue: 1, alpha: 1))
        case .epic: return Skin.color("perk.epic", SKColor(red: 0.85, green: 0.55, blue: 1, alpha: 1))
        }
    }
}

/// Выбор усиления: до трёх карточек (`RunPerk`) — иконка, название, описание; тап — выбор. Готовая эволюция
/// оружия (`WeaponEvolution`) занимает последнюю карточку
final class PerkChoiceOverlay: DialogOverlay, FocusHost {
    var onSelect: ((RunPerk) -> Void)?
    var onEvolve: ((WeaponEvolution.Offer) -> Void)?
    /// Инструмент: перемешать — сразу, убрать и отложить — после касания карточки (`perk`)
    var onTool: ((PerkTool, RunPerk?) -> Void)?
    private var cards: [(pick: () -> Void, perk: RunPerk?, node: SKNode, size: CGSize)] = []
    override var entrance: [SKNode]? { cards.map(\.node) }
    private(set) var toolButtons: [(tool: PerkTool, button: GameButton)] = []
    /// Какой инструмент ждёт карточку
    private(set) var armed: PerkTool?
    private var hint: SKLabelNode!
    private let restHint: String

    /// Кнопка инструмента: сколько раз осталось и сколько стоит
    struct Tool {
        let tool: PerkTool
        let left: Int
        let cost: Int
        let enabled: Bool
    }

    /// `step` — который это выбор из скольких подряд
    init(sceneSize: CGSize, perks: [RunPerk], taken: [RunPerk], loadout: [WeaponType] = [], evolution: WeaponEvolution.Offer? = nil, tools: [Tool] = [],
         held: String? = nil, coins: Int = 0, step: (number: Int, total: Int)? = nil) {
        let lasts = L("Lasts until the end of the run")
        restHint = step.map { $0.total > 1 ? L("Boost %d of %d", $0.number, $0.total) + "  ·  " + lasts : lasts } ?? lasts
        super.init(sceneSize: sceneSize, dim: 0.8)
        addLabel(L("CHOOSE A BOOST"), y: top - 45, size: 28, bold: true, color: DialogOverlay.gold)
        hint = addLabel(restHint, y: top - 75, size: 12, color: Skin.ink(0.7, alpha: 1))
        // С кнопками под карточками карточки ниже и стоят выше
        var cardSize = ChoiceCard.size(self.sceneSize), centerY = -cardSize.height * 0.12
        if !tools.isEmpty {
            let roof = top - 90, floor = -top + 62
            cardSize.height = min(cardSize.height, roof - floor)
            centerY = (roof + floor) / 2
        }
        let perks = Array(perks.prefix(evolution == nil ? 3 : 2))
        var contents = perks.map { perk in
            let count = taken.filter { $0 == perk }.count
            let notes = [held == perk.rawValue ? L("HELD") : nil, perk.def.rarity?.title, count > 0 ? L("Taken: %d", count) : nil].compactMap { $0 }
            return ChoiceCard.Content(icon: UIIcon.sprite(perk.icon, size: 64), title: perk.title, lines: [perk.details],
                                      footer: notes.isEmpty ? nil : notes.joined(separator: " · "),
                                      hint: WeaponEvolution.hint(for: perk, taken: taken, loadout: loadout) ?? SynergyDef.hint(for: perk, taken: taken), accent: perk.def.rarity?.accent)
        }
        var picks: [() -> Void] = perks.map { perk in { [weak self] in self?.onSelect?(perk) } }
        var hasRange = false
        if let evolution {
            let was = evolution.from.stats, now = evolution.to.stats
            // Строка с числами не переносится, а чуть ужимается по ширине: лишняя строка ужала бы текст всего ряда
            func growth(_ text: String) -> String { text.replacingOccurrences(of: " ", with: "\u{A0}") }
            var lines = evolution.to.def.about.map { [L($0)] } ?? [growth(L("Damage %d → %d", was.damage * was.pellets, now.damage * now.pellets))]
            if evolution.to.def.about == nil, let range = WeaponEvolution.rangeGain(evolution) {
                lines.append(growth(L("Range %d → %d", range.was, range.now)))
                hasRange = true
            }
            contents.append(ChoiceCard.Content(icon: SKSpriteNode(texture: AssetStore.texture(.weapons, evolution.to.iconName)),
                                               title: evolution.to.title, lines: lines, footer: L("EVOLUTION"),
                                               hint: L("Replaces: %@", evolution.from.title), accent: DialogOverlay.gold))
            picks.append { [weak self] in self?.onEvolve?(evolution) }
        }
        for (index, card) in ChoiceCard.build(contents, size: cardSize, textSize: 10, iconShare: tools.isEmpty ? 1.0 / 3 : 0.24,
                                              tightShare: hasRange ? 0.16 : nil).enumerated() {
            card.position = CGPoint(x: (CGFloat(index) - CGFloat(contents.count - 1) / 2) * (cardSize.width + 18), y: centerY)
            addChild(card)
            cards.append((picks[index], perks.indices.contains(index) ? perks[index] : nil, card, cardSize))
        }
        addTools(tools, coins: coins)
    }

    /// Ряд под карточками: «ПЕРЕМЕШАТЬ ×2 · 50», справа сверху — сколько монет
    private func addTools(_ tools: [Tool], coins: Int) {
        guard !tools.isEmpty else { return }
        let gap: CGFloat = 12
        let width = min(210, (sceneSize.width - 60 - gap * CGFloat(tools.count - 1)) / CGFloat(tools.count))
        for (index, item) in tools.enumerated() {
            let price = item.left == 0 ? "" : item.cost > 0 ? " · \(item.cost)" : " · " + L("FREE")
            let button = GameButton(title: "\(item.tool.title) ×\(item.left)\(price)", size: CGSize(width: width, height: 40), fontSize: 13,
                                    icon: item.cost > 0 && item.left > 0 ? "coins" : nil)
            button.position = CGPoint(x: (CGFloat(index) - CGFloat(tools.count - 1) / 2) * (width + gap), y: -top + 34)
            button.zPosition = 2
            button.isEnabled = item.enabled
            button.onTap = { [weak self] in self?.tapped(item.tool) }
            addChild(button)
            toolButtons.append((item.tool, button))
        }
        guard tools.contains(where: { $0.cost > 0 }) else { return }
        let purse = SKLabelNode(fontNamed: Skin.boldFont)
        purse.text = L("%d coins", coins)
        purse.fontSize = 13
        purse.fontColor = DialogOverlay.gold
        purse.horizontalAlignmentMode = .right
        purse.verticalAlignmentMode = .center
        purse.position = CGPoint(x: sceneSize.width / 2 - 60, y: top - 45)
        purse.zPosition = 1
        addChild(purse)
    }

    private func tapped(_ tool: PerkTool) {
        if tool == .reroll { onTool?(.reroll, nil); return }
        armed = armed == tool ? nil : tool
        for (kind, button) in toolButtons { button.setTint(kind == armed ? DialogOverlay.gold : nil) }
        switch armed {
        case .ban: hint.text = L("Tap a card to remove it from this run")
        case .hold: hint.text = L("Tap a card to see it again next time")
        default: hint.text = restHint
        }
        hint.fontColor = armed == nil ? Skin.ink(0.7, alpha: 1) : DialogOverlay.gold
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let point = touches.first?.location(in: self) else { return }
        for (index, card) in cards.enumerated()
        where abs(point.x - card.node.position.x) < card.size.width / 2 && abs(point.y - card.node.position.y) < card.size.height / 2 {
            choose(index)
            return
        }
    }

    var focusAreas: [FocusArea] {
        cards.enumerated().map { index, card in
            FocusArea(rect: ChoiceCard.focusRect(card.node, card.size), space: self) { [weak self] in self?.choose(index) }
        }
    }

    /// Карточка нажата: взять её или применить к ней выбранный инструмент (к эволюции — нельзя)
    func choose(_ index: Int) {
        guard cards.indices.contains(index) else { return }
        if let armed {
            if let perk = cards[index].perk { onTool?(armed, perk) }
            return
        }
        Haptics.success()
        cards[index].pick()
    }
}

/// «Незаконченный забег»: волна, здоровье, оружие и усиления. При запуске — «позже», перед новым забегом — «новый забег»
final class ResumeOverlay: DialogOverlay {
    var onContinue: (() -> Void)?
    var onNewRun: (() -> Void)?
    var onClose: (() -> Void)?

    /// `choosing` — игрок начинает новый забег: прежний на этом закончится
    init(sceneSize: CGSize, save: RunSave, choosing: Bool) {
        // Окно — поверх меню: сквозь обычное затемнение логотип спорит с заголовком
        super.init(sceneSize: sceneSize, dim: 0.92)
        addLabel(L("UNFINISHED RUN"), y: 110, size: 30, bold: true, color: DialogOverlay.gold)
        addLabel(L("Wave %d", save.wave) + "  ·  " + L("Health %d/%d", save.hp, save.maxHP), y: 72, size: 16)
        var icons: [(texture: SKTexture?, count: Int)] = save.weapons.compactMap(WeaponType.init(rawValue:))
            .map { base in (AssetStore.texture(.weapons, WeaponEvolution.apply(save.evolved, to: [base])[0].iconName), 1) }
        var seen: [String: Int] = [:]
        for perk in save.perks.compactMap(RunPerk.init(rawValue:)) {
            if let i = seen[perk.rawValue] { icons[i].count += 1 } else {
                seen[perk.rawValue] = icons.count
                icons.append((UIIcon.texture(perk.icon), 1))
            }
        }
        let step = min(44, (self.sceneSize.width - 60) / CGFloat(max(1, icons.count)))
        for (index, icon) in icons.enumerated() {
            guard let texture = icon.texture else { continue }
            let side = step - 8, aspect = texture.size().width / max(1, texture.size().height)
            let sprite = SKSpriteNode(texture: texture, size: CGSize(width: min(side, side * aspect), height: min(side, side / aspect)))
            sprite.position = CGPoint(x: (CGFloat(index) - CGFloat(icons.count - 1) / 2) * step, y: 26)
            sprite.zPosition = 1
            addChild(sprite)
            guard icon.count > 1 else { continue }
            let badge = SKLabelNode(fontNamed: Skin.boldFont)
            badge.text = "×\(icon.count)"
            badge.fontSize = 11
            badge.fontColor = DialogOverlay.gold
            badge.position = CGPoint(x: side / 2, y: -side / 2 - 2)
            badge.zPosition = 1
            sprite.addChild(badge)
        }
        if choosing { addLabel(L("A new run will end this one"), y: -14, size: 12, color: Skin.ink(0.7, alpha: 1)) }
        addButton(L("CONTINUE"), at: CGPoint(x: 140, y: -64), tint: DialogOverlay.green, role: .main) { [weak self] in self?.onContinue?() }
        addButton(choosing ? L("NEW RUN") : L("LATER"), at: CGPoint(x: -140, y: -64), role: choosing ? .normal : .back) { [weak self] in
            if choosing { self?.onNewRun?() } else { self?.onClose?() }
        }
        if choosing {
            addButton(L("BACK"), at: CGPoint(x: 0, y: -122), size: CGSize(width: 180, height: 40), role: .back) { [weak self] in self?.onClose?() }
        }
    }
}
