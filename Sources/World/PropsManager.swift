import SpriteKit

/// Препятствия и декор по бесконечному миру — как в 2.0.1/TS (chunkStore.ts): мир делится на
/// участки 2000×2000 px TS (2640 единиц мира), на каждом 7–11 объектов, из них 2–3 декора,
/// случайные места без наложений (20 попыток), пустой круг 400 px TS (528) в центре участка.
/// Случай — детерминированный от координат участка: при возврате мир выглядит так же.
/// Препятствия — с коллизией по непрозрачной части картинки (`solidRects`); декор проходим (в TS тоже).
final class PropsManager {
    /// Сторона участка: 2000 px TS × 1.32
    static let chunkSize: CGFloat = 2000 * EnemyType.worldScale
    private static let safeRadius: CGFloat = 400 * EnemyType.worldScale

    private let biome: Biome
    private weak var worldNode: SKNode?
    /// Точка, вокруг которой не ставим препятствий (герой при смене биома посреди забега)
    private let clearPoint: CGPoint?
    /// Огороженная площадка мини-карты вместо бесконечного мира: предметы ставятся один раз
    private let plot: Plot?
    private static let plotKey = BackgroundManager.GridCoord(x: 77_777, y: 77_777)

    /// Площадка `area`: сколько на ней чего; вокруг `clear` (там появится герой) препятствий нет
    struct Plot {
        let area: CGRect
        let clear: CGPoint
        let obstacles: Int
        let props: Int
        let crates: Int
        let seed: UInt64
    }
    private var placed: [BackgroundManager.GridCoord: [SKNode]] = [:]
    /// Рамки препятствий по участкам — не появляться врагам внутри
    private var blockers: [BackgroundManager.GridCoord: [CGRect]] = [:]
    /// Ловушки декора по участкам (`Biome.Item.hazard`): рамка и статус для героя
    private var hazards: [BackgroundManager.GridCoord: [(CGRect, ContentStatus)]] = [:]
    /// Контур картинки считается один раз на имя и размер, дальше — копия
    private static var bodyCache: [String: SKPhysicsBody] = [:]

    /// Целые ящики на загруженных участках (сцена бьёт по ним пулями и взрывами)
    private(set) var crates: [CrateNode] = []
    /// Срубленное дерево легло: отрезок ствола, полуширина, урон — сцена давит врагов
    var onTreeFell: ((_ from: CGPoint, _ to: CGPoint, _ halfWidth: CGFloat, _ damage: Int) -> Void)?
    private var cratesByChunk: [BackgroundManager.GridCoord: [CrateNode]] = [:]
    /// Разбитые ящики: участок грузится заново из того же зерна — без этого ящик вернулся бы
    private var brokenCrates = Set<String>()
    /// Ящик разбит: точка для лута
    var onCrateBroken: ((CGPoint) -> Void)?
    /// Ящик с лутом движка (`props/crate`): сторона ~80 px TS (DestructibleObject 80×80) × 1.32. Ставится сверх
    /// декора на каждом участке и там, где у биома запись с `lootCrate`
    private static let crateItem: Biome.Item = {
        var item = Biome.Item(name: "crate", weight: 1, scale: 0.1)
        item.lootCrate = true
        return item
    }()

    init(biome: Biome, worldNode: SKNode, clearPoint: CGPoint? = nil) {
        self.biome = biome
        self.worldNode = worldNode
        self.clearPoint = clearPoint
        plot = nil
    }

    /// Предметы мини-карты: между препятствиями и до стен остаётся проход
    init(biome: Biome, worldNode: SKNode, plot: Plot) {
        self.biome = biome
        self.worldNode = worldNode
        self.plot = plot
        clearPoint = nil
        var rng = SeededRandom(x: Int(truncatingIfNeeded: plot.seed), y: 1)
        placed[Self.plotKey] = fill(Self.plotKey, area: plot.area.insetBy(dx: 90, dy: 90), center: plot.clear, safe: 200, gap: 80,
                                    obstacles: plot.obstacles, props: plot.props, crates: plot.crates, rng: &rng, worldNode: worldNode)
        bumpVersion()
    }

    /// Убрать всё расставленное (смена биома)
    func removeAll() {
        for nodes in placed.values { nodes.forEach { $0.removeFromParent() } }
        placed.removeAll()
        blockers.removeAll()
        hazards.removeAll()
        cratesByChunk.removeAll()
        crates.removeAll()
    }

    /// Ловушка декора под точкой (ядовитая лужа, топь) — статус для героя
    func hazard(at point: CGPoint) -> ContentStatus? {
        guard !hazards.isEmpty else { return nil }
        for key in keys(around: point) {
            for (rect, status) in hazards[key] ?? [] where rect.contains(point) { return status }
        }
        return nil
    }

    /// Точка внутри препятствия (с запасом `radius`)
    func isBlocked(_ point: CGPoint, radius: CGFloat = 30) -> Bool {
        for key in keys(around: point) {
            for rect in blockers[key] ?? [] where rect.insetBy(dx: -radius, dy: -radius).contains(point) { return true }
        }
        return false
    }

    /// Участок точки и соседние
    private func keys(around point: CGPoint) -> [BackgroundManager.GridCoord] {
        if plot != nil { return [Self.plotKey] }
        let c = coord(of: point)
        return (-1...1).flatMap { dx in (-1...1).map { BackgroundManager.GridCoord(x: c.x + dx, y: c.y + $0) } }
    }

    /// Растёт при каждой загрузке/выгрузке участка — карта обхода (`NavField`) сбрасывает кэш стен.
    /// Счётчик общий на все раскладки: новая раскладка биома не начнёт с того же номера
    private(set) var version = 0
    private static var versionCounter = 0
    private func bumpVersion() {
        Self.versionCounter += 1
        version = Self.versionCounter
    }

    func update(visibleRect: CGRect) {
        guard let worldNode, plot == nil else { return }
        // Участок грузим заранее, пока он ещё за краем экрана (с запасом в получасток)
        let expanded = visibleRect.insetBy(dx: -Self.chunkSize / 2, dy: -Self.chunkSize / 2)
        let lo = coord(of: CGPoint(x: expanded.minX, y: expanded.minY))
        let hi = coord(of: CGPoint(x: expanded.maxX, y: expanded.maxY))

        var needed = Set<BackgroundManager.GridCoord>()
        for x in lo.x...hi.x {
            for y in lo.y...hi.y {
                needed.insert(BackgroundManager.GridCoord(x: x, y: y))
            }
        }
        for (key, nodes) in placed where !needed.contains(key) {
            nodes.forEach { $0.removeFromParent() }
            placed.removeValue(forKey: key)
            blockers.removeValue(forKey: key)
            hazards.removeValue(forKey: key)
            cratesByChunk.removeValue(forKey: key)
            refreshCrates()
            bumpVersion()
        }
        for key in needed where placed[key] == nil {
            placed[key] = spawnChunk(key, worldNode: worldNode)
            bumpVersion()
        }
    }

    /// Участок, в котором лежит точка; центр участка (0,0) — начало мира, где появляется герой
    private func coord(of point: CGPoint) -> BackgroundManager.GridCoord {
        BackgroundManager.GridCoord(x: Int(floor(point.x / Self.chunkSize + 0.5)),
                                    y: Int(floor(point.y / Self.chunkSize + 0.5)))
    }

    private func spawnChunk(_ key: BackgroundManager.GridCoord, worldNode: SKNode) -> [SKNode] {
        var rng = SeededRandom(x: key.x, y: key.y)
        let size = Self.chunkSize
        let origin = CGPoint(x: (CGFloat(key.x) - 0.5) * size, y: (CGFloat(key.y) - 0.5) * size)
        let center = CGPoint(x: origin.x + size / 2, y: origin.y + size / 2)
        let total = Int(rng.range(7, 11))
        let propCount = Int(rng.range(2, 3))
        return fill(key, area: CGRect(origin: origin, size: CGSize(width: size, height: size)), center: center, safe: Self.safeRadius, gap: 0,
                    obstacles: max(0, total - propCount), props: propCount, crates: nil, rng: &rng, worldNode: worldNode)
    }

    /// Расставить предметы на `area` без наложений (`gap` — ещё и с проходом между препятствиями) и не ближе `safe` к `center`.
    /// `crates` nil — ящиков 0–2, как выпадет
    private func fill(_ key: BackgroundManager.GridCoord, area: CGRect, center: CGPoint, safe: CGFloat, gap: CGFloat, obstacles: Int, props: Int,
                      crates: Int?, rng: inout SeededRandom, worldNode: SKNode) -> [SKNode] {
        var nodes: [SKNode] = []
        var taken: [CGRect] = []
        var solid: [CGRect] = []
        var traps: [(CGRect, ContentStatus)] = []
        var chunkCrates: [CrateNode] = []
        var crateIndex = 0

        func place(_ item: Biome.Item, category: AssetCategory, isObstacle: Bool) {
            // Ящик с лутом из списка декора (`lootCrate`) — разрушаемый, своего размера
            let isCrate = item.lootCrate
            let item = isCrate ? Self.crateItem : item
            let texture = AssetStore.texture(category, item.name)
            let w = texture.size().width * item.scale * EnemyType.worldScale
            let h = texture.size().height * item.scale * EnemyType.worldScale
            let pad = 50 * EnemyType.worldScale
            for _ in 0..<20 {
                let x = area.minX + rng.range(pad, max(pad + 1, area.width - pad - w))
                let y = area.minY + rng.range(pad, max(pad + 1, area.height - pad - h))
                let frame = CGRect(x: x, y: y, width: w, height: h)
                let mid = CGPoint(x: frame.midX, y: frame.midY)
                guard !taken.contains(where: { $0.insetBy(dx: -gap, dy: -gap).intersects(frame) }),
                      hypot(mid.x - center.x, mid.y - center.y) >= safe + (gap > 0 ? max(w, h) / 2 : 0),
                      clearPoint.map({ hypot(mid.x - $0.x, mid.y - $0.y) >= Self.safeRadius + max(w, h) / 2 }) ?? true
                else { continue }
                taken.append(frame)

                // Срубаемое препятствие биома (`hp` в пакете): ставится как ящик — бьётся, разваливается, даёт добычу
                if let hp = item.hp {
                    let chopKey = "\(key.x),\(key.y)#c\(crateIndex)"
                    crateIndex += 1
                    if brokenCrates.contains(chopKey) { return }
                    let tree = CrateNode(key: chopKey, texture: texture, size: CGSize(width: w, height: h), hp: hp)
                    tree.position = mid
                    tree.zPosition = isObstacle ? GameConfig.Z.obstacles : GameConfig.Z.props
                    tree.onBreak = { [weak self] node in self?.crateBroken(node) }
                    tree.crush = item.crush
                    tree.onFell = { [weak self] from, to, half, damage in self?.onTreeFell?(from, to, half, damage) }
                    worldNode.addChild(tree)
                    chunkCrates.append(tree)
                    return
                }
                if isCrate {
                    #if DEBUG
                    // Замер баланса (`-demoBench`): ящиков нет — пули о них не гаснут, баффы не выпадают
                    if GameScene.benchSeconds != nil { return }
                    #endif
                    // Номер ящика на участке стабилен: порядок розыгрыша одинаков при каждой загрузке
                    let crateKey = "\(key.x),\(key.y)#\(crateIndex)"
                    crateIndex += 1
                    // Разбитый не ставим, но случай уже потрачен — раскладка участка та же
                    if brokenCrates.contains(crateKey) { return }
                    let crate = CrateNode(key: crateKey, texture: texture, size: CGSize(width: w, height: h))
                    crate.position = mid
                    crate.onBreak = { [weak self] crate in self?.crateBroken(crate) }
                    worldNode.addChild(crate)
                    chunkCrates.append(crate)
                    return
                }

                let node = SKSpriteNode(texture: texture)
                node.size = CGSize(width: w, height: h)
                node.position = mid
                if isObstacle {
                    node.zPosition = GameConfig.Z.obstacles
                    if let body = Self.body(for: item.name, texture: texture, size: node.size) {
                        node.physicsBody = body
                        // Для появления врагов — рамка непрозрачной части (с запасом внутрь)
                        solid.append(frame.insetBy(dx: w * 0.15, dy: h * 0.15))
                    }
                } else {
                    node.zPosition = GameConfig.Z.props
                    if let hazard = item.hazard { traps.append((frame.insetBy(dx: w * 0.2, dy: h * 0.2), hazard)) }
                }
                let phase = Double(rng.next())
                if let loop = Self.loopFrames(item.name) {
                    // Покадровая «жизнь» (assets/obstacles_anim): кадры лежат на исходнике пиксель в пиксель,
                    // коллизия — по исходной картинке. Разная фаза — соседи не в такт
                    let animate = SKAction.animate(with: loop.textures, timePerFrame: 1 / loop.fps, resize: false, restore: false)
                    node.run(.sequence([.wait(forDuration: phase * Double(loop.textures.count) / loop.fps),
                                        .repeatForever(animate)]))
                } else {
                    Self.animate(node, item.anim, phase: phase)
                }
                Self.addVapor(to: node, item.vapor)
                worldNode.addChild(node)
                nodes.append(node)
                return
            }
        }

        for _ in 0..<obstacles {
            if let item = pick(biome.obstacles, &rng) { place(item, category: .obstacles, isObstacle: true) }
        }
        for _ in 0..<props {
            if let item = pick(biome.props, &rng) { place(item, category: .props, isObstacle: false) }
        }
        // Ящики с лутом во всех биомах (в TS только в Horde, ~0.7 на участок, и их никто не замечал):
        // 0–2 сверх декора. Розыгрыш — после прежних, чтобы раскладка препятствий не сдвинулась.
        let roll = rng.next()
        let extraCrates = crates ?? (roll < 0.45 ? 0 : (roll < 0.85 ? 1 : 2))
        for _ in 0..<extraCrates { place(Self.crateItem, category: .props, isObstacle: false) }
        blockers[key] = solid
        hazards[key] = traps.isEmpty ? nil : traps
        cratesByChunk[key] = chunkCrates
        refreshCrates()
        return nodes + chunkCrates
    }

    #if DEBUG
    /// `-demoCrates`: ящики вокруг точки (проверка без поиска по карте)
    func debugPlaceCrates(around point: CGPoint, worldNode: SKNode) {
        let texture = AssetStore.texture(.props, "crate")
        let side = texture.size().width * Self.crateItem.scale * EnemyType.worldScale
        // Отдельный ключ: участок (0,0) при загрузке переписал бы свой список ящиков
        let key = BackgroundManager.GridCoord(x: 99_999, y: 99_999)
        for (index, offset) in [CGPoint(x: 200, y: 60), CGPoint(x: -200, y: -40), CGPoint(x: 40, y: 190)].enumerated() {
            let crate = CrateNode(key: "debug#\(index)", texture: texture, size: CGSize(width: side, height: side))
            crate.position = CGPoint(x: point.x + offset.x, y: point.y + offset.y)
            crate.onBreak = { [weak self] crate in self?.crateBroken(crate) }
            worldNode.addChild(crate)
            cratesByChunk[key, default: []].append(crate)
        }
        refreshCrates()
    }

    /// `-demoChop`: срубаемые препятствия биома (`hp`) кольцом вокруг точки — проверка рубки и падения деревьев
    func debugPlaceChoppables(around point: CGPoint, worldNode: SKNode) {
        let items = biome.obstacles.filter { $0.hp != nil }
        guard !items.isEmpty else { return }
        let key = BackgroundManager.GridCoord(x: 99_998, y: 99_998)
        for index in 0..<6 {
            let item = items[index % items.count]
            let texture = AssetStore.texture(.obstacles, item.name)
            let size = CGSize(width: texture.size().width * item.scale * EnemyType.worldScale,
                              height: texture.size().height * item.scale * EnemyType.worldScale)
            let angle = CGFloat(index) / 6 * 2 * .pi
            let tree = CrateNode(key: "chop#\(index)", texture: texture, size: size, hp: item.hp ?? CrateNode.maxHP)
            tree.position = CGPoint(x: point.x + cos(angle) * 150, y: point.y + sin(angle) * 120 + size.height * 0.3)
            tree.crush = item.crush
            tree.onBreak = { [weak self] node in self?.crateBroken(node) }
            tree.onFell = { [weak self] from, to, half, damage in self?.onTreeFell?(from, to, half, damage) }
            worldNode.addChild(tree)
            cratesByChunk[key, default: []].append(tree)
        }
        refreshCrates()
    }
    #endif

    #if DEBUG
    /// DEBUG: добавили препятствия мимо участков — карта обхода должна их перечитать
    func debugBumpVersion() { bumpVersion() }

    /// `-demoObstacle flesh_wall` (или список через запятую): препятствия любого биома справа от точки
    /// в ряд — проверка кадров
    func debugPlaceObstacle(_ names: String, near point: CGPoint, worldNode: SKNode) {
        var x = point.x + 160
        for name in names.split(separator: ",").map(String.init) {
            let node = debugObstacle(name)
            x += node.size.width / 2
            node.position = CGPoint(x: x, y: point.y + 40)
            x += node.size.width / 2 + 20
            worldNode.addChild(node)
        }
    }

    private func debugObstacle(_ name: String) -> SKSpriteNode {
        let item = Biome.all.flatMap { $0.obstacles + $0.props }.first { $0.name == name }
        let category: AssetCategory = Biome.all.contains { $0.obstacles.contains { $0.name == name } } ? .obstacles : .props
        let texture = AssetStore.texture(category, name)
        let scale = (item?.scale ?? 0.3) * EnemyType.worldScale
        let node = SKSpriteNode(texture: texture)
        node.size = CGSize(width: texture.size().width * scale, height: texture.size().height * scale)
        node.zPosition = GameConfig.Z.obstacles
        if let loop = Self.loopFrames(name) {
            node.run(.repeatForever(.animate(with: loop.textures, timePerFrame: 1 / loop.fps, resize: false, restore: false)))
        } else {
            Self.animate(node, item?.anim, phase: 0)
        }
        Self.addVapor(to: node, item?.vapor)
        return node
    }
    #endif

    private func refreshCrates() {
        crates = cratesByChunk.values.flatMap { $0 }
    }

    private func crateBroken(_ crate: CrateNode) {
        brokenCrates.insert(crate.key)
        for (key, list) in cratesByChunk where list.contains(where: { $0 === crate }) {
            cratesByChunk[key] = list.filter { $0 !== crate }
        }
        refreshCrates()
        // Дерево было стеной в карте обхода — пересчитать
        if crate.crush != nil { bumpVersion() }
        onCrateBroken?(crate.position)
    }

    private func pick(_ items: [Biome.Item], _ rng: inout SeededRandom) -> Biome.Item? {
        let total = items.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return nil }
        var roll = Double(rng.next()) * total
        for item in items {
            roll -= item.weight
            if roll <= 0 { return item }
        }
        return items.last
    }

    /// Коллизия по альфе картинки (в TS — попиксельная): тело — сумма прямоугольников из `solidRects`;
    /// копия из кэша. Раньше было SKPhysicsBody(texture:alphaThreshold:) — у ruins_wall, horde_barrier и
    /// grave_mausoleum он не строил тело вовсе («Could not create physics body»), сквозь них ходили герой и
    /// зомби, а у остальных контур закрывал 45–94% картинки и местами захватывал пустоту (19.12.2026)
    static func body(for name: String, texture: SKTexture, size: CGSize) -> SKPhysicsBody? {
        let key = "\(name)@\(Int(size.width))"
        let template: SKPhysicsBody
        if let cached = bodyCache[key] {
            template = cached
        } else {
            let parts = solidRects(texture.cgImage(), size: size).map {
                SKPhysicsBody(rectangleOf: $0.size, center: CGPoint(x: $0.midX, y: $0.midY))
            }
            guard !parts.isEmpty else { return nil }
            let made = SKPhysicsBody(bodies: parts)
            made.isDynamic = false
            made.categoryBitMask = GameConfig.Physics.obstacle
            bodyCache[key] = made
            template = made
        }
        return template.copy() as? SKPhysicsBody
    }

    /// Сторона клетки тела препятствия, pt мира: мельче — точнее край, но больше прямоугольников
    static let bodyCell: CGFloat = 14
    /// Клетка твёрдая, если в ней не меньше этой доли непрозрачных пикселей (альфа ≥ 0,5): при ½ тонкие
    /// колючая проволока и ограды выпадали; ⅓ закрывает 84–99% любой картинки и почти не захватывает пустоту
    static let bodySolidShare = 0.35

    /// Непрозрачная часть картинки прямоугольниками в координатах узла (центр — 0,0, y вверх) для размера
    /// `size`: сетка клеток ~`bodyCell`, твёрдые клетки слиты в полосы по строке, одинаковые полосы — по
    /// столбцу. Отдельные мелкие крошки (меньше трети клетки) тела не получают
    static func solidRects(_ image: CGImage, size: CGSize) -> [CGRect] {
        let w = image.width, h = image.height
        guard w > 0, h > 0, size.width > 0, size.height > 0 else { return [] }
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &rgba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        // Строка 0 буфера — верх картинки
        let cols = max(1, Int((size.width / bodyCell).rounded()))
        let rows = max(1, Int((size.height / bodyCell).rounded()))
        var solid = [Bool](repeating: false, count: cols * rows)
        for r in 0..<rows {
            for c in 0..<cols {
                let x0 = c * w / cols, x1 = (c + 1) * w / cols, y0 = r * h / rows, y1 = (r + 1) * h / rows
                var opaque = 0
                for y in y0..<y1 {
                    for x in x0..<x1 where rgba[(y * w + x) * 4 + 3] >= 128 { opaque += 1 }
                }
                let total = (x1 - x0) * (y1 - y0)
                solid[r * cols + c] = total > 0 && Double(opaque) >= Double(total) * bodySolidShare
            }
        }
        var used = [Bool](repeating: false, count: cols * rows)
        func free(_ r: Int, _ c: Int) -> Bool { solid[r * cols + c] && !used[r * cols + c] }
        let cw = size.width / CGFloat(cols), ch = size.height / CGFloat(rows)
        var rects: [CGRect] = []
        for r in 0..<rows {
            for c in 0..<cols where free(r, c) {
                var lastCol = c
                while lastCol + 1 < cols, free(r, lastCol + 1) { lastCol += 1 }
                var lastRow = r
                while lastRow + 1 < rows, (c...lastCol).allSatisfy({ free(lastRow + 1, $0) }) { lastRow += 1 }
                for rr in r...lastRow { for cc in c...lastCol { used[rr * cols + cc] = true } }
                rects.append(CGRect(x: CGFloat(c) * cw - size.width / 2, y: size.height / 2 - CGFloat(lastRow + 1) * ch,
                                    width: CGFloat(lastCol - c + 1) * cw, height: CGFloat(lastRow - r + 1) * ch))
            }
        }
        return rects
    }

    struct Loop {
        let textures: [SKTexture]
        let fps: Double
    }
    private static var loopCache: [String: Loop?] = [:]

    /// Зацикленные кадры препятствия/декора: `assets/obstacles_anim/<имя>/loop_NN.webp` + meta.json.
    /// Текстуры заранее читает Prewarm (по биомам ближайших волн), здесь — из кэша AssetStore
    static func loopFrames(_ name: String) -> Loop? {
        // Слабый телефон: без покадровой «жизни» (16 текстур на препятствие), остаётся движение кодом
        if MetaStore.lowEndMode { return nil }
        if let cached = loopCache[name] { return cached }
        // `sequence` — порядок показа уникальных кадров (глаза: 4 кадра на цикл из 24 шагов)
        struct Meta: Decodable { let fps: Double; let animations: [String: Int]; let sequence: [Int]? }
        let dir = "obstacles_anim/\(name)"
        var result: Loop?
        if let data = AssetStore.data(subdirectory: dir, "meta", ext: "json"),
           let meta = try? JSONDecoder().decode(Meta.self, from: data),
           let count = meta.animations["loop"], count > 1 {
            let textures = (1...count).compactMap { AssetStore.optionalTexture(subdirectory: dir, String(format: "loop_%02d", $0)) }
            if textures.count == count {
                let order = meta.sequence?.filter { textures.indices.contains($0) } ?? Array(textures.indices)
                result = Loop(textures: order.map { textures[$0] }, fps: meta.fps)
            }
        }
        loopCache[name] = result
        return result
    }

    /// Дымок над предметом (`vapor` в пакете) — частицы из кода поверх кадров (пар труб — в их кадрах).
    /// Точки — в пикселях исходника 688×688 (от верхнего левого угла), там, где дым нарисован
    static func addVapor(to node: SKSpriteNode, _ vapor: [Biome.Vapor]?) {
        guard !MetaStore.reduceEffects, let vapor, !vapor.isEmpty else { return }
        let sources = vapor.map { (CGPoint(x: $0.x, y: $0.y), $0.color.color, $0.size) }
        let k = node.size.width / 688
        for (point, color, size) in sources {
            let vapor = SKEmitterNode()
            vapor.particleTexture = MenuAmbience.dotTexture
            vapor.particleBirthRate = 2.5
            vapor.particleLifetime = 2.2
            vapor.particleLifetimeRange = 0.6
            vapor.particlePositionRange = CGVector(dx: 30 * k * size, dy: 0)
            vapor.emissionAngle = .pi / 2
            vapor.emissionAngleRange = 0.35
            vapor.particleSpeed = 90 * k
            vapor.particleSpeedRange = 30 * k
            vapor.particleScale = 6 * k * size
            vapor.particleScaleRange = 2 * k * size
            vapor.particleScaleSpeed = 6 * k * size
            vapor.particleColor = color
            vapor.particleColorBlendFactor = 1
            vapor.particleAlpha = 0.35
            vapor.particleAlphaSpeed = -0.16
            vapor.position = CGPoint(x: (point.x / 688 - 0.5) * node.size.width,
                                     y: (0.5 - point.y / 688) * node.size.height)
            vapor.zPosition = 1
            vapor.advanceSimulationTime(2)
            node.addChild(vapor)
        }
    }

    /// Наливается цветом и гаснет (декор `pulse`, сундук с баффом на земле)
    static func pulse(_ node: SKSpriteNode, _ color: SKColor, _ amount: CGFloat, _ period: Double, phase: Double) {
        node.color = color
        node.run(.sequence([.wait(forDuration: phase * 2),
                            .repeatForever(.sequence([.colorize(withColorBlendFactor: amount, duration: period / 2),
                                                      .colorize(withColorBlendFactor: 0, duration: period / 2)]))]))
    }

    /// «Жизнь» декора без новых кадров (`anim` в пакете): вращение, моргание, дыхание, мерцание.
    /// `phase` 0…1 — разный старт у соседей, чтобы не шевелились в такт. Мир под паузой — стоят.
    static func animate(_ node: SKSpriteNode, _ anim: Biome.Anim?, phase: Double) {
        guard let anim else { return }
        let delay = SKAction.wait(forDuration: phase * 2)
        func loop(_ action: SKAction) { node.run(.sequence([delay, .repeatForever(action)])) }
        func breathe(_ amount: CGFloat, _ period: Double) {
            loop(.sequence([.scaleX(to: 1 + amount * 0.5, y: 1 + amount, duration: period / 2),
                            .scaleX(to: 1, y: 1, duration: period / 2)]))
        }
        let color = anim.color?.color ?? .white, amount = anim.amount ?? 0, period = anim.period ?? 1, angle = anim.angle ?? 0
        switch anim.kind {
        case .spin:
            loop(.rotate(byAngle: -.pi * 2, duration: period))
        case .blink:
            // Моргает раз в несколько секунд
            loop(.sequence([.wait(forDuration: 2.5 + phase * 3), .scaleY(to: 0.15, duration: 0.07),
                            .scaleY(to: 1, duration: 0.1)]))
        case .squirm:
            loop(.sequence([.scaleX(to: 1.12, y: 0.9, duration: 0.35), .scaleX(to: 0.92, y: 1.08, duration: 0.35)]))
        case .flicker:
            // Экран мерцает: короткие провалы яркости
            loop(.sequence([.wait(forDuration: 1.2 + phase * 2), .fadeAlpha(to: 0.6, duration: 0.05),
                            .fadeAlpha(to: 1, duration: 0.05), .fadeAlpha(to: 0.75, duration: 0.04),
                            .fadeAlpha(to: 1, duration: 0.06)]))
        case .pulse:
            pulse(node, color, amount, period, phase: phase)
        case .sway:
            loop(.sequence([.rotate(toAngle: angle, duration: period / 2), .rotate(toAngle: -angle, duration: period / 2)]))
        case .bob:
            loop(.sequence([.group([.rotate(byAngle: 0.08, duration: 2), .moveBy(x: 0, y: 2, duration: 2)]),
                            .group([.rotate(byAngle: -0.08, duration: 2), .moveBy(x: 0, y: -2, duration: 2)])]))
        case .breathe:
            breathe(amount, period)
        case .rattle:
            loop(.sequence([.moveBy(x: 1, y: 0, duration: 0.05), .moveBy(x: -1, y: 0, duration: 0.05)]))
        case .flame:
            // Огонь дрожит и вспыхивает
            loop(.sequence([.scaleX(to: 1.04, y: 1.1, duration: 0.16), .scaleX(to: 0.97, y: 0.94, duration: 0.2),
                            .scaleX(to: 1.02, y: 1.04, duration: 0.14), .scaleX(to: 1, y: 1, duration: 0.18)]))
            pulse(node, color, amount, period, phase: phase)
        }
    }

}

/// Детерминированный генератор от координат участка (splitmix64)
struct SeededRandom {
    private var state: UInt64

    init(x: Int, y: Int) {
        state = UInt64(bitPattern: Int64(x)) &* 0x9E3779B97F4A7C15 ^ UInt64(bitPattern: Int64(y)) &* 0xBF58476D1CE4E5B9 ^ 0x5EED
    }

    /// [0; 1)
    mutating func next() -> CGFloat {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        z ^= z >> 31
        return CGFloat(z % 1_000_000) / 1_000_000
    }

    mutating func range(_ lo: CGFloat, _ hi: CGFloat) -> CGFloat { lo + next() * (hi - lo) }
}
