import SpriteKit

/// Карта обхода препятствий вокруг героя («поле потока»). Враги шли к герою по прямой и застревали
/// во внутренних углах препятствий (Г- и П-образные стены, руины), пока герой не уходил в сторону.
///
/// Сетка клеток `cell` вокруг героя; занятые клетки — где рядом есть тело препятствия (запрос к
/// физике по 5 точкам, с запасом на толщину врага). От клетки героя волной (BFS по 8 соседям, по
/// диагонали — только если обе прямые клетки свободны) считается число шагов до героя. Если прямая до
/// героя перекрыта стеной, враг идёт в соседнюю клетку с меньшим числом шагов — в обход; если свободна —
/// по прямой, как раньше (`ChaseComponent`). Ящики не учитываются: их разбивают, и физика сама сдвигает вдоль них.
///
/// Занятость клетки не меняется (препятствия неподвижны) и кэшируется; кэш сбрасывается, когда
/// `PropsManager` грузит или выгружает участок мира (`propsVersion`).
final class NavField {
    static let shared = NavField()

    /// Сторона клетки, pt (у врага тело — круг радиусом ~20–30)
    let cell: CGFloat = 36
    /// Половина сетки по горизонтали и вертикали, клеток (покрывает экран с запасом)
    private let halfW = 34, halfH = 22
    /// Запас вокруг препятствия: клетка занята, если препятствие ближе этого к её центру
    private let clearance: CGFloat = 16

    private var width: Int { halfW * 2 + 1 }
    private var height: Int { halfH * 2 + 1 }
    /// Левая нижняя клетка сетки (в координатах клеток мира)
    private var origin = (x: 0, y: 0)
    /// Шаги до героя; -1 — недостижимо или занято
    private var steps: [Int16] = []
    /// Занятые клетки текущей сетки (для проверки прямой видимости)
    private var block: [Bool] = []
    private var blockedCache: [Int64: Bool] = [:]
    private var cachedVersion = -1
    private var heroCell = (x: Int.min, y: Int.min)
    private var timer: TimeInterval = 0
    private(set) var isReady = false

    private func key(_ x: Int, _ y: Int) -> Int64 { Int64(x) << 32 | Int64(UInt32(bitPattern: Int32(truncatingIfNeeded: y))) }
    private func cellOf(_ p: CGPoint) -> (x: Int, y: Int) { (Int(floor(p.x / cell)), Int(floor(p.y / cell))) }

    func reset() {
        blockedCache.removeAll()
        isReady = false
        heroCell = (Int.min, Int.min)
    }

    /// Звать каждый кадр: пересчёт, когда герой перешёл в другую клетку (не чаще 4 раз в секунду)
    /// или когда сменились участки с препятствиями
    func update(hero: CGPoint, world: SKPhysicsWorld, propsVersion: Int, dt: TimeInterval) {
        timer -= dt
        if propsVersion != cachedVersion {
            blockedCache.removeAll()
            cachedVersion = propsVersion
            heroCell = (Int.min, Int.min)
            // Тела новых препятствий попадают в физический мир со следующим шагом физики
            timer = max(timer, 0.05)
        }
        let c = cellOf(hero)
        guard c != heroCell, timer <= 0 else { return }
        timer = 0.25
        heroCell = c
        #if DEBUG
        let t0 = CACurrentMediaTime()
        let before = blockedCache.count
        rebuild(world: world)
        if ProcessInfo.processInfo.arguments.contains("-demoNavLog") {
            print(String(format: "[nav] rebuild %.1f ms, new cells %d", (CACurrentMediaTime() - t0) * 1000, blockedCache.count - before))
        }
        #else
        rebuild(world: world)
        #endif
    }

    private func blocked(_ x: Int, _ y: Int, world: SKPhysicsWorld) -> Bool {
        let k = key(x, y)
        if let cached = blockedCache[k] { return cached }
        let center = CGPoint(x: (CGFloat(x) + 0.5) * cell, y: (CGFloat(y) + 0.5) * cell)
        let r = clearance
        var hit = false
        for p in [center, CGPoint(x: center.x + r, y: center.y), CGPoint(x: center.x - r, y: center.y),
                  CGPoint(x: center.x, y: center.y + r), CGPoint(x: center.x, y: center.y - r)] {
            world.enumerateBodies(at: p) { body, stop in
                // Ящики, баррикада инженера и предметы встреч — не стены: о них упираются и ломают. Деревья (`crush`) —
                // стены: большие, их обходят; упавшее дерево сбрасывает кэш (`PropsManager.version`)
                let crate = body.node as? CrateNode
                if body.categoryBitMask & GameConfig.Physics.obstacle != 0, crate == nil || crate?.crush != nil,
                   !(body.node is BarricadeEffect), !(body.node is EncounterNode) {
                    hit = true
                    stop.pointee = true
                }
            }
            if hit { break }
        }
        blockedCache[k] = hit
        return hit
    }

    private func rebuild(world: SKPhysicsWorld) {
        origin = (heroCell.x - halfW, heroCell.y - halfH)
        let w = width, h = height, count = w * h
        var block = [Bool](repeating: false, count: count)
        for j in 0..<h {
            for i in 0..<w { block[j * w + i] = blocked(origin.x + i, origin.y + j, world: world) }
        }
        self.block = block
        steps = [Int16](repeating: -1, count: count)
        // Волна от героя. Клетку героя считаем свободной, даже если он прижат к стене
        let start = halfH * w + halfW
        steps[start] = 0
        var queue = [start]
        queue.reserveCapacity(count)
        var head = 0
        while head < queue.count {
            let index = queue[head]
            head += 1
            let i = index % w, j = index / w
            let next = steps[index] + 1
            for (di, dj) in Self.neighbours {
                let ni = i + di, nj = j + dj
                guard ni >= 0, ni < w, nj >= 0, nj < h else { continue }
                let n = nj * w + ni
                guard steps[n] < 0, !block[n] else { continue }
                // По диагонали — только мимо двух свободных клеток, иначе срезали бы угол стены
                if di != 0, dj != 0, block[j * w + ni] || block[nj * w + i] { continue }
                steps[n] = next
                queue.append(n)
            }
        }
        isReady = true
    }

    private static let neighbours = [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)]

    /// Прямая от точки до героя не проходит через занятые клетки (шаг — полклетки)
    private func lineClear(from p: CGPoint, to q: CGPoint) -> Bool {
        let dx = q.x - p.x, dy = q.y - p.y
        let n = Int(max(abs(dx), abs(dy)) / (cell * 0.5)) + 1
        let w = width, h = height
        for k in 1..<n {
            let t = CGFloat(k) / CGFloat(n)
            let c = cellOf(CGPoint(x: p.x + dx * t, y: p.y + dy * t))
            let i = c.x - origin.x, j = c.y - origin.y
            guard i >= 0, i < w, j >= 0, j < h else { continue }
            if block[j * w + i] { return false }
        }
        return true
    }

    /// Куда идти из точки к `hero`: единичный вектор к центру соседней клетки, что ближе к герою.
    /// nil — идти по прямой: прямая до героя свободна (так и на открытом месте, и уже за углом —
    /// без дрожи на границе «рядом со стеной / нет»), точка вне сетки или пути нет
    func direction(from p: CGPoint, to hero: CGPoint) -> CGVector? {
        guard isReady else { return nil }
        let c = cellOf(p)
        let i = c.x - origin.x, j = c.y - origin.y
        let w = width, h = height
        guard i >= 0, i < w, j >= 0, j < h else { return nil }
        let index = j * w + i
        guard !lineClear(from: p, to: hero) else { return nil }
        var best = steps[index] >= 0 ? steps[index] : Int16.max
        var target: (Int, Int)?
        for (di, dj) in Self.neighbours {
            let ni = i + di, nj = j + dj
            guard ni >= 0, ni < w, nj >= 0, nj < h else { continue }
            let s = steps[nj * w + ni]
            guard s >= 0, s < best else { continue }
            if di != 0, dj != 0, steps[j * w + ni] < 0 || steps[nj * w + i] < 0 { continue }
            best = s
            target = (ni, nj)
        }
        guard let target else { return nil }
        let to = CGPoint(x: (CGFloat(origin.x + target.0) + 0.5) * cell, y: (CGFloat(origin.y + target.1) + 0.5) * cell)
        let dx = to.x - p.x, dy = to.y - p.y
        let length = hypot(dx, dy)
        guard length > 0.001 else { return nil }
        return CGVector(dx: dx / length, dy: dy / length)
    }

    /// Свободна ли точка для тела радиусом `radius` (рывок героя не должен заканчиваться в стене).
    /// Ящики тоже считаются — сквозь них рывком не проскочить
    static func isFree(_ p: CGPoint, radius: CGFloat, world: SKPhysicsWorld) -> Bool {
        var points = [p]
        for k in 0..<8 {
            let a = CGFloat(k) * .pi / 4
            points.append(CGPoint(x: p.x + cos(a) * radius, y: p.y + sin(a) * radius))
        }
        for point in points {
            var hit = false
            world.enumerateBodies(at: point) { body, stop in
                if body.categoryBitMask & GameConfig.Physics.obstacle != 0 {
                    hit = true
                    stop.pointee = true
                }
            }
            if hit { return false }
        }
        return true
    }
}
