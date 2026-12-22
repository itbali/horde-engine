#if DEBUG
import SpriteKit

/// Замер баланса `-demoBench <сек>`: бот сам берёт усиления и отвечает на события, строки — в `Documents/bench.log`.
/// Счётчики — общие на все сцены забега (выбор класса после первого босса открывает новую сцену)
enum Bench {
    /// Сколько урона прошло по врагам и боссам (лишний урон по убитому не в счёт)
    static var dealt = 0
    /// Игровые секунды с начала замера (пауза и окна не в счёт)
    static var time: TimeInterval = 0
    /// Начало текущей волны: время, нанесённый и полученный урон — для строки волны
    static var waveStart: (time: TimeInterval, dealt: Int, taken: Int) = (0, 0, 0)
    /// Убийства и полученный урон прошлых сцен забега
    static var kills = 0
    static var taken = 0

    static var bot: BenchBot? = {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-demoBench") else { return nil }
        func value(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        return BenchBot(style: value("-demoPick").flatMap(BenchBot.Style.init(rawValue:)) ?? .random,
                        seed: value("-demoSeed").flatMap { UInt64($0) })
    }()
}

/// Быстрый замер `-demoFast <N>`: N игровых кадров по 1/60 с за кадр экрана. Каждый шаг — полный кадр SpriteKit (`update`,
/// действия, физика) через `SKRenderer`, без отрисовки: шаг физики и темп оружия те же, что вживую, а не растянутые
/// `speed`. Экран при этом стоит — смотреть надо `bench.log`
final class BenchDriver: NSObject {
    static let shared = BenchDriver()

    static let steps: Int? = {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-demoBench"), let i = args.firstIndex(of: "-demoFast"), i + 1 < args.count, let n = Int(args[i + 1]), n > 1
        else { return nil }
        return min(n, 60)
    }()

    private weak var view: SKView?
    private var renderer: SKRenderer?
    private var link: CADisplayLink?
    private var time: TimeInterval = 0

    /// Взять сцену экрана на себя (без `-demoFast` — ничего)
    func drive(_ view: SKView?) {
        guard Self.steps != nil, let view, let device = MTLCreateSystemDefaultDevice() else { return }
        self.view = view
        if renderer == nil { renderer = SKRenderer(device: device) }
        if link == nil {
            link = CADisplayLink(target: self, selector: #selector(tick))
            link?.add(to: .main, forMode: .common)
        }
    }

    @objc private func tick() {
        guard let view, let renderer, let steps = Self.steps else { return }
        // Новую сцену показывает сам экран: на паузе он её не принимает
        guard let scene = view.scene as? GameScene, scene.player != nil else { view.isPaused = false; return }
        view.isPaused = true
        if renderer.scene !== scene {
            // У `SKRenderer` нет экрана: `resizeFill` сжал бы сцену до нуля
            let size = scene.size
            scene.scaleMode = .aspectFit
            renderer.scene = scene
            scene.size = size
            // Экран успел показать сцене свои кадры — время не должно пойти назад
            time = max(time, CACurrentMediaTime())
        }
        scene.isPaused = false
        // Не дольше 0,1 с подряд: иначе система сочла бы приложение зависшим
        let deadline = CACurrentMediaTime() + 0.1
        for _ in 0..<steps where view.scene === scene && CACurrentMediaTime() < deadline {
            time += 1.0 / 60
            autoreleasepool { renderer.update(atTime: time) }
        }
    }
}

/// Повторяемая случайность бота (SplitMix64)
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Выборы бота. `-demoSeed` повторяет только их: предложенные карточки, события и ответы; бой остаётся случайным
struct BenchBot {
    enum Style: String {
        case random
        /// Всегда первая карточка и первый посильный ответ
        case first
        /// Эволюция, потом усиление, закрывающее сочетание, потом самое редкое; в событиях — без проклятий и засад
        case best
        /// Ничего не брать (замер без усилений или с набором `-demoPerks`), от событий отказываться
        case none
    }

    let style: Style
    var rng: SeededGenerator

    init(style: Style, seed: UInt64?) {
        self.style = style
        rng = SeededGenerator(seed: seed ?? .random(in: 0...(.max)))
    }

    enum Pick { case perk(RunPerk), evolution(WeaponEvolution.Offer) }

    mutating func pick(_ offer: [RunPerk], evolution: WeaponEvolution.Offer?, taken: [RunPerk]) -> Pick? {
        // Эволюция занимает последнюю карточку, как в окне
        let all = offer.prefix(evolution == nil ? 3 : 2).map(Pick.perk) + (evolution.map { [Pick.evolution($0)] } ?? [])
        switch style {
        case .none: return nil
        case .random: return all.randomElement(using: &rng)
        case .first: return all.first
        case .best:
            if let evolution { return .evolution(evolution) }
            func score(_ p: RunPerk) -> Int {
                (SynergyDef.completed(by: p, taken: taken) == nil ? 0 : 10) + (PerkRarity.allCases.firstIndex(of: p.rarity) ?? 0)
            }
            return offer.enumerated().max { (score($0.element), -$0.offset) < (score($1.element), -$1.offset) }.map { .perk($0.element) }
        }
    }

    /// Номер ответа; nil — отказ
    mutating func answer(_ event: RunEventDef, canPay: (RunEventDef.Choice) -> Bool) -> Int? {
        let open = event.choices.indices.filter { !event.choices[$0].isDecline && canPay(event.choices[$0]) }
        switch style {
        case .none: return nil
        case .first: return open.first
        case .random: return (open.map(Optional.some) + [nil]).randomElement(using: &rng) ?? nil
        case .best: return open.first { i in !(event.choices[i].outcomes ?? []).contains { $0.curse != nil || $0.ambush != nil } }
        }
    }
}
#endif
