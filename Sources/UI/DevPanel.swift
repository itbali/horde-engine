#if DEBUG
import SpriteKit

/// DEV-панель (только отладочная сборка — она же ставится на телефон для проверки; 18.12.2026):
/// вкладки сверху, под ними разделы с сеткой кнопок, внизу CLOSE и переключатель кнопки DEV в HUD.
/// Содержимое вкладок даёт сцена (`content`): у кнопки действие и что после него — вернуться в игру
/// (видно результат: вызванного босса, выпавший предмет) или остаться в панели (переключатели,
/// выбор правила задания) — тогда вкладка перерисовывается с новыми подписями.
final class DevPanelOverlay: DialogOverlay {
    enum Tab: String, CaseIterable {
        case sandbox, bosses, enemies, wave, events, loot, hero, skills, build, mission, world

        var title: String {
            switch self {
            case .sandbox: return "SANDBOX"
            case .skills: return "SKILLS"
            case .bosses: return "BOSSES"
            case .enemies: return "ENEMIES"
            case .wave: return "WAVE"
            case .events: return "EVENTS"
            case .loot: return "LOOT"
            case .hero: return "HERO"
            case .build: return "CLASS"
            case .mission: return "MISSION"
            case .world: return "WORLD"
            }
        }
    }

    struct Action {
        enum After { case resume, stay }
        let title: String
        let tint: SKColor?
        let after: After
        let run: () -> Void
        init(_ title: String, tint: SKColor? = nil, after: After = .resume, _ run: @escaping () -> Void) {
            self.title = title
            self.tint = tint
            self.after = after
            self.run = run
        }
    }

    struct Section {
        let title: String
        let actions: [Action]
        init(_ title: String, _ actions: [Action]) {
            self.title = title
            self.actions = actions
        }
    }

    /// Последняя открытая вкладка — панель открывается на ней (проверка одного и того же раз за разом)
    static var lastTab: Tab = .bosses
    /// Кнопка DEV в HUD (под миникартой): с телефона без аргументов запуска — включается здесь, в панели
    static var hudButton: Bool {
        get { UserDefaults.standard.bool(forKey: "dev_hudButton") || ProcessInfo.processInfo.arguments.contains("-demoTester") }
        set { UserDefaults.standard.set(newValue, forKey: "dev_hudButton") }
    }

    static let columns = 6
    static let buttonHeight: CGFloat = 28
    static let rowStep: CGFloat = 33
    static let headerStep: CGFloat = 16
    static let sectionGap: CGFloat = 5
    static let fontSize: CGFloat = 10

    /// Действие с `after: .resume`: сцена закрывает панель (до действия — ему нужна идущая игра)
    var onResume: (() -> Void)?
    var onClose: (() -> Void)?
    var onHUDButtonChanged: (() -> Void)?

    private let content: (Tab) -> [Section]
    private(set) var tab: Tab
    private let grid = SKNode()
    private(set) var tabButtons: [Tab: GameButton] = [:]
    private(set) var hudToggle: GameButton!
    private(set) var closeButton: GameButton!

    /// Ширина рабочей области. Узкие холсты (iPhone SE 667, iPad в портрете 640) — без выреза, почти во всю
    /// ширину; на iPhone с вырезом в альбомной ориентации — в стороне от него
    var usableWidth: CGFloat { sceneSize.width < 760 ? sceneSize.width - 40 : min(sceneSize.width - 130, 820) }
    var buttonWidth: CGFloat { min(132, usableWidth / CGFloat(Self.columns) - 6) }
    /// Центр нижнего ряда (CLOSE)
    var bottomY: CGFloat { -top + 22 }

    /// `tabs` — какие вкладки показать (в главном меню — только полигон)
    init(sceneSize: CGSize, tab: Tab, tabs: [Tab] = Tab.allCases, content: @escaping (Tab) -> [Section]) {
        self.content = content
        self.tab = tab
        super.init(sceneSize: sceneSize, dim: 0.85)
        // Вкладок много: на узком экране ряд шире остального и почти без промежутков, иначе подписи мельче 9 pt
        let narrow = sceneSize.width < 760
        let gap: CGFloat = narrow ? 2 : 4
        let tabWidth = min(104, (narrow ? sceneSize.width - 16 : usableWidth) / CGFloat(tabs.count) - gap)
        for (i, t) in tabs.enumerated() {
            let x = (CGFloat(i) - CGFloat(tabs.count - 1) / 2) * (tabWidth + gap)
            let button = addButton(t.title, at: CGPoint(x: x, y: top - 20), size: CGSize(width: tabWidth, height: 28)) {
                [weak self] in self?.show(t)
            }
            button.setTitle(t.title, fontSize: Self.fontSize)
            tabButtons[t] = button
        }
        addChild(grid)
        closeButton = addButton("CLOSE", at: CGPoint(x: 0, y: bottomY), size: CGSize(width: 150, height: 30),
                                tint: DialogOverlay.green, role: .back) { [weak self] in self?.onClose?() }
        closeButton.setTitle("CLOSE", fontSize: 12)
        hudToggle = addButton("", at: CGPoint(x: usableWidth / 2 - 75, y: bottomY), size: CGSize(width: 150, height: 30)) {
            [weak self] in
            DevPanelOverlay.hudButton.toggle()
            self?.refreshHUDToggle()
            self?.onHUDButtonChanged?()
        }
        refreshHUDToggle()
        let hint = addLabel("DEBUG BUILD ONLY", y: bottomY, size: 9, color: Skin.ink(0.55, alpha: 1))
        hint.horizontalAlignmentMode = .left
        hint.position.x = -usableWidth / 2
        show(tab)
    }

    private func refreshHUDToggle() {
        let on = DevPanelOverlay.hudButton
        hudToggle.setTitle(on ? "HUD BUTTON: ON" : "HUD BUTTON: OFF", fontSize: Self.fontSize)
        hudToggle.label?.fontColor = on ? DialogOverlay.green : Skin.ink(1)
    }

    /// Открыть вкладку (и перерисовать её после действия «остаться»)
    func show(_ tab: Tab) {
        self.tab = tab
        DevPanelOverlay.lastTab = tab
        for (t, button) in tabButtons {
            button.label?.fontColor = t == tab ? DialogOverlay.gold : Skin.ink(0.75, alpha: 1)
            button.setScale(t == tab ? 1.06 : 1)
        }
        grid.removeAllChildren()
        let columns = Self.columns
        let stepX = buttonWidth + 6
        let left = -CGFloat(columns) * stepX / 2 + 3
        var y = top - 46
        for section in content(tab) {
            let header = SKLabelNode(fontNamed: Skin.boldFont)
            header.text = section.title
            header.fontSize = 10
            header.fontColor = Skin.ink(0.7, alpha: 1)
            header.horizontalAlignmentMode = .left
            header.verticalAlignmentMode = .center
            header.position = CGPoint(x: left, y: y - Self.headerStep / 2)
            grid.addChild(header)
            y -= Self.headerStep
            for (i, action) in section.actions.enumerated() {
                if i > 0, i % columns == 0 { y -= Self.rowStep }
                let x = (CGFloat(i % columns) - CGFloat(columns - 1) / 2) * stepX
                let button = GameButton(title: action.title, size: CGSize(width: buttonWidth, height: Self.buttonHeight),
                                        tint: action.tint, fontSize: Self.fontSize)
                button.position = CGPoint(x: x, y: y - Self.buttonHeight / 2)
                button.zPosition = 1
                button.onTap = { [weak self] in self?.perform(action) }
                grid.addChild(button)
            }
            if !section.actions.isEmpty { y -= Self.rowStep }
            y -= Self.sectionGap
        }
    }

    private func perform(_ action: Action) {
        switch action.after {
        case .resume:
            onResume?()
            action.run()
        case .stay:
            action.run()
            // Действие могло закрыть панель (сменить сцену) — тогда не перерисовываем
            if parent != nil { show(tab) }
        }
    }

    /// Кнопки текущей вкладки (тесты раскладки)
    var gridButtons: [GameButton] { grid.children.compactMap { $0 as? GameButton } }
}
#endif
