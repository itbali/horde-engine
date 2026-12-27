import SpriteKit

/// Где лежать добыче. Враг мог погибнуть внутри препятствия, а ящик поддержки — появиться в стене: такую добычу не подобрать
/// (вещи не притягиваются, монеты — только рядом). Точка сдвигается на ближайшую, где герой может встать и куда есть дорога
enum LootSpot {
    /// Радиус тела героя и запас (с ним 16 точек по кругу не пропустят угол, который задел бы тело): в щель, куда он протиснулся бы вплотную, добычу не кладём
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

    /// `area` — площадка мини-карты: за стены добыча не выходит. Подходящей точки нет — ближайшая свободная, нет и её — прежняя
    static func find(near p: CGPoint, world: SKPhysicsWorld, nav: NavField = .shared, area: CGRect? = nil) -> CGPoint {
        func point(_ c: Cell) -> CGPoint { CGPoint(x: p.x + CGFloat(c.x) * step, y: p.y + CGFloat(c.y) * step) }
        var known: [Cell: Bool] = [:]
        func isFree(_ c: Cell) -> Bool {
            if let free = known[c] { return free }
            let at = point(c)
            let inside = c == Cell(x: 0, y: 0) || area?.contains(at) ?? true
            let free = inside && NavField.isFree(at, radius: radius, world: world, points: 16)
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
