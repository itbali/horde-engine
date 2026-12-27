import SpriteKit
import XCTest
@testable import HordeEngine

/// Бестиарий (кто знаком и почему) и баррикада (враги бьют её, она ломается)
final class BestiaryBarricadeTests: XCTestCase {
    override func tearDown() {
        BarricadeEffect.active.removeAll()
        super.tearDown()
    }

    func testBestiaryHasEveryEnemyAndBossOnce() {
        let ids = Bestiary.all.map(\.id)
        XCTAssertEqual(ids.count, EnemyType.allCases.count + BossType.allCases.count)
        XCTAssertEqual(Set(ids).count, ids.count)
        let every = GameRules.current.waves.bossEvery
        XCTAssertEqual(Bestiary.Entry.boss(BossType.rotation[0]).firstWave, every)
        XCTAssertEqual(Bestiary.Entry.boss(BossType.rotation.last!).firstWave, every * BossType.rotation.count)
        let laser = EnemyType.special(.laser)
        XCTAssertEqual(Bestiary.Entry.enemy(laser).firstWave, laser.unlockWave)
        // У каждого есть картинка
        for entry in Bestiary.all { XCTAssertNotNil(entry.texture, entry.id) }
    }

    /// Знаком по пройденной волне, по убийствам или по списку увиденных (он переживает престиж)
    func testKnownByWaveKillsAndSeen() {
        let early = PackPick.first("враг 2–12-й волны", in: EnemyType.allCases.reversed()) { (2...12).contains($0.unlockWave) }
        let late = PackPick.first("враг после 12-й волны", in: EnemyType.allCases) { (13...99).contains($0.unlockWave) }
        var data = ProgressionData()
        data.maxWaveReached = 12
        XCTAssertTrue(Bestiary.isKnown(.enemy(early), data: data))
        XCTAssertTrue(Bestiary.isKnown(.boss(BossType.rotation[0]), data: data))   // босс 10-й волны
        XCTAssertFalse(Bestiary.isKnown(.enemy(late), data: data))
        XCTAssertFalse(Bestiary.isKnown(.boss(BossType.rotation[1]), data: data))  // 20-я
        data.enemyKills[late.rawValue] = 1
        XCTAssertTrue(Bestiary.isKnown(.enemy(late), data: data))

        data.maxWaveReached = 100
        XCTAssertTrue(Prestige.apply(&data))
        XCTAssertEqual(data.maxWaveReached, 1)
        XCTAssertTrue(Bestiary.isKnown(.boss(BossType.rotation[9 % BossType.rotation.count]), data: data))
        XCTAssertTrue(Bestiary.isKnown(.enemy(late), data: data))
    }

    /// Сохранение до бестиария: знакомыми становятся все виды до дальней волны и побеждённые боссы
    func testOldSaveSeedsSeenFromProgress() throws {
        var old = ProgressionData()
        old.maxWaveReached = 45
        old.defeatedBosses = [BossType.rotation[0].rawValue]
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
        json.removeValue(forKey: "bestiarySeen")
        json.removeValue(forKey: "zombieKills")
        let decoded = try JSONDecoder().decode(ProgressionData.self, from: JSONSerialization.data(withJSONObject: json))
        let seen = PackPick.first("враг 2–45-й волны", in: EnemyType.allCases) { (2...45).contains($0.unlockWave) }
        let unseen = PackPick.first("враг после 45-й волны", in: EnemyType.allCases) { (46...10_000).contains($0.unlockWave) }
        XCTAssertTrue(decoded.bestiarySeen.contains(seen.rawValue))
        XCTAssertTrue(decoded.bestiarySeen.contains("boss_" + BossType.forWave(30).rawValue))
        XCTAssertFalse(decoded.bestiarySeen.contains(unseen.rawValue))
        XCTAssertTrue(decoded.enemyKills.isEmpty)
    }

    func testBarricadeDistanceIsToItsEdge() {
        let wall = BarricadeEffect(wave: 1)
        wall.position = .zero
        XCTAssertEqual(wall.distance(to: CGPoint(x: 0, y: -5)), 0, accuracy: 1e-6)
        // Угол 0 — стенка поперёк оси X, ящики друг над другом: до точки сбоку ближе всего средний
        let far = wall.distance(to: CGPoint(x: 200, y: 0))
        XCTAssertGreaterThan(far, 150)
        XCTAssertLessThan(far, 200)
        // Верхний ящик в шаге 0.95 ширины над средним
        let step = BarricadeEffect.segmentWidth * 0.95
        XCTAssertEqual(wall.distance(to: CGPoint(x: 0, y: step - 10)), 0, accuracy: 1e-6)
    }

    /// Прочность растёт с волной и у инженера; удары ломают баррикаду, и она уходит из списка
    func testBarricadeBreaksUnderHits() {
        XCTAssertEqual(BarricadeEffect(wave: 1).maxHP, 500)
        XCTAssertEqual(BarricadeEffect(wave: 1, classMult: PlayerClass.builder.def.barricadeMult).maxHP, 600)
        XCTAssertGreaterThan(BarricadeEffect(wave: 60, classMult: PlayerClass.builder.def.barricadeMult).maxHP, 600)
        let wall = BarricadeEffect(wave: 1)
        let parent = SKNode()
        parent.addChild(wall)
        BarricadeEffect.active = [wall]
        wall.receiveHit(499)
        XCTAssertFalse(wall.isBroken)
        wall.receiveHit(1)
        XCTAssertTrue(wall.isBroken)
        XCTAssertTrue(BarricadeEffect.active.isEmpty)
        XCTAssertNil(wall.physicsBody)
    }

    /// Враг упёрся в баррикаду, а герой далеко — удар идёт по баррикаде; бесплотный её не трогает
    func testEnemyHitsBarricadeWhenHeroIsOutOfReach() {
        let player = PlayerEntity(playerClass: nil, weapon: .starting)
        player.position = CGPoint(x: 1000, y: 0)
        let wall = BarricadeEffect(wave: 1)
        wall.position = .zero
        BarricadeEffect.active = [wall]
        let grunt = EnemyEntity(type: .basic, target: player)
        grunt.position = CGPoint(x: 50, y: -10)   // край тела ≈ 12 pt от врага
        grunt.component(ofType: MeleeAttackComponent.self)?.update(deltaTime: 0.1)
        XCTAssertLessThan(wall.hp, wall.maxHP)
        XCTAssertEqual(player.hp, player.maxHP)

        let before = wall.hp
        let ghost = EnemyEntity(type: .ethereal, target: player)
        ghost.position = CGPoint(x: 50, y: -10)
        ghost.component(ofType: MeleeAttackComponent.self)?.update(deltaTime: 0.1)
        XCTAssertEqual(wall.hp, before)
    }
}

/// Настройки на трёх вкладках (GENERAL, SCREEN, AIM): на малом iPhone (667×375) и на iPad строки не заходят на BACK и вкладки
class SettingsLayoutTests: XCTestCase {
    /// Кнопка языка целиком на экране, в том числе на iPad стоя
    func testLanguageButtonStaysOnScreen() {
        defer { Localization.choice = nil }
        for language in Language.allCases {
        Localization.choice = language
        for size in [CGSize(width: 667, height: 375), CGSize(width: 956, height: 440), CGSize(width: 744, height: 1133),
                     CGSize(width: 1133, height: 744), CGSize(width: 834, height: 1210), CGSize(width: 1032, height: 1376)] {
            let panel = SettingsPanel(sceneSize: size, languagePicker: true)
            let half = CGSize(width: size.width / 2 / panel.xScale, height: size.height / 2 / panel.yScale)
            let title = panel.children.first { ($0 as? SKLabelNode)?.fontSize == 40 }
            XCTAssertGreaterThan(title?.frame.minX ?? -.infinity, -half.width, "\(size)")
            for button in panel.children.compactMap({ $0 as? GameButton }) {
                if let title { XCTAssertFalse(button.calculateAccumulatedFrame().intersects(title.frame), "\(size) заголовок") }
                let frame = button.calculateAccumulatedFrame()
                XCTAssertLessThanOrEqual(abs(frame.midX) + frame.width / 2, half.width + 1, "\(size)")
                XCTAssertLessThanOrEqual(abs(frame.midY) + frame.height / 2, half.height + 1, "\(size)")
            }
        }
        }
    }

    func testRowsStayBetweenTabsAndBack() {
        for size in [CGSize(width: 667, height: 375), CGSize(width: 956, height: 440), CGSize(width: 834, height: 1210)] {
            let panel = SettingsPanel(sceneSize: size)
            let buttons = panel.children.compactMap { $0 as? GameButton }
            guard let back = buttons.min(by: { $0.position.y < $1.position.y }),
                  let tab = buttons.max(by: { $0.position.y < $1.position.y }) else { return XCTFail("нет кнопок") }
            let backTop = back.calculateAccumulatedFrame().maxY
            let tabBottom = tab.calculateAccumulatedFrame().minY
            let pages = panel.children.filter { type(of: $0) == SKNode.self }
            XCTAssertEqual(pages.count, 3)
            for page in pages {
                for node in page.children {
                    var frame = node.frame
                    // Полоса громкости: у картинки прозрачные поля 10% сверху и 12% снизу
                    if let sprite = node as? SKSpriteNode, sprite.size.width > sprite.size.height * 3 {
                        frame = CGRect(x: frame.minX, y: frame.minY + frame.height * 0.124,
                                       width: frame.width, height: frame.height * 0.776)
                    }
                    XCTAssertGreaterThan(frame.minY, backTop, "\(size) \(node)")
                    XCTAssertLessThan(frame.maxY, tabBottom, "\(size) \(node)")
                }
            }
        }
    }
}

/// Бестиарий на экранах разных размеров и языках: описание каждого вида влезает в карточку;
/// пауза из четырёх кнопок не уходит за край низкого iPhone; престиж до обновления — все знакомы
class BestiaryLayoutTests: XCTestCase {
    private var savedChoice: Language?

    override func setUp() {
        super.setUp()
        savedChoice = Localization.choice
    }

    override func tearDown() {
        Localization.choice = savedChoice
        super.tearDown()
    }

    func testEveryDescriptionFits() {
        for language in Language.allCases {
            Localization.choice = language
            for size in [CGSize(width: 667, height: 375), CGSize(width: 956, height: 440), CGSize(width: 744, height: 1133)] {
                let scene = CollectionScene(size: size)
                scene.tab = .bestiary
                scene.didMove(to: SKView(frame: CGRect(origin: .zero, size: size)))
                for entry in Bestiary.all {
                    scene.select(entry)
                    XCTAssertFalse(scene.detailOverflow, "\(language) \(size) \(entry.id)")
                }
            }
        }
    }

    /// Врагов в пакете стало больше — описание всё равно помещается: столбцов в вертикальной сетке столько, сколько нужно
    func testDescriptionFitsWithMoreEntries() {
        for language in Language.allCases {
            Localization.choice = language
            for size in [CGSize(width: 667, height: 375), CGSize(width: 744, height: 1133)] {
                for count in [36, 37, 40, 50] where count >= Bestiary.all.count {
                    let scene = CollectionScene(size: size)
                    scene.tab = .bestiary
                    scene.entries = (0..<count).map { Bestiary.all[$0 % Bestiary.all.count] }
                    scene.didMove(to: SKView(frame: CGRect(origin: .zero, size: size)))
                    XCTAssertEqual(scene.focusAreas.count, count)
                    for entry in Bestiary.all {
                        scene.select(entry)
                        XCTAssertFalse(scene.detailOverflow, "\(language) \(size) \(count) \(entry.id)")
                    }
                }
            }
        }
    }

    func testPauseButtonsStayOnScreen() {
        for size in [CGSize(width: 667, height: 375), CGSize(width: 956, height: 440), CGSize(width: 834, height: 1210)] {
            let pause = PauseOverlay(sceneSize: size)
            let bounds = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
            let buttons = pause.children.compactMap { $0 as? GameButton }.filter { $0.label?.text != "DEV" }
            XCTAssertEqual(buttons.count, 4)
            for button in buttons {
                let frame = button.calculateAccumulatedFrame().applying(CGAffineTransform(scaleX: pause.xScale, y: pause.yScale))
                XCTAssertTrue(bounds.contains(frame), "\(size) \(button.label?.text ?? "")")
            }
        }
    }

    /// Окна «усиления пропадут» («Волна заново», Арсенал после босса, главное меню из паузы): все 12 значков
    /// (с «×3») в ряд между текстом и кнопками, в пределах экрана, на всех языках
    func testRestartWarningFitsEveryBoost() {
        let icons = RunPerk.allCases.map { (name: $0.icon, count: 3) }
        for language in Language.allCases {
            Localization.choice = language
            let variants = [(L("RESTART WAVE"), L("RESTART")), (L("GO TO ARMORY"), L("ARMORY")), (L("MAIN MENU"), L("CONFIRM"))]
            let sizes = [CGSize(width: 667, height: 375), CGSize(width: 956, height: 440), CGSize(width: 834, height: 1210)]
            for size in sizes { for (title, confirmTitle) in variants {
                let confirm = ConfirmOverlay(sceneSize: size, title: title,
                                             message: L("Boosts of this run will be lost"),
                                             confirmTitle: confirmTitle, icons: icons)
                let titleLabel = confirm.children.compactMap { $0 as? SKLabelNode }.first { $0.text == title }!
                XCTAssertLessThan(titleLabel.frame.width, size.width - 20, "\(language) \(size) \(title)")
                let row = confirm.children.filter { $0.name == "confirmIcon" }
                XCTAssertEqual(row.count, RunPerk.allCases.count, "\(language) \(size)")
                let rowFrame = row.map { $0.calculateAccumulatedFrame() }.reduce(CGRect.null) { $0.union($1) }
                let labels = confirm.children.compactMap { $0 as? SKLabelNode }
                let buttons = confirm.children.compactMap { $0 as? GameButton }
                XCTAssertEqual(buttons.count, 2)
                let message = labels.first { $0.text == L("Boosts of this run will be lost") }!
                XCTAssertGreaterThan(message.frame.minY, rowFrame.maxY, "\(language) \(size)")
                let halfWidth = confirm.sceneSize.width / 2
                for button in buttons {
                    let frame = button.calculateAccumulatedFrame()
                    XCTAssertLessThan(frame.maxY, rowFrame.minY, "\(language) \(size)")
                    XCTAssertTrue(frame.minX > -halfWidth && frame.maxX < halfWidth, "\(language) \(size) \(button.label?.text ?? "")")
                }
                XCTAssertGreaterThan(rowFrame.minX, -halfWidth + 10, "\(language) \(size)")
                XCTAssertLessThan(rowFrame.maxX, halfWidth - 10, "\(language) \(size)")
                XCTAssertLessThan(message.frame.width, confirm.sceneSize.width, "\(language) \(size)")
            } }
        }
    }

    /// Каждое препятствие всех биомов твёрдое там, где нарисовано. 19.12.2026: сквозь разрушенную стену,
    /// барьер орды и мавзолей ходили — SKPhysicsBody(texture:) не строил им тело. Тело есть, закрывает
    /// не меньше 80% непрозрачных точек, мало выходит в пустоту, прямоугольников немного, физика его находит
    func testEveryObstacleIsSolidWhereItIsDrawn() {
        var seen = Set<String>()
        for biome in Biome.all {
            for item in biome.obstacles where seen.insert("\(item.name)@\(item.scale)").inserted {
                let texture = AssetStore.texture(.obstacles, item.name)
                let size = CGSize(width: texture.size().width * item.scale * EnemyType.worldScale,
                                  height: texture.size().height * item.scale * EnemyType.worldScale)
                let image = texture.cgImage()
                let rects = PropsManager.solidRects(image, size: size)
                XCTAssertFalse(rects.isEmpty, item.name)
                XCTAssertLessThanOrEqual(rects.count, 60, item.name)

                let w = image.width, h = image.height
                var rgba = [UInt8](repeating: 0, count: w * h * 4)
                let ctx = CGContext(data: &rgba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                var opaque = 0, covered = 0, clear = 0, outside = 0
                for py in stride(from: 0, to: h, by: max(1, h / 60)) {
                    for px in stride(from: 0, to: w, by: max(1, w / 60)) {
                        // Строка 0 буфера — верх картинки, у узла y вверх
                        let point = CGPoint(x: (CGFloat(px) + 0.5) / CGFloat(w) * size.width - size.width / 2,
                                            y: size.height / 2 - (CGFloat(py) + 0.5) / CGFloat(h) * size.height)
                        let inside = rects.contains { $0.contains(point) }
                        let alpha = rgba[(py * w + px) * 4 + 3]
                        if alpha >= 128 { opaque += 1; if inside { covered += 1 } }
                        if alpha == 0 { clear += 1; if inside { outside += 1 } }
                    }
                }
                XCTAssertGreaterThanOrEqual(Double(covered) / Double(max(1, opaque)), 0.8, item.name)
                XCTAssertLessThanOrEqual(Double(outside) / Double(max(1, clear)), 0.3, item.name)

                let scene = SKScene(size: CGSize(width: 2000, height: 2000))
                let node = SKSpriteNode(texture: texture, size: size)
                node.position = CGPoint(x: 1000, y: 1000)
                node.physicsBody = PropsManager.body(for: item.name, texture: texture, size: size)
                XCTAssertNotNil(node.physicsBody, item.name)
                XCTAssertEqual(node.physicsBody?.categoryBitMask, GameConfig.Physics.obstacle, item.name)
                scene.addChild(node)
                for rect in rects {
                    let hit = scene.physicsWorld.body(at: CGPoint(x: 1000 + rect.midX, y: 1000 + rect.midY))
                    XCTAssertTrue(hit?.node === node, item.name)
                }
            }
        }
    }

    /// Вкладка вещей коллекции: сетка всех вещей, подпись под ней и список сетов — на экране и не на кнопке BACK
    func testItemsTabFitsAboveBack() {
        for size in [CGSize(width: 667, height: 375), CGSize(width: 956, height: 440), CGSize(width: 744, height: 1133)] {
            let scene = CollectionScene(size: size)
            scene.tab = .items
            scene.didMove(to: SKView(frame: CGRect(origin: .zero, size: size)))
            let content = scene.content
            let back = content.children.compactMap { $0 as? GameButton }.first { $0.label?.text == L("BACK") }!
            let backFrame = back.calculateAccumulatedFrame()
            let half = CGSize(width: scene.virtualSize.width / 2, height: scene.virtualSize.height / 2)
            for node in content.children where node !== back && !(node is GameButton) && node.zPosition < 3 {
                guard node is SKShapeNode || node is SKLabelNode || node is SKSpriteNode else { continue }
                let frame = node.calculateAccumulatedFrame()
                guard frame.width > 0, frame.height > 0 else { continue }
                XCTAssertFalse(frame.intersects(backFrame), "\(size): \((node as? SKLabelNode)?.text ?? "клетка") на BACK \(frame)")
                XCTAssertTrue(frame.minY >= -half.height - 1 && frame.maxY <= half.height + 1 &&
                              frame.minX >= -half.width - 1 && frame.maxX <= half.width + 1,
                              "\(size): \((node as? SKLabelNode)?.text ?? "клетка") за краем \(frame)")
            }
        }
    }

    /// Самая быстрая сборка рывка (выносливость 5, сет сапёра с лучшим качеством, 3 «Быстрых рывка»):
    /// откат не короче неуязвимости — иначе рывки цепочкой делают героя бессмертным
    func testDashCooldownNeverChainsInvulnerability() {
        let set = EquipmentSetDef.dash
        let owner = PlayerClass(rawValue: set.targetClass ?? PlayerClass.allCases[0].rawValue)!
        let gear = [ItemType.boots, .helmet, .armor].map { ItemGenerator.make(from: set.piece($0), modifier: 1.15) }
        var stats = PlayerStatsBuilder.build(playerClass: owner, upgrades: ["endurance": 5], equipped: gear,
                                             prestige: 0, classKills: [:])
        XCTAssertLessThan(stats.dashCooldown, 1.0, "сет рывка укорачивает рывок")
        // Без прокачки: откат × (1 + рывок сапог и шлема + бонус двух вещей) — бонус сета доходит до рывка
        let plainItems = [ItemType.boots, .helmet].map { set.piece($0) }
        let plain = plainItems.map { ItemGenerator.make(from: $0, modifier: 1) }
        let none = PlayerStatsBuilder.build(playerClass: owner, upgrades: [:], equipped: [], prestige: 0, classKills: [:])
        let base = PlayerStatsBuilder.build(playerClass: owner, upgrades: [:], equipped: plain, prestige: 0, classKills: [:])
        let cut = plainItems.reduce(0) { $0 + $1.stats.dashCooldown }
            + set.bonuses.filter { $0.piecesRequired <= 2 }.reduce(0) { $0 + $1.stats.dashCooldown }
        XCTAssertLessThan(cut, 0)
        XCTAssertEqual(Double(base.dashCooldown), Double(none.dashCooldown) * (1 + cut), accuracy: 0.01)
        let quickDash = RunPerk.with("рывок быстрее") { $0.def.effect.dashCooldownMult < 1 }
        for _ in 0..<3 { quickDash.apply(to: &stats) }
        XCTAssertGreaterThanOrEqual(stats.dashCooldown, PlayerStats.dashInvulnerability + 0.1)
    }

    func testPrestigeBeforeUpdateKnowsEveryone() throws {
        var old = ProgressionData()
        old.prestige = 1
        old.maxWaveReached = 5
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
        json.removeValue(forKey: "bestiarySeen")
        let decoded = try JSONDecoder().decode(ProgressionData.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(Set(decoded.bestiarySeen), Set(Bestiary.all.map(\.id)))
    }
}
