import SpriteKit

/// Пауза 2.0.1: мир и HUD под затемнением ~70%, крупное «PAUSED» и три кнопки
/// в рамке button_bg — RESUME (зеленоватая), SETTINGS (синеватая), MAIN MENU;
/// в отладочной сборке снизу маленькая «🛠 DEV».
/// Замеры со скриншота (932×430 pt): кнопки 276×56, центры на 185 / 259.5 /
/// 333.5 pt от верха, надпись — центр на 95 pt, DEV 116×31 на 407.5 pt.
/// С 17.12.2026 (как пауза веб-версии) четвёртая кнопка RESTART WAVE — волна заново: кнопки 276×50
/// с шагом 56 (168.5 / 224.5 / 280.5 / 336.5) — низ последней на прежних 361.5 pt, иначе на iPhone
/// высотой 375 pt она уходила бы за край.
final class PauseOverlay: SKNode, FocusLayer {
    var onResume: (() -> Void)?
    var onSettings: (() -> Void)?
    var onRestart: (() -> Void)?
    var onMainMenu: (() -> Void)?
    var onDev: (() -> Void)?

    /// `restartTitle` — вместо «Волна заново», если заново начинается весь забег
    init(sceneSize: CGSize, restartTitle: String? = nil) {
        super.init()
        // Перехватываем касания, чтобы они не уходили в джойстик под оверлеем
        isUserInteractionEnabled = true
        // iPad в портрете: окно крупнее и по центру полосы высотой с экран iPhone
        let scale = ScreenLayout.dialogScale(sceneSize)
        setScale(scale)
        let size = ScreenLayout.virtualSize(sceneSize, scale: scale)
        let top = ScreenLayout.frameHeight(size) / 2

        let dim = SKSpriteNode(color: Skin.ink(0, alpha: 0.7), size: size)
        addChild(dim)

        let title = SKLabelNode(fontNamed: Skin.boldFont)
        title.text = L("PAUSED")
        title.fontSize = 48
        title.fontColor = Skin.ink(1)
        title.verticalAlignmentMode = .center
        title.position = CGPoint(x: 0, y: top - 95)
        title.zPosition = 1
        addChild(title)

        let buttonSize = CGSize(width: 276, height: 50)
        let items: [(String, CGFloat, SKColor?, () -> Void)] = [
            (L("RESUME"), 168.5, SKColor(red: 0.45, green: 0.85, blue: 0.65, alpha: 1), { [weak self] in self?.onResume?() }),
            (L("SETTINGS"), 224.5, SKColor(red: 0.55, green: 0.6, blue: 1, alpha: 1), { [weak self] in self?.onSettings?() }),
            (restartTitle ?? L("RESTART WAVE"), 280.5, SKColor(red: 1, green: 0.7, blue: 0.4, alpha: 1), { [weak self] in self?.onRestart?() }),
            (L("MAIN MENU"), 336.5, nil, { [weak self] in self?.onMainMenu?() }),
        ]
        for (title, y, tint, action) in items {
            let button = GameButton(title: title, size: buttonSize, tint: tint, fontSize: 14)
            button.position = CGPoint(x: 0, y: top - y)
            button.zPosition = 1
            button.onTap = action
            addChild(button)
            // «Продолжить» — и главная кнопка, и «назад»: рамка встаёт на верхнюю сама
            if y == items[0].1 { button.role = .back }
        }

        #if DEBUG
        let dev = GameButton(title: "DEV", size: CGSize(width: 116, height: 31), fontSize: 13)
        dev.position = CGPoint(x: 0, y: top - 407.5)
        dev.zPosition = 1
        dev.onTap = { [weak self] in self?.onDev?() }
        addChild(dev)
        #endif
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
