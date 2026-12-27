import SpriteKit

/// Где лежать добыче. Враг мог погибнуть внутри препятствия, а ящик поддержки — появиться в стене: такую добычу не подобрать
/// (вещи не притягиваются, монеты — только рядом). Точка сдвигается на ближайшую, где герой может встать и куда есть дорога
enum LootSpot {
    /// Радиус тела героя и запас: в щель, куда он протиснулся бы вплотную, добычу не кладём
    static let radius = GameConfig.playerHeight * GameConfig.playerBodyAspect * 0.4 + 4
    /// Шаг поиска: меньше тела героя, поэтому тонкую стену между соседними точками не пропустить
    static let step: CGFloat = 18
    /// Дальше этого от точки не ищем: крупнее препятствий нет
    static let reach: CGFloat = 360
    /// Столько точек разведать в поисках дороги: в глухом кармане поиск кончается, а не обходит весь экран
    private static let budget = 300

    private struct Cell: Hashable {
        var x, y: Int
        var far: Int { x * x + y * y }
    }

    /// Точки вокруг по возрастанию расстояния, первая — сама точка
    private static let around: [Cell] = {
        let n = Int(reach / step)
        var cells: [Cell] = []
        for x in -n...n {
            for y in -n...n where x * x + y * y <= n * n { cells.append(Cell(x: x, y: y)) }
        }
        return cells.sorted { ($0.far, $0.x, $0.y) < ($1.far, $1.x, $1.y) }
    }()

    /// Где искать препятствие вокруг героя: по всему кругу сеткой через 6 и по краю через 4,3. Одного края мало: у колючей
    /// проволоки есть кусочки 14×14, которые помещаются внутрь круга целиком. Между точками не спрячется ничего толще 6
    private static let samples: [CGPoint] = {
        let edge = (0..<32).map { CGFloat($0) * .pi / 16 }.map { CGPoint(x: cos($0) * radius, y: sin($0) * radius) }
        let n = Int(radius / 6)
        let inside = (-n...n).flatMap { x in (-n...n).map { CGPoint(x: CGFloat(x) * 6, y: CGFloat($0) * 6) } }
        return inside.filter { hypot($0.x, $0.y) < radius }.sorted { hypot($0.x, $0.y) < hypot($1.x, $1.y) } + edge
    }()

    /// Герой помещается здесь целиком. Ящики тоже мешают: встать на них нельзя
    static func fits(_ p: CGPoint, world: SKPhysicsWorld) -> Bool {
        var isHit = false
        func look(_ body: SKPhysicsBody, _ stop: UnsafeMutablePointer<ObjCBool>) {
            if body.categoryBitMask & GameConfig.Physics.obstacle != 0 { isHit = true; stop.pointee = true }
        }
        // Запрос по площади считает с запасом (~15), зато один: на открытом месте его хватает
        world.enumerateBodies(in: CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius), using: look)
        guard isHit else { return true }
        for sample in samples {
            isHit = false
            world.enumerateBodies(at: CGPoint(x: p.x + sample.x, y: p.y + sample.y), using: look)
            if isHit { return false }
        }
        return true
    }

    /// `area` — площадка мини-карты: за стены добыча не выходит. Подходящей точки нет — ближайшая свободная, нет и её — прежняя
    static func find(near p: CGPoint, world: SKPhysicsWorld, nav: NavField = .shared, area: CGRect? = nil) -> CGPoint {
        func point(_ c: Cell) -> CGPoint { CGPoint(x: p.x + CGFloat(c.x) * step, y: p.y + CGFloat(c.y) * step) }
        var known: [Cell: Bool] = [:]
        func isFree(_ c: Cell) -> Bool {
            if let free = known[c] { return free }
            let at = point(c)
            let inside = c == Cell(x: 0, y: 0) || area?.contains(at) ?? true
            let free = inside && fits(at, world: world)
            known[c] = free
            return free
        }

        // Карта обхода грубее тела героя (клетка 36) и обновляется не сразу — после срубленного дерева. Поэтому «дороги нет»
        // решает не одна клетка: от точки идём по свободным, пока не выйдем туда, куда карта ведёт
        var seen = Set<Cell>()
        func leadsToHero(from start: Cell) -> Bool {
            var queue = [start]
            seen.insert(start)
            var head = 0
            while head < queue.count {
                let c = queue[head]
                head += 1
                if nav.isReached(point(c)) != false { return true }
                for next in [Cell(x: c.x + 1, y: c.y), Cell(x: c.x - 1, y: c.y), Cell(x: c.x, y: c.y + 1), Cell(x: c.x, y: c.y - 1)]
                where !seen.contains(next) && seen.count < budget && isFree(next) {
                    seen.insert(next)
                    queue.append(next)
                }
            }
            return false
        }

        var spare: CGPoint?
        for c in around where !seen.contains(c) && isFree(c) {
            if leadsToHero(from: c) { return point(c) }
            spare = spare ?? point(c)
            if seen.count >= budget { break }
        }
        return spare ?? p
    }
}
