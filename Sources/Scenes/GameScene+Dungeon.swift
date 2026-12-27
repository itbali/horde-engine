import SpriteKit

/// Мини-карта, в которой сейчас герой (`encounters.json` → `dungeons`)
final class Dungeon {
    /// Что осталось на поверхности: снято со сцены, волна ждёт. Вернётся всё как было
    struct Surface {
        let biome: Biome
        let props: PropsManager
        let hero: CGPoint
        let enemies: [EnemyEntity]
        let bosses: [BossEntity]
        let effects: [WorldEffect]
        let puddles: [ToxicCloudHazard]
        let slicks: [IceSlickHazard]
        var drops: [DropEntity]

        var nodes: [SKNode] { enemies + bosses + effects.map { $0 as SKNode } + drops }
    }

    let def: DungeonDef
    var surface: Surface
    var floor = 0
    var plan: DungeonDef.Plan
    var arena = CGRect.zero
    /// Стены и тьма вокруг
    var frame: SKNode?
    var spawned = 0
    var spawnTimer: TimeInterval = 0
    var bossOut = false
    var isCleared = false
    /// Ходы зачищенного этажа: глубже и наверх
    var exits: [(node: EncounterNode, deeper: Bool)] = []
    var dwell: TimeInterval = 0
    /// Что дадут за этот этаж — для строки задачи; освежается вместе с подписями ходов
    var reward: String?
    var signTimer: TimeInterval = 0

    init(def: DungeonDef, plan: DungeonDef.Plan, surface: Surface) {
        self.def = def
        self.plan = plan
        self.surface = surface
    }

    /// Дальше этого от героя — другое место: поверхность или прежний этаж
    static let far: CGFloat = 20_000

    /// Площадки этажей — далеко от поверхности и друг от друга: оставшиеся там взрывы, лучи и метки ударов до героя не достанут
    func center(ofFloor n: Int) -> CGPoint {
        CGPoint(x: surface.hero.x + CGFloat(n % 2) * 2 * Self.far, y: surface.hero.y + 3 * Self.far)
    }

    /// Точка внутри стен
    func hold(_ point: CGPoint, inset: CGFloat) -> CGPoint {
        let r = arena.insetBy(dx: inset, dy: inset)
        return CGPoint(x: min(r.maxX, max(r.minX, point.x)), y: min(r.maxY, max(r.minY, point.y)))
    }
}

/// Мини-карты: спуск, бой на этаже, выбор «глубже или наверх», возвращение в ту же волну
extension GameScene {
    /// Сколько стоять у хода: дольше, чем у сундука, — случайно, посреди боя, не уйдёшь
    static let portalDwell: TimeInterval = 1.2
    private static let exitRadius: CGFloat = 80

    // MARK: Вниз и наверх

    /// Герой уходит в мини-карту: враги, добыча и турели поверхности снимаются со сцены, волна замирает
    func enterDungeon(_ id: String) {
        guard dungeon == nil, let def = GameContent.current.encounters?.dungeons?.first(where: { $0.id == id }),
              let map = Biome.named(def.map), let plan = def.plan(1) else { return }
        let surface = Dungeon.Surface(biome: biome, props: props, hero: player.position, enemies: enemies, bosses: bosses, effects: worldEffects,
                                      puddles: poisonPuddles, slicks: iceSlicks, drops: drops)
        surface.nodes.forEach { $0.removeFromParent() }
        (enemies, bosses, drops, worldEffects, poisonPuddles, iceSlicks) = ([], [], [], [], [], [])
        dungeon = Dungeon(def: def, plan: plan, surface: surface)
        show(map)
        descend(to: 1)
    }

    private func show(_ map: Biome) {
        biome = map
        waves.enemyWeights = map.enemies ?? [:]
        background.setBiome(map.name)
        ambience.apply(biome: map.name)
    }

    func descend(to floor: Int) {
        guard let d = dungeon, let plan = d.def.plan(floor), let look = d.def.floor(floor) else { return }
        dropFloor(d)
        (d.floor, d.plan, d.spawned, d.bossOut, d.isCleared, d.dwell) = (floor, plan, 0, false, false, 0)
        // Герой успевает осмотреться
        d.spawnTimer = 0.8
        let center = d.center(ofFloor: floor), size = d.def.area
        d.arena = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
        props = PropsManager(biome: biome, worldNode: worldNode, plot: .init(
            area: d.arena, clear: center, obstacles: look.obstacles ?? 4, props: look.props ?? 6, crates: look.crates ?? 1,
            seed: RunSeed.generatorValue(run.seed, "dungeon", waves.wave * 1000 + floor)))
        wire(props)
        let frame = Self.walls(around: d.arena, texture: d.def.wall.map { AssetStore.texture(.encounters, $0) })
        worldNode.addChild(frame)
        d.frame = frame
        moveHero(to: center)
        if refreshField() { runChanged(healing: false) }
        refreshSigns(d)
        hud.showBanner(d.def.floorBanner(floor), color: DialogOverlay.gold, duration: 1.8)
        if floor == 1, let details = d.def.field?.details {
            hud.showToast(texture: d.def.field?.icon.flatMap(UIIcon.texture), text: L(details), seconds: 3.5)
        }
    }

    /// Прежний этаж: стены, предметы, турели и недобитая стрельба остаются позади
    private func dropFloor(_ d: Dungeon) {
        clearShots()
        d.exits.forEach { $0.node.removeFromParent() }
        d.exits = []
        d.frame?.removeFromParent()
        d.frame = nil
        if props !== d.surface.props { props.removeAll() }
        let gone: [SKNode] = enemies + bosses + worldEffects.map { $0 as SKNode }
        BarricadeEffect.active.removeAll { wall in gone.contains { $0 === wall } }
        gone.forEach { $0.removeFromParent() }
        (enemies, bosses, worldEffects, poisonPuddles, iceSlicks) = ([], [], [], [], [])
    }

    /// Наверх: поверхность — как была, рядом с героем — передышка. `quiet` — без баннера и отметок (отладка сменила волну)
    func leaveDungeon(quiet: Bool = false) {
        guard let d = dungeon else { return }
        dropFloor(d)
        dungeon = nil
        props = d.surface.props
        show(d.surface.biome)
        d.surface.nodes.forEach { worldNode.addChild($0) }
        (enemies, bosses, worldEffects) = (d.surface.enemies, d.surface.bosses, d.surface.effects)
        (poisonPuddles, iceSlicks) = (d.surface.puddles, d.surface.slicks)
        // Неподобранное внизу герой забрал с собой
        let carried = drops
        moveHero(to: d.surface.hero)
        drops = d.surface.drops + carried
        if refreshField() { runChanged(healing: false) }
        for enemy in enemies where hypot(enemy.position.x - player.position.x, enemy.position.y - player.position.y) < 280 {
            enemy.receiveStatus(.stun, duration: 1.5)
        }
        let isDeepest = d.isCleared && d.floor >= d.def.floors.count
        #if DEBUG
        Bench.encounter = isDeepest ? "won" : "lost"
        #endif
        if !quiet {
            if tracksTelemetry, let e = encounter { Telemetry.encounter(e.def.id, result: isDeepest ? "won" : "left", wave: waves.wave, floor: d.floor) }
            hud.showBanner(L("Wave %d", waves.wave), duration: 1.5)
        }
        removeEncounter()
        saveRun()
    }

    /// Герой и камера сразу на новом месте; добыча с пола — с ним
    private func moveHero(to point: CGPoint) {
        player.position = point
        player.physicsBody?.velocity = .zero
        player.invulnerableRemaining = max(player.invulnerableRemaining, 1.5)
        companion?.join(player)
        for drop in drops { drop.position = CGPoint(x: point.x + .random(in: -40...40), y: point.y + .random(in: -40...40)) }
        cameraNode.position = point
        background.update(visibleRect: cameraVisibleRect())
        // Смена места — из темноты, а не рывком
        let veil = SKSpriteNode(color: .black, size: CGSize(width: size.width * 1.2, height: size.height * 1.2))
        veil.zPosition = GameConfig.Z.hud - 5
        cameraNode.addChild(veil)
        veil.run(.sequence([.wait(forDuration: 0.12), .fadeOut(withDuration: 0.45), .removeFromParent()]))
        SFXManager.shared.play(.ability, volume: 0.6)
        Haptics.medium()
    }

    /// Стены по краю: толстые тела, чтобы их не проскочили, тьма снаружи и картинка пакета вдоль края. Верхняя стена — дальняя:
    /// она позади бойцов, иначе герой у края уходил бы под неё по грудь; остальные — поверх
    static func walls(around arena: CGRect, texture: SKTexture?) -> SKNode {
        let root = SKNode(), thick: CGFloat = 200, dark: CGFloat = 3000
        let front = GameConfig.Z.walls, back = GameConfig.Z.backWall
        let sides: [(rect: CGRect, shade: CGRect, z: CGFloat)] = [
            (CGRect(x: arena.minX - thick, y: arena.maxY, width: arena.width + 2 * thick, height: thick),
             CGRect(x: arena.minX - dark, y: arena.maxY, width: arena.width + 2 * dark, height: dark), back),
            (CGRect(x: arena.minX - thick, y: arena.minY - thick, width: arena.width + 2 * thick, height: thick),
             CGRect(x: arena.minX - dark, y: arena.minY - dark, width: arena.width + 2 * dark, height: dark), front),
            (CGRect(x: arena.minX - thick, y: arena.minY, width: thick, height: arena.height),
             CGRect(x: arena.minX - dark, y: arena.minY, width: dark, height: arena.height), front),
            (CGRect(x: arena.maxX, y: arena.minY, width: thick, height: arena.height),
             CGRect(x: arena.maxX, y: arena.minY, width: dark, height: arena.height), front),
        ]
        for side in sides {
            let wall = SKNode()
            wall.position = CGPoint(x: side.rect.midX, y: side.rect.midY)
            let body = SKPhysicsBody(rectangleOf: side.rect.size)
            body.isDynamic = false
            body.categoryBitMask = GameConfig.Physics.obstacle
            wall.physicsBody = body
            root.addChild(wall)
            let shade = SKSpriteNode(color: SKColor(red: 0.03, green: 0.025, blue: 0.03, alpha: 1), size: side.shade.size)
            shade.position = CGPoint(x: side.shade.midX, y: side.shade.midY)
            shade.zPosition = side.z - 1
            root.addChild(shade)
        }
        guard let texture else { return root }
        let height: CGFloat = 130, width = height * texture.size().width / max(1, texture.size().height)
        /// `along` — размер картинки вдоль края: в ряду это ширина, в столбике высота, иначе широкая картинка оставит щели
        func row(from a: CGPoint, to b: CGPoint, along: CGFloat, z: CGFloat = front) {
            let count = max(2, Int((hypot(b.x - a.x, b.y - a.y) / (along * 0.8)).rounded(.up)))
            for i in 0...count {
                let t = CGFloat(i) / CGFloat(count)
                let node = SKSpriteNode(texture: texture, size: CGSize(width: width, height: height))
                node.position = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                node.xScale = i % 2 == 0 ? 1 : -1
                node.zPosition = z
                root.addChild(node)
            }
        }
        let edge = arena.insetBy(dx: -width * 0.3, dy: -height * 0.3)
        row(from: CGPoint(x: edge.minX, y: edge.maxY), to: CGPoint(x: edge.maxX, y: edge.maxY), along: width, z: back)
        row(from: CGPoint(x: edge.minX, y: edge.minY), to: CGPoint(x: edge.minX, y: edge.maxY), along: height)
        row(from: CGPoint(x: edge.maxX, y: edge.minY), to: CGPoint(x: edge.maxX, y: edge.maxY), along: height)
        row(from: CGPoint(x: edge.minX, y: edge.minY), to: CGPoint(x: edge.maxX, y: edge.minY), along: width)
        return root
    }

    // MARK: Кадр

    func updateDungeon(_ dt: TimeInterval) {
        guard let d = dungeon else { return }
        d.signTimer -= dt
        if d.signTimer <= 0 { refreshSigns(d) }
        guard !d.isCleared else {
            d.exits.forEach { settleSign($0.node) }
            checkExits(d, dt)
            return
        }
        d.spawnTimer -= dt
        if d.spawned < d.plan.enemies, d.spawnTimer <= 0, enemies.count < min(d.plan.maxAlive, waves.maxAlive) {
            d.spawnTimer = d.plan.every
            // Элита — под конец: сначала разогрев
            let elite = d.spawned >= d.plan.enemies - d.plan.elites
            d.spawned += 1
            if let enemy = waves.extraEnemy(target: player, elite: elite, levels: d.plan.levels) {
                enemy.position = dungeonSpot(d, away: 300, clear: 40)
                enemy.wantsEmerge = true
                register(enemy)
            }
        }
        if let id = d.plan.boss, !d.bossOut, d.spawnTimer <= 0 || d.plan.enemies > 0, d.spawned * 2 >= d.plan.enemies, let type = BossType(rawValue: id) {
            d.bossOut = true
            spawnBoss(type, levels: d.plan.levels, at: dungeonSpot(d, away: 380, clear: 90))
        }
        if d.spawned >= d.plan.enemies, d.plan.boss == nil || d.bossOut, bosses.isEmpty, enemies.isEmpty { clearFloor(d) }
    }

    /// Свободная точка этажа не ближе `away` к герою (не нашлось — самая дальняя из проверенных)
    private func dungeonSpot(_ d: Dungeon, away: CGFloat, clear: CGFloat) -> CGPoint {
        let area = d.arena.insetBy(dx: clear + 20, dy: clear + 20)
        var best = (point: d.hold(CGPoint(x: player.position.x + away, y: player.position.y), inset: clear), distance: CGFloat(0))
        for _ in 0..<40 {
            let p = CGPoint(x: .random(in: area.minX...area.maxX), y: .random(in: area.minY...area.maxY))
            guard !props.isBlocked(p, radius: clear) else { continue }
            let distance = hypot(p.x - player.position.x, p.y - player.position.y)
            if distance >= away { return p }
            if distance > best.distance { best = (p, distance) }
        }
        return best.point
    }

    private func clearFloor(_ d: Dungeon) {
        d.isCleared = true
        hud.showBanner(L("FLOOR CLEARED!"), color: DialogOverlay.green, duration: 1.8)
        var rng = run.dice("floor", wave: waves.wave)
        for line in grant(d.def.floor(d.floor)?.reward, source: "dungeon", using: &rng) {
            hud.showToast(texture: line.icon, text: line.text, seconds: 2.6)
        }
        SFXManager.shared.play(.levelup)
        Haptics.success()
        if tracksTelemetry, let e = encounter { Telemetry.encounter(e.def.id, result: "floor", wave: waves.wave, floor: d.floor) }
        // Ходы по обе стороны от героя, но не под ним: выбор — шаг, а не случайность
        let goesDeeper = d.def.plan(d.floor + 1) != nil
        addExit(d, sprite: d.def.exit, side: -1, deeper: false)
        if goesDeeper, let down = d.def.down { addExit(d, sprite: down, side: 1, deeper: true) }
        refreshSigns(d)
        hud.showToast(texture: nil, text: goesDeeper ? L("Go deeper or leave with the loot") : L("This is the bottom: leave with the loot"), seconds: 3.5)
        saveRun()
    }

    private func addExit(_ d: Dungeon, sprite: String, side: CGFloat, deeper: Bool) {
        let node = EncounterNode(sprite: sprite, height: 110, solid: false, ring: Self.exitRadius)
        let base = d.arena
        let wish = CGPoint(x: base.midX + side * 220, y: base.midY)
        // Место поближе к задуманному: свободно, не у героя и не у другого хода
        var spots: [CGPoint] = [wish]
        for ring in 1...5 { for k in 0..<12 {
            let a = CGFloat(k) * .pi / 6, r = CGFloat(ring) * 90
            spots.append(CGPoint(x: wish.x + cos(a) * r, y: wish.y + sin(a) * r))
        } }
        let taken = [player.position] + d.exits.map(\.node.position)
        spots = spots.filter { p in
            base.insetBy(dx: 90, dy: 90).contains(p) && !props.isBlocked(p, radius: 60) && !taken.contains { hypot($0.x - p.x, $0.y - p.y) < 2 * Self.exitRadius }
        }
        // Лучше там, где подписи двух ходов не налезут друг на друга: бок о бок или один выше другого
        let apart = signWidth + 30
        node.position = spots.first { p in d.exits.allSatisfy { abs($0.node.position.x - p.x) >= apart || abs($0.node.position.y - p.y) >= 460 } }
            ?? spots.first ?? d.hold(wish, inset: 90)
        worldNode.addChild(node)
        d.exits.append((node, deeper))
    }

    // MARK: Что обещано

    /// Подписи ходов: оба видны целиком, когда герой между ними, даже на узком экране
    var signWidth: CGFloat { min(400, max(260, size.width * cameraZoom - 2 * 220 - 20)) }

    /// Ход у края экрана: подпись — ниже плашек и кнопок HUD, но не на герое
    func settleSign(_ node: EncounterNode) {
        let middle = cameraNode.position, reach = node.sign?.reach ?? 0, x = node.position.x - middle.x
        let depth = hud.depth(over: (x - reach) / cameraZoom ... (x + reach) / cameraZoom)
        // Герой сбоку от подписи — пусть спускается и ниже его головы
        let beside = max(0, abs(x) - reach - 30)
        node.placeSign(above: middle.y + 75 - beside * 6, below: middle.y + (size.height / 2 - depth - 4) * cameraZoom)
    }

    /// Обещания пересчитываются на ходу: взял посреди этажа усиление на монеты — выросли и они
    private func refreshSigns(_ d: Dungeon) {
        d.signTimer = 0.25
        d.reward = promise(d.def.floor(d.floor)?.reward)
        for exit in d.exits { exit.node.setSign(exit.deeper ? downSign(d) : upSign, width: signWidth) }
    }

    private var upSign: [WorldSign.Line] {
        [.init(text: L("LEAVE"), color: DialogOverlay.green, isTitle: true), .init(text: L("The wave will go on"))]
    }

    /// Ход вниз: который этаж, что за него дадут и кто там. Ниже дна — честно, что нового не будет
    private func downSign(_ d: Dungeon) -> [WorldSign.Line] {
        let next = d.floor + 1, look = d.def.floor(next)
        var lines: [WorldSign.Line] = [.init(text: L("DEEPER"), color: DialogOverlay.red, isTitle: true)]
        if next > d.def.floors.count, look?.reward != nil {
            lines.append(.init(text: L("Bottom passed: enemies get stronger, same reward")))
        } else {
            lines.append(.init(text: ([d.def.floorTitle(next)] + [promise(look?.reward)].compactMap { $0 }).joined(separator: ": ")))
        }
        if let boss = look?.boss.flatMap(BossType.init(rawValue:)) {
            lines.append(.init(text: L("MINI-BOSS: %@", boss.title), color: SKColor(red: 1, green: 0.65, blue: 0.3, alpha: 1)))
        }
        return lines
    }

    /// Вход на поверхности: сколько этажей и что на дне — пока герой решает, спускаться ли
    func entranceLines(_ id: String?) -> [String] {
        guard let def = GameContent.current.encounters?.dungeons?.first(where: { $0.id == id }) else { return [] }
        let count = def.floors.count
        return [count > 1 ? L("Floors: %d", count) : L("One floor")]
            + [promise(def.floors.last?.reward)].compactMap { $0 }.map { L("At the bottom: %@", $0) }
    }

    private func checkExits(_ d: Dungeon, _ dt: TimeInterval) {
        guard let near = d.exits.first(where: { hypot($0.node.position.x - player.position.x, $0.node.position.y - player.position.y) <= Self.exitRadius }) else {
            d.dwell = 0
            d.exits.forEach { $0.node.setRing(progress: 0) }
            return
        }
        d.dwell += dt
        near.node.setRing(progress: CGFloat(d.dwell / Self.portalDwell))
        guard d.dwell >= Self.portalDwell else { return }
        if near.deeper { descend(to: d.floor + 1) } else { leaveDungeon() }
    }

    /// После физики: никто не вышел за стены — ни рывком, ни прыжком, ни отбрасыванием
    func holdDungeon() {
        guard let d = dungeon else { return }
        func keep(_ node: SKNode, _ inset: CGFloat) {
            let p = d.hold(node.position, inset: inset)
            if p != node.position { node.position = p }
        }
        keep(player, 26)
        enemies.forEach { keep($0, 16) }
        bosses.forEach { keep($0, 40) }
        drops.forEach { keep($0, 24) }
    }

    /// Появившееся с опозданием (яйцо матки, поднятый мертвец, ящик) — там, где героя уже нет?
    func isElsewhere(_ point: CGPoint) -> Bool {
        hypot(point.x - player.position.x, point.y - player.position.y) > Dungeon.far
    }
}
