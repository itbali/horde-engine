import SpriteKit
import XCTest
@testable import HordeEngine

/// Огонь, яд, иней и глыба льда поверх врага (`StatusOverlay`). Картинки — любой зацикленный эффект пакета, под которым
/// запущены тесты: свои `status_*` пакету не обязательны
final class StatusOverlayTests: XCTestCase {
    private var view: SKView!
    private var scene: GameScene!
    private var time: TimeInterval = 1

    private static let suffixes: [StatusKind: String] = [.burn: "_fire", .poison: "_poison", .slow: "_ice", .frozen: "_frozen"]
    private static func hasOwnArt(_ type: EnemyType, _ kind: StatusKind) -> Bool {
        let name = type.art + suffixes[kind]!
        return EnemyAnimatorComponent.frameSet(enemy: name) != nil
            || AssetStore.optionalTexture(subdirectory: "enemies", name) != nil
    }
    /// Вид без единого статусного кадра и без невосприимчивости
    private var plain: EnemyType {
        PackPick.first("враг без статусных кадров", in: EnemyType.allCases) { type in
            type.def.immune.isEmpty && type.def.special == nil && !Self.suffixes.keys.contains { Self.hasOwnArt(type, $0) }
        }
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        let stand = try XCTUnwrap(AssetStore.folderNames("effects").first {
            (VFX.frames($0)?.textures("play").count ?? 0) > 2 && VFX.frames($0)?.animations["play"] != nil
        }, "в пакете нет покадрового эффекта")
        StatusOverlay.effect = { _ in stand }
        ProgressionStore.data.tutorialComplete = true
        view = SKView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
        scene = GameScene(size: view.bounds.size, startWave: 1)
        view.presentScene(scene)
        if scene.player == nil { scene.didMove(to: view) }
        scene.waves.debugHold = true
        scene.godMode = true
        scene.player.weapon.targetProvider = { [] }
        scene.player.weapon.fallbackTargetProvider = { [] }
        frames(1)
    }

    override func tearDown() {
        StatusOverlay.effect = StatusOverlay.defaultEffect
        StatusOverlay.beginFrame(area: .infinite)
        view.presentScene(nil)
        (scene, view) = (nil, nil)
        super.tearDown()
    }

    private func frames(_ count: Int, dt: TimeInterval = 1.0 / 30) {
        for _ in 0..<count { time += dt; scene.update(time) }
    }

    /// Враг в кадре, но не у ног героя
    private func enemy(_ type: EnemyType? = nil, dx: CGFloat = 300, isElite: Bool = false) -> EnemyEntity {
        let enemy = EnemyEntity(type: type ?? plain, wave: 1, target: scene.player, isElite: isElite)
        enemy.position = CGPoint(x: scene.player.position.x + dx, y: scene.player.position.y)
        enemy.statuses.dotMultiplier = 0
        scene.register(enemy)
        return enemy
    }

    private func shown(_ enemy: EnemyEntity) -> [StatusKind] { enemy.statusOverlay?.shownKinds ?? [] }

    func testComesWithTheStatusAndLeavesWithIt() throws {
        let enemy = enemy()
        frames(2)
        XCTAssertNil(enemy.statusOverlay, "без статуса на враге ничего лишнего")
        for kind in StatusOverlay.kinds {
            enemy.receiveStatus(kind, duration: 0.5)
            frames(8)
            XCTAssertEqual(shown(enemy), [kind])
            let node = try XCTUnwrap(enemy.statusOverlay?.node(kind))
            XCTAssertEqual(node.alpha, 1, "проявился")
            XCTAssertTrue(node.parent === enemy.sprite)
            XCTAssertGreaterThan(node.zPosition, 0, "перед зверем")
            frames(20)
            XCTAssertEqual(shown(enemy), [], "\(kind): статус прошёл")
            XCTAssertNil(node.parent)
        }
    }

    /// Огонь подожгли снова: тот же узел, кадры идут дальше, яркость не проваливается
    func testRenewalDoesNotRestart() throws {
        let enemy = enemy()
        enemy.receiveStatus(.burn, duration: 0.6)
        frames(8)
        let node = try XCTUnwrap(enemy.statusOverlay?.node(.burn))
        var seen = Set<ObjectIdentifier>()
        for _ in 0..<12 {
            enemy.receiveStatus(.burn, duration: 0.6)
            for _ in 0..<6 {
                frames(1)
                XCTAssertTrue(enemy.statusOverlay?.node(.burn) === node)
                XCTAssertEqual(node.alpha, 1)
                node.texture.map { _ = seen.insert(ObjectIdentifier($0)) }
            }
        }
        XCTAssertEqual(seen.count, VFX.frames(StatusOverlay.effect(.burn))?.textures("play").count, "кадры прошли весь круг")
    }

    /// Погас и тут же загорелся снова — разгорается тот же узел, второго поверх нет
    func testRelightWhileFading() throws {
        let enemy = enemy()
        enemy.receiveStatus(.burn, duration: 0.3)
        frames(8)
        let node = try XCTUnwrap(enemy.statusOverlay?.node(.burn))
        while enemy.statuses.active[.burn] != nil { frames(1) }
        frames(2)
        XCTAssertLessThan(node.alpha, 1)
        XCTAssertGreaterThan(node.alpha, 0)
        enemy.receiveStatus(.burn, duration: 1)
        frames(8)
        XCTAssertTrue(enemy.statusOverlay?.node(.burn) === node)
        XCTAssertEqual(node.alpha, 1)
        XCTAssertEqual(enemy.sprite.children.count, 1)
    }

    /// Горит, отравлен и замедлен — видно всё; замёрз — только глыба; оттаял — остальное вернулось
    func testSeveralAtOnceAndIceHidesTheRest() {
        let enemy = enemy()
        enemy.receiveStatus(.poison, duration: 5)
        enemy.receiveStatus(.burn, duration: 5)
        frames(8)
        XCTAssertEqual(shown(enemy), [.burn, .poison], "яд поверх огня")
        enemy.receiveStatus(.slow, duration: 5)
        frames(8)
        XCTAssertEqual(shown(enemy), [.slow, .burn, .poison])
        XCTAssertEqual(Set(enemy.sprite.children.map(\.zPosition)).count, 3, "у каждого свой слой")
        enemy.receiveStatus(.frozen, duration: 0.5)
        frames(10)
        XCTAssertEqual(shown(enemy), [.frozen])
        while enemy.statuses.active[.frozen] != nil { frames(1) }
        XCTAssertFalse(shown(enemy).contains(.frozen), "лёд лопнул в тот же кадр")
        frames(8)
        XCTAssertEqual(shown(enemy), [.slow, .burn, .poison])
    }

    /// Умер — пусто сразу, и от удара, и от самого огня (тик огня убивает посреди кадра врага)
    func testNothingHangsOverTheDead() {
        for byFire in [false, true] {
            let enemy = enemy()
            enemy.receiveStatus(.burn, duration: 30)
            enemy.receiveStatus(.poison, duration: 30)
            frames(8)
            XCTAssertEqual(shown(enemy), [.burn, .poison])
            if byFire {
                enemy.statuses.dotMultiplier = 1000
                frames(20)
            } else {
                enemy.takeDamage(1_000_000)
            }
            XCTAssertTrue(enemy.isDead)
            XCTAssertEqual(shown(enemy), [], byFire ? "сгорел" : "убит")
            XCTAssertTrue(enemy.sprite.children.isEmpty)
            enemy.updateComponents(deltaTime: 0.1)
            XCTAssertTrue(enemy.sprite.children.isEmpty, "на труп не возвращается")
        }
        let runaway = enemy()
        runaway.receiveStatus(.burn, duration: 30)
        frames(8)
        runaway.despawn()
        XCTAssertTrue(runaway.sprite.children.isEmpty, "сбежал")
    }

    /// Под землёй огня не видно, вылез — снова горит
    func testBurrowHidesIt() throws {
        let type = PackPick.first("землерой", in: EnemyType.allCases) { $0.def.special?.kind == .burrow }
        let special = try XCTUnwrap(type.def.special)
        let digger = enemy(type, dx: (special.min + special.max) / 2)
        digger.receiveStatus(.poison, duration: 60)
        guard !Self.hasOwnArt(type, .poison) else { throw XCTSkip("у землероя пакета свои кадры яда") }
        frames(4)
        XCTAssertEqual(shown(digger), [.poison])
        for _ in 0..<200 where !digger.isBurrowed { frames(1) }
        XCTAssertTrue(digger.isBurrowed)
        XCTAssertEqual(shown(digger), [])
        frames(3)
        XCTAssertEqual(shown(digger), [])
        digger.debugSurface()
        frames(8)
        XCTAssertFalse(digger.isBurrowed)
        XCTAssertEqual(shown(digger), [.poison])
    }

    /// Встаёт из земли — ещё без эффекта
    func testNothingWhileEmerging() {
        let enemy = EnemyEntity(type: plain, wave: 1, target: scene.player)
        enemy.position = CGPoint(x: scene.player.position.x + 300, y: scene.player.position.y)
        enemy.wantsEmerge = true
        scene.register(enemy)
        enemy.receiveStatus(.burn, duration: 30)
        XCTAssertTrue(enemy.isEmerging)
        frames(5)
        XCTAssertEqual(shown(enemy), [])
    }

    /// Повернулся: рисунок на теле и не зеркалится
    func testTurningKeepsItOnTheBody() throws {
        let enemy = enemy()
        enemy.receiveStatus(.burn, duration: 30)
        frames(8)
        let node = try XCTUnwrap(enemy.statusOverlay?.node(.burn))
        for side: CGFloat in [1, -1, 1] {
            enemy.position.x = scene.player.position.x - side * 300
            frames(1)
            XCTAssertEqual(enemy.sprite.xScale.sign, side > 0 ? .plus : .minus)
            XCTAssertEqual(enemy.sprite.xScale * node.xScale, abs(enemy.sprite.xScale), accuracy: 0.001, "рисунок не зеркалится")
            let middle = enemy.convert(CGPoint(x: node.position.x, y: 0), from: enemy.sprite).x
            XCTAssertEqual(middle, node.position.x * side, accuracy: 0.01, "середина тела — с той же стороны, что и сам зверь")
        }
    }

    /// В куче тот, кто ниже на экране, стоит впереди вместе со своим огнём — и не за боссом
    func testNearerAnimalCoversTheFireBehind() throws {
        let back = enemy(), front = enemy()
        front.position.y -= 40
        for one in [back, front] { one.receiveStatus(.burn, duration: 30); one.receiveStatus(.poison, duration: 30) }
        frames(3)
        let fire = try XCTUnwrap(back.statusOverlay?.node(.poison))
        XCTAssertGreaterThan(front.zPosition, back.zPosition + fire.zPosition)
        XCTAssertGreaterThanOrEqual(back.zPosition, GameConfig.Z.enemies)
        XCTAssertLessThan(front.zPosition + StatusOverlay.top, GameConfig.Z.enemies + 1)
    }

    /// Каждый вид: эффект шире и выше видимого тела на `cover` и стоит на линии ног; элита — крупнее
    func testFitsEverySpecies() throws {
        for type in EnemyType.allCases {
            guard let kind = StatusOverlay.kinds.first(where: { !Self.hasOwnArt(type, $0) && !type.def.immune.contains($0) }) else { continue }
            let enemy = enemy(type)
            enemy.receiveStatus(kind, duration: 30)
            enemy.updateComponents(deltaTime: 0.01)
            let node = try XCTUnwrap(enemy.statusOverlay?.node(kind), type.rawValue)
            let set = try XCTUnwrap(EnemyAnimatorComponent.frameSet(enemy: type.art), type.rawValue)
            let box = EnemyBody.box(type.art), canvas = enemy.sprite.size
            XCTAssertGreaterThan(box.width * box.height, 0.02, "\(type.rawValue): тело не нашлось")
            XCTAssertLessThanOrEqual(box.maxX, 1.001, type.rawValue)
            XCTAssertLessThanOrEqual(box.maxY, 1.001, type.rawValue)
            let cover = VFX.frames(StatusOverlay.effect(kind))?.cover ?? StatusOverlay.cover
            XCTAssertEqual(node.size.width, box.width * canvas.width * cover.width, accuracy: 0.5, type.rawValue)
            XCTAssertEqual(node.size.height, box.height * canvas.height * cover.height, accuracy: 0.5, type.rawValue)
            XCTAssertEqual(node.position.y, (box.minY - set.anchor.y) * canvas.height, accuracy: 0.5, "\(type.rawValue): низ на линии ног")
            enemy.despawn()
        }
    }

    /// Рамка тела — по непрозрачному: поля и бледная тень не в счёт
    func testBodyBoxIgnoresMargins() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 100), format: format).image { context in
            UIColor.black.withAlphaComponent(0.1).setFill()
            context.fill(CGRect(x: 0, y: 90, width: 200, height: 10))
            UIColor.red.setFill()
            context.fill(CGRect(x: 40, y: 20, width: 80, height: 70))
        }
        let box = try XCTUnwrap(EnemyBody.visible(in: try XCTUnwrap(image.cgImage)))
        XCTAssertEqual(box.minX, 0.2, accuracy: 0.03)
        XCTAssertEqual(box.maxX, 0.6, accuracy: 0.03)
        XCTAssertEqual(box.minY, 0.1, accuracy: 0.03)
        XCTAssertEqual(box.maxY, 0.8, accuracy: 0.03)
    }

    /// В пакете нет папок — на враге ничего, кроме прежней подкраски
    func testPackWithoutPicturesStaysAsItWas() {
        StatusOverlay.effect = { "no_such_effect_" + $0.rawValue }
        XCTAssertFalse(StatusOverlay.isAvailable)
        let enemy = enemy()
        enemy.receiveStatus(.burn, duration: 30)
        enemy.receiveStatus(.poison, duration: 30)
        frames(8)
        XCTAssertNil(enemy.statusOverlay)
        XCTAssertTrue(enemy.sprite.children.isEmpty)
        XCTAssertGreaterThan(enemy.sprite.colorBlendFactor, 0, "подкраска на месте")
        XCTAssertEqual(enemy.zPosition, GameConfig.Z.enemies, "и порядок врагов прежний")
    }

    /// Есть только огонь: яд — подкраской, замёрзший не горит
    func testPackWithOnePicture() {
        let stand = StatusOverlay.effect(.burn)
        StatusOverlay.effect = { $0 == .burn ? stand : "no_such_effect" }
        let enemy = enemy()
        enemy.receiveStatus(.poison, duration: 30)
        frames(4)
        XCTAssertEqual(shown(enemy), [])
        enemy.receiveStatus(.burn, duration: 30)
        frames(4)
        XCTAssertEqual(shown(enemy), [.burn])
        enemy.receiveStatus(.frozen, duration: 30)
        frames(10)
        XCTAssertEqual(shown(enemy), [])
    }

    /// У вида есть свои кадры статуса — эффекта поверх нет
    func testSpeciesWithOwnFramesKeepsThem() throws {
        var checked = 0
        for type in EnemyType.allCases {
            for kind in StatusOverlay.kinds where Self.hasOwnArt(type, kind) && !type.def.immune.contains(kind) {
                let enemy = enemy(type)
                enemy.receiveStatus(kind, duration: 30)
                frames(2)
                XCTAssertEqual(shown(enemy), [], "\(type.rawValue) \(kind)")
                enemy.despawn()
                checked += 1
            }
        }
        if checked == 0 { throw XCTSkip("в пакете нет видов со своими статусными кадрами") }
    }

    /// Сектор щита под огнём не пропадает: пока горит — поверх, погас или умер — снова под ногами
    func testShieldStaysReadable() throws {
        let type = PackPick.first("враг со щитом", in: EnemyType.allCases) { $0.def.shield }
        guard let kind = StatusOverlay.kinds.first(where: { !Self.hasOwnArt(type, $0) && !type.def.immune.contains($0) })
        else { throw XCTSkip("у щитоносца пакета свои статусные кадры") }
        let guardian = enemy(type)
        let arc = try XCTUnwrap(guardian.shieldArc)
        frames(2)
        XCTAssertLessThan(arc.zPosition, 0)
        for dies in [false, true] {
            guardian.receiveStatus(kind, duration: 0.5)
            frames(4)
            XCTAssertGreaterThan(arc.zPosition, try XCTUnwrap(guardian.statusOverlay?.node(kind)).zPosition)
            if dies { guardian.takeDamage(1_000_000) } else { frames(24) }
            XCTAssertLessThan(arc.zPosition, 0)
        }
    }

    func testBossesStayClean() {
        scene.spawnBoss(BossType.allCases[0])
        let boss = scene.bosses.last
        let before = boss?.sprite.children.count
        boss?.receiveStatus(.burn, duration: 30)
        frames(8)
        XCTAssertEqual(boss?.sprite.children.count, before)
        XCTAssertEqual(boss?.statuses.active.isEmpty, true)
    }

    /// Горит и отравлена вся толпа: эффектов не больше предела, за краем экрана их нет, освободилось место — занял другой
    func testCrowdStaysWithinTheLimit() {
        let count = StatusOverlay.limit / 2 + 10
        let crowd = (0..<count).map { enemy(dx: CGFloat($0 % 40) * 6 + 100) }
        let far = enemy(dx: 5000)
        for one in crowd + [far] {
            one.receiveStatus(.burn, duration: 60)
            one.receiveStatus(.poison, duration: 60)
        }
        frames(10)
        let total = { crowd.reduce(0) { $0 + self.shown($1).count } }
        XCTAssertEqual(total(), StatusOverlay.limit)
        XCTAssertEqual(shown(far), [], "за краем экрана")
        XCTAssertEqual(shown(crowd[count - 1]), [])
        crowd[0..<10].forEach { $0.takeDamage(1_000_000) }
        frames(10)
        XCTAssertEqual(shown(crowd[count - 1]), [.burn, .poison], "место освободилось")
    }

    /// Сколько стоит толпа: 80 врагов с двумя статусами против тех же без картинок
    func testCrowdIsCheap() {
        let crowd = (0..<80).map { enemy(dx: CGFloat($0 % 40) * 6 + 100) }
        for one in crowd {
            one.receiveStatus(.burn, duration: 600)
            one.receiveStatus(.poison, duration: 600)
        }
        frames(10)
        func cost(_ body: () -> Void) -> Double {
            (0..<5).map { _ in
                let start = CACurrentMediaTime()
                for _ in 0..<60 { body() }
                return (CACurrentMediaTime() - start) / 60 * 1000
            }.min() ?? 0
        }
        let ms = cost {
            StatusOverlay.beginFrame(area: .infinite)
            for one in crowd { one.statusOverlay?.update(one.statuses.active, isOver: true, at: one.position, dt: 1.0 / 60) }
        }
        print(String(format: "[status] 80 врагов, 160 эффектов: %.3f мс на кадр", ms))
        XCTAssertLessThan(ms, 2, "кадр при 60 к/с — 16,7 мс")
    }
}
