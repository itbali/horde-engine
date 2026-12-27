import XCTest
import SpriteKit
import GameController
@testable import HordeEngine

/// Геймпад и клавиатура: назначения, ход рамки по окнам, действия боя. Геймпад — снимок GameController
/// (`GCController.withExtendedGamepad`): читается тем же кодом, что и настоящий
final class InputTests: XCTestCase {
    private var input: GameInput!
    private var pad: GCController!
    private var savedLanguage: Language?

    override func setUp() {
        super.setUp()
        savedLanguage = Localization.choice
        UserDefaults.standard.removeObject(forKey: "settings_inputBindings")
        input = GameInput()
        pad = GCController.withExtendedGamepad()
        input.attach(pad)
    }

    override func tearDown() {
        input.detach(pad)
        input.sceneOverride = nil
        Localization.choice = savedLanguage
        UserDefaults.standard.removeObject(forKey: "settings_inputBindings")
        super.tearDown()
    }

    // MARK: Назначения

    /// Занятая кнопка меняется местами с прежней: ни одно действие не остаётся без кнопки, повторов нет
    func testBindSwaps() {
        var b = InputBindings.standard
        XCTAssertTrue(b.bind(.skill1, button: GCInputButtonA))
        XCTAssertEqual(b.pad[.skill1], GCInputButtonA)
        XCTAssertEqual(b.pad[.dash], GCInputButtonX)
        XCTAssertTrue(b.bind(.dash, key: 8))
        XCTAssertEqual(b.action(key: 8), .dash)
        XCTAssertNil(b.action(key: 44))
        for bindings in [b, .standard] {
            XCTAssertEqual(Set(bindings.pad.values).count, InputAction.allCases.count)
            XCTAssertEqual(Set(bindings.keys.values).count, InputAction.allCases.count)
        }
    }

    /// Движение и меню отобрать нельзя, незнакомую клавишу — тоже
    func testReservedStay() {
        var b = InputBindings.standard
        for key in [40, 41, 26, 79, 9999] { XCTAssertFalse(b.bind(.dash, key: key), "\(key)") }
        for button in [GCInputButtonMenu, GCInputDirectionPad, GCInputButtonHome] { XCTAssertFalse(b.bind(.dash, button: button), button) }
        XCTAssertEqual(b, .standard)
    }

    func testBindingsSurviveRelaunch() {
        input.bindings.bind(.inventory, key: 43)
        input.bindings.bind(.weapon, button: GCInputRightTrigger)
        let loaded = GameInput().bindings
        XCTAssertEqual(loaded, input.bindings)
        XCTAssertEqual(loaded.name(.inventory, on: .keyboard), "TAB")
        XCTAssertEqual(loaded.name(.weapon, on: .pad), "RT")
        XCTAssertEqual(loaded.name(.weapon, on: .pad, playStation: true), "R2")
        // Запись другой версии: лишнее пропущено, недостающее — стандартное
        XCTAssertEqual(InputBindings(raw: ["keys": ["fly": 5], "pad": ["dash": "Paddle 9"]]), .standard)
    }

    // MARK: Движение

    func testMoveFromStickAndKeys() throws {
        XCTAssertEqual(input.move, .zero)
        let gamepad = try XCTUnwrap(pad.extendedGamepad)
        gamepad.leftThumbstick.setValueForXAxis(0.1, yAxis: 0.05)
        XCTAssertEqual(input.move, .zero, "мёртвая зона")
        gamepad.leftThumbstick.setValueForXAxis(1, yAxis: 1)
        XCTAssertEqual(hypot(input.move.dx, input.move.dy), 1, accuracy: 0.001)
        gamepad.leftThumbstick.setValueForXAxis(0, yAxis: 0)
        input.key(26, pressed: true)
        input.key(79, pressed: true)
        XCTAssertEqual(input.move.dx, 0.707, accuracy: 0.01)
        XCTAssertEqual(input.move.dy, 0.707, accuracy: 0.01)
        input.key(26, pressed: false)
        input.key(79, pressed: false)
        XCTAssertEqual(input.move, .zero)
    }

    /// Кнопка снимка геймпада доходит до боя через обработчик GameController, а не прямым вызовом
    func testRealHandlersAreAttached() throws {
        let buttons = pad.physicalInputProfile.buttons
        for name in [GCInputButtonA, GCInputButtonB, GCInputButtonX, GCInputButtonY, GCInputLeftShoulder, GCInputRightTrigger, GCInputButtonMenu] {
            XCTAssertNotNil(buttons[name]?.pressedChangedHandler, name)
        }
    }

    // MARK: Рамка в окнах

    /// Сетка кнопок: ход в каждую сторону — к соседу в ряду и столбце
    func testFocusGrid() {
        var items: [FocusNavigator.Item] = []
        for row in 0..<3 { for col in 0..<3 {
            items.append(.init(rect: CGRect(x: col * 100, y: -row * 50, width: 90, height: 40), activate: {}))
        } }
        XCTAssertEqual(FocusNavigator.initial(items), 0)
        XCTAssertEqual(FocusNavigator.next(from: 4, .up, in: items), 1)
        XCTAssertEqual(FocusNavigator.next(from: 4, .down, in: items), 7)
        XCTAssertEqual(FocusNavigator.next(from: 4, .left, in: items), 3)
        XCTAssertEqual(FocusNavigator.next(from: 4, .right, in: items), 5)
        XCTAssertNil(FocusNavigator.next(from: 0, .up, in: items))
    }

    private func scene(_ overlay: SKNode) -> SKScene {
        let scene = SKScene(size: CGSize(width: 956, height: 440))
        overlay.position = CGPoint(x: 478, y: 220)
        scene.addChild(overlay)
        input.sceneOverride = scene
        return scene
    }

    /// Каждая кнопка и карточка окна достижима с крестовины из начального места — и в портрете, и на iPhone SE
    func testEveryControlReachable() {
        let perks = Array(RunPerk.allCases.prefix(3))
        let tools = [PerkChoiceOverlay.Tool(tool: .reroll, left: 1, cost: 0, enabled: true), .init(tool: .ban, left: 1, cost: 0, enabled: true),
                     .init(tool: .hold, left: 1, cost: 5, enabled: true)]
        for size in [CGSize(width: 667, height: 375), CGSize(width: 956, height: 440), CGSize(width: 744, height: 1133)] {
            var windows: [(String, SKNode)] = [
                ("пауза", PauseOverlay(sceneSize: size)), ("усиления", PerkChoiceOverlay(sceneSize: size, perks: perks, taken: [], tools: tools)),
                ("гибель", GameOverOverlay(sceneSize: size, wave: 3, coins: 5, kills: 7)), ("победа", BossVictoryOverlay(sceneSize: size, bossName: "Босс", reward: 5)),
                ("инвентарь", InventoryOverlay(sceneSize: size, playerClass: nil)),
            ]
            for page in 0..<5 {
                let panel = SettingsPanel(sceneSize: size, languagePicker: true)
                panel.show(page: page)
                windows.append(("настройки \(page)", panel))
            }
            for (name, window) in windows {
                let items = FocusNavigator.items(in: window)
                guard let start = FocusNavigator.initial(items) else { XCTFail(name); continue }
                var seen: Set<Int> = [start], queue = [start]
                while let index = queue.popLast() {
                    for direction in [FocusDirection.up, .down, .left, .right] {
                        if let next = FocusNavigator.next(from: index, direction, in: items), seen.insert(next).inserted { queue.append(next) }
                    }
                }
                XCTAssertEqual(seen.count, items.count, "\(name) \(size): не дойти до \(items.indices.filter { !seen.contains($0) }.map { items[$0].rect })")
            }
        }
    }

    /// Окно поверх окна: рамка только в верхнем, «назад» закрывает его; закрылось — рамка на прежнем месте
    func testTopWindowOwnsFocus() {
        let pause = PauseOverlay(sceneSize: CGSize(width: 956, height: 440))
        let host = scene(pause)
        var closed = 0, resumed = 0
        pause.onResume = { resumed += 1 }
        input.button(GCInputButtonA, pressed: true)
        XCTAssertNotNil(pause.childNode(withName: "focusRing"), "первое нажатие показывает рамку")
        XCTAssertEqual(resumed, 0)
        input.focus.move(.down, in: host)
        let place = pause.childNode(withName: "focusRing")?.position
        let message = MessageOverlay(sceneSize: CGSize(width: 956, height: 440), title: "T", lines: [])
        message.onClose = { closed += 1; message.removeFromParent() }
        message.zPosition = 50
        pause.addChild(message)
        input.button(GCInputButtonB, pressed: true)
        XCTAssertEqual(closed, 1)
        XCTAssertEqual(pause.childNode(withName: "focusRing")?.position, place)
        input.button(GCInputButtonB, pressed: true)
        XCTAssertEqual(resumed, 1)
        input.touched()
        XCTAssertNil(pause.childNode(withName: "focusRing"), "палец — рамка не нужна")
    }

    // MARK: Окно посреди боя

    /// Окно всплыло, а пальцы ещё в бою: пока карточки поднимаются на место, касания достаются щиту, кнопки геймпада молчат;
    /// потом всё стоит точно там же и нажимается
    func testWindowThatPopsUpIgnoresBlindPresses() throws {
        let size = CGSize(width: 956, height: 440), perks = Array(RunPerk.allCases.prefix(3))
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        var picked = 0
        let boosts = PerkChoiceOverlay(sceneSize: size, perks: perks, taken: [], tools: [.init(tool: .reroll, left: 1, cost: 0, enabled: true)])
        boosts.onSelect = { _ in picked += 1 }
        let classes = ClassChoiceOverlay(sceneSize: size)
        classes.onSelect = { _ in picked += 1 }
        let victory = BossVictoryOverlay(sceneSize: size, bossName: "Босс", reward: 5)
        victory.onContinue = { picked += 1 }
        victory.onArmory = { picked += 1 }
        for (name, window, quick) in [("усиления", boosts, false), ("класс", classes, false), ("победа", victory, false), ("усиления подряд", boosts, true)] {
            let host = scene(window), renderer = SKRenderer(device: device)
            renderer.scene = host
            host.size = size
            let parts = try XCTUnwrap(window.entrance, name)
            XCTAssertGreaterThan(parts.count, 1, name)
            let homes = parts.map(\.position)
            var clock: TimeInterval = 10
            func wait(_ seconds: TimeInterval) {
                for _ in 0..<Int((seconds * 60).rounded()) { clock += 1.0 / 60; renderer.update(atTime: clock) }
            }
            picked = 0
            wait(0.1)
            window.enter(parts, quick: quick)
            let blind = quick ? DialogOverlay.secondLook : DialogOverlay.blindTime
            var passed: TimeInterval = 0
            for moment in [0, 0.1, blind - 0.1] {
                wait(moment - passed)
                passed = moment
                XCTAssertTrue(window.isEntering, name)
                for home in homes {
                    let top = host.atPoint(host.convert(home, from: window))
                    XCTAssertTrue(top.parent === window && top.isUserInteractionEnabled && !(top is GameButton), "\(name): касание дошло до \(top)")
                }
                input.button(GCInputButtonA, pressed: true)
                input.button(GCInputButtonA, pressed: true)
                input.button(GCInputButtonB, pressed: true)
                XCTAssertNil(window.childNode(withName: "focusRing"), name)
                XCTAssertEqual(picked, 0, name)
            }
            wait(0.3)
            XCTAssertFalse(window.isEntering, "\(name): окно открылось")
            for (part, home) in zip(parts, homes) {
                XCTAssertEqual(part.position.x, home.x, accuracy: 0.01, name)
                XCTAssertEqual(part.position.y, home.y, accuracy: 0.01, name)
                XCTAssertEqual(part.alpha, 1, accuracy: 0.01, name)
            }
            XCTAssertEqual(window.alpha, 1, accuracy: 0.01, name)
            input.button(GCInputButtonA, pressed: true)
            input.button(GCInputButtonA, pressed: true)
            XCTAssertEqual(picked, 1, name)
            window.childNode(withName: "focusRing")?.removeFromParent()
            window.removeFromParent()
        }
    }

    /// В забеге: выбор усиления и экран гибели появляются плавно, следующее окно подряд — быстрее, пауза — сразу
    func testOnlyUnaskedWindowsEnterSlowly() throws {
        ProgressionStore.data.tutorialComplete = true
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
        let scene = GameScene(size: view.bounds.size, startWave: 1)
        view.presentScene(scene)
        if scene.player == nil { scene.didMove(to: view) }
        view.isPaused = true
        scene.waves.debugHold = true
        scene.presentPause()
        XCTAssertTrue(scene.overlay is PauseOverlay)
        scene.dismissOverlay()
        scene.showPerkChoice {}
        let boosts = try XCTUnwrap(scene.overlay as? PerkChoiceOverlay)
        XCTAssertTrue(boosts.isEntering)
        XCTAssertTrue(boosts.entrance?.allSatisfy { $0.alpha == 0 } == true)
        scene.run.pending = nil
        scene.dismissOverlay()
        scene.gameOver()
        let dead = try XCTUnwrap(scene.overlay as? GameOverOverlay)
        XCTAssertTrue(dead.isEntering)
        XCTAssertFalse(SettingsOverlay(sceneSize: view.bounds.size).isEntering)
        view.presentScene(nil)
    }

    /// Удержание стика: шаг сразу, потом с повтором, а не каждый кадр
    func testHoldRepeats() throws {
        let pause = PauseOverlay(sceneSize: CGSize(width: 956, height: 440))
        _ = scene(pause)
        let gamepad = try XCTUnwrap(pad.extendedGamepad)
        input.tick(now: 0)
        gamepad.leftThumbstick.setValueForXAxis(0, yAxis: -1)
        var places: [CGFloat] = []
        for frame in 1...60 {
            input.tick(now: Double(frame) / 60)
            if let y = pause.childNode(withName: "focusRing")?.position.y, places.last != y { places.append(y) }
        }
        XCTAssertGreaterThanOrEqual(places.count, 4)
        XCTAssertEqual(places, places.sorted(by: >))
    }

    /// Прокрутка: рамка уходит за край списка — список подтягивается, рамка остаётся в окне прокрутки
    func testScrollFollowsFocus() {
        let saved = InventoryStore.data
        defer { InventoryStore.data = saved }
        InventoryStore.data = InventoryData()
        InventoryStore.data.backpack = ItemTemplate.all.prefix(18).map { ItemGenerator.make(from: $0, modifier: 1) }
        let inventory = InventoryOverlay(sceneSize: CGSize(width: 956, height: 440), playerClass: nil)
        let host = scene(inventory)
        let first = inventory.focusAreas.last { $0.space === inventory.focusScroll?.node }
        XCTAssertNotNil(first)
        input.focus.refresh(in: host)
        // Шаг вправо к рюкзаку и вниз до конца
        for _ in 0..<4 { input.focus.move(.right, in: host) }
        for _ in 0..<12 { input.focus.move(.down, in: host) }
        let ring = inventory.childNode(withName: "focusRing")?.position ?? .zero
        XCTAssertTrue(inventory.focusScroll!.viewport.insetBy(dx: -4, dy: -4).contains(ring), "\(ring) \(inventory.focusScroll!.viewport)")
        XCTAssertGreaterThan(inventory.focusScroll!.node.position.y, 0, "список прокрутился")
    }

    // MARK: Настройки

    func testRebindInSettings() {
        let panel = SettingsPanel(sceneSize: CGSize(width: 956, height: 440))
        let page = ControlsPage(top: 100, bottom: -100, input: input)
        _ = scene(panel)
        panel.addChild(page)
        XCTAssertEqual(page.device, .pad)
        page.buttons[.dash]?.onTap?()
        XCTAssertEqual(page.waiting, .dash)
        input.button(GCInputButtonMenu, pressed: true)
        XCTAssertEqual(page.waiting, .dash, "Menu занята паузой — ждём другую")
        input.button(GCInputRightTrigger, pressed: true)
        XCTAssertNil(page.waiting)
        XCTAssertEqual(input.bindings.pad[.dash], GCInputRightTrigger)
        XCTAssertEqual(page.buttons[.dash]?.label?.text, "RT")
        // Закрыли страницу посреди ожидания — нажатия снова обычные
        page.buttons[.dash]?.onTap?()
        page.stopWaiting()
        XCTAssertNil(input.capture)
    }

    /// Новые вкладки: 5 языков × 3 экрана — надписи не мельче 9 pt и в пределах панели
    func testNewTabsFit() {
        for language in Language.allCases {
            Localization.choice = language
            for size in [CGSize(width: 667, height: 375), CGSize(width: 956, height: 440), CGSize(width: 744, height: 1133)] {
                let panel = SettingsPanel(sceneSize: size)
                let back = panel.children.compactMap { $0 as? GameButton }.min { $0.position.y < $1.position.y }!
                let floor = back.calculateAccumulatedFrame().maxY
                for page in panel.children where page is ControlsPage || page is ComfortPage {
                    page.enumerateChildNodes(withName: ".//*") { node, _ in
                        guard let label = node as? SKLabelNode, let text = label.text, !text.isEmpty, text != "✓" else { return }
                        let where_ = "\(language) \(size) «\(text)»"
                        XCTAssertGreaterThanOrEqual(label.fontSize * panel.xScale, 9, where_)
                        let frame = label.parent!.convert(label.frame.origin, to: panel)
                        XCTAssertGreaterThanOrEqual(frame.x, -245, where_)
                        XCTAssertLessThanOrEqual(frame.x + label.frame.width, 252, where_)
                        XCTAssertGreaterThan(frame.y, floor - 1, where_)
                    }
                }
            }
        }
    }
}
