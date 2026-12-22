import Foundation

/// Биом: фон + тематические препятствия (коллизии) и пропсы (декор).
/// Сопоставление по именам файлов из obstacles/ и props/.
struct Biome: Decodable {
    /// Препятствие или декор: имя файла, вес в рулетке, масштаб картинки.
    /// Размер в мире = сторона картинки (688/800 px) × scale × 1.32 (масштаб мира, как у героя) —
    /// так в 2.0.1/TS (themeObstacles.ts): ком плоти 688 × 0.4 × 1.32 ≈ 363 = 5.2 роста героя,
    /// на скриншоте волны 102 — 5.3.
    struct Item: Decodable {
        let name: String
        let weight: Double
        let scale: CGFloat
        /// Можно срубить или разбить: столько ударов (урона) выдерживает, потом разваливается на куски с добычей,
        /// как ящик (`CrateNode`). nil — стоит вечно
        var hp: Int? = nil
        /// Падает, как дерево («TIMBER!»), а не разваливается: урон врагам по длине ствола. Только вместе с `hp`
        var crush: Int? = nil
        /// На этом месте — ящик с лутом движка (`props/crate`, свой размер; `name` и `scale` записи не берутся)
        /// Декор-ловушка: герой, стоящий на нём, получает статус (`{"kind": "poison", "duration": 2}` — ядовитая
        /// лужа, `slow` — топь); проходимый, враги не страдают
        var hazard: ContentStatus? = nil
        var lootCrate: Bool = false
        /// «Жизнь» без своих кадров (`obstacles_anim`): блок движка `PropsManager.animate` и его числа
        var anim: Anim? = nil
        /// Дымок над предметом: точки в пикселях картинки 688×688 от верхнего левого угла
        var vapor: [Vapor]? = nil

        private enum Keys: String, CodingKey { case name, weight, scale, hp, crush, lootCrate, anim, vapor, hazard }
        init(name: String, weight: Double, scale: CGFloat) {
            self.name = name
            self.weight = weight
            self.scale = scale
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            name = try c.decode(String.self, forKey: .name)
            weight = try c.decode(Double.self, forKey: .weight)
            scale = try c.decode(CGFloat.self, forKey: .scale)
            hp = try c.decodeIfPresent(Int.self, forKey: .hp)
            crush = try c.decodeIfPresent(Int.self, forKey: .crush)
            lootCrate = try c.decodeIfPresent(Bool.self, forKey: .lootCrate) ?? false
            anim = try c.decodeIfPresent(Anim.self, forKey: .anim)
            vapor = try c.decodeIfPresent([Vapor].self, forKey: .vapor)
            hazard = try c.decodeIfPresent(ContentStatus.self, forKey: .hazard)
        }
    }

    /// Блок «жизни» предмета: `kind` и его числа (что нужно каждому — `content/README.md`)
    struct Anim: Decodable {
        enum Kind: String, Decodable {
            /// Вращается по часовой: оборот за `period`
            case spin
            /// Моргает (веко) раз в несколько секунд
            case blink
            /// Извивается (личинка)
            case squirm
            /// Мерцает экраном: короткие провалы яркости
            case flicker
            /// Наливается цветом `color` на долю `amount` и гаснет, цикл `period`
            case pulse
            /// Качается на угол ±`angle`, цикл `period`
            case sway
            /// Покачивается на воде
            case bob
            /// Дышит: растягивается на `amount` по высоте (по ширине — вдвое меньше), цикл `period`
            case breathe
            /// Дрожит (работающая машина)
            case rattle
            /// Пламя: дрожит и вспыхивает цветом `color` (`amount`, `period`)
            case flame
        }
        let kind: Kind
        var color: ContentColor?
        var amount: CGFloat?
        var period: Double?
        var angle: CGFloat?

        /// Чего не хватает блоку (для проверки пакета); nil — всё на месте
        var missing: String? {
            switch kind {
            case .spin: return period == nil ? "period" : nil
            case .pulse, .flame: return color == nil ? "color" : amount == nil ? "amount" : period == nil ? "period" : nil
            case .sway: return angle == nil ? "angle" : period == nil ? "period" : nil
            case .breathe: return amount == nil ? "amount" : period == nil ? "period" : nil
            case .blink, .squirm, .flicker, .bob, .rattle: return nil
            }
        }
    }

    /// Источник дымка: точка (`x`, `y` в пикселях 688×688), цвет, размер клуба
    struct Vapor: Decodable {
        let x: CGFloat
        let y: CGFloat
        let color: ContentColor
        let size: CGFloat
    }

    let name: String
    let obstacles: [Item]
    let props: [Item]
    /// Туман и частицы в воздухе (`WorldAmbience`); nil — без тумана и частиц
    var ambience: Ambience? = nil
    /// Кто здесь водится чаще или реже: множитель веса в рулетке волны по id врага (`{"toad": 3, "owl": 0.5}`);
    /// нет записи — 1. Открывает врагов не раньше их `unlockWave`
    var enemies: [String: Double]? = nil
    /// Название карты (ключ перевода): баннер при входе в неё; нет — без баннера
    var title: String? = nil
    /// Под крышей (пещера, дупло): ни погоды, ни времени суток (`world.json`)
    var indoor: Bool? = nil

    /// Атмосфера биома из пакета: туман цвета `fog` плотностью `fogAlpha` и частицы — `drift` (плывут: пыль,
    /// снег, пыльца), `rise` (поднимаются: угли, искры), `twinkle` (мерцают на месте: светлячки), `fall` (падают со
    /// скоростью `speed` под наклоном `slant`; `streak` — штрихами, как дождь, иначе хлопьями)
    struct Ambience: Decodable {
        let fog: ContentColor
        let fogAlpha: CGFloat
        let particles: Particles?

        private enum Keys: String, CodingKey { case fog, fogAlpha, particles }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            fog = try c.decode(ContentColor.self, forKey: .fog)
            fogAlpha = try c.decodeIfPresent(CGFloat.self, forKey: .fogAlpha) ?? 0.1
            particles = try c.decodeIfPresent(Particles.self, forKey: .particles)
        }

        struct Particles: Decodable {
            let kind: String
            let color: ContentColor
            let rate: CGFloat
            let size: CGFloat
            let glow: Bool
            /// Только `fall`: скорость, единиц мира/с, наклон (0 — отвесно, 0.3 — заметно вбок) и штрихи вместо хлопьев
            let speed: CGFloat
            let slant: CGFloat
            let streak: Bool

            static let shape = PackShape.fields("kind", "color", "rate", "size", "glow", "speed", "slant", "streak")
            private enum Keys: String, CodingKey { case kind, color, rate, size, glow, speed, slant, streak }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: Keys.self)
                kind = try c.decode(String.self, forKey: .kind)
                color = try c.decode(ContentColor.self, forKey: .color)
                rate = try c.decodeIfPresent(CGFloat.self, forKey: .rate) ?? 6
                size = try c.decodeIfPresent(CGFloat.self, forKey: .size) ?? 1.2
                glow = try c.decodeIfPresent(Bool.self, forKey: .glow) ?? false
                speed = try c.decodeIfPresent(CGFloat.self, forKey: .speed) ?? 900
                slant = try c.decodeIfPresent(CGFloat.self, forKey: .slant) ?? 0.15
                streak = try c.decodeIfPresent(Bool.self, forKey: .streak) ?? false
            }
        }
    }

    /// Биомы пакета игры (`content/biomes.json`; у зомби-игры — 19: 10 по волнам, генерики и карты задания дня)
    static var all: [Biome] { GameContent.current.biomes.list }

    static func forDaily(_ goal: DailyChallenge.Goal) -> Biome {
        let daily = GameContent.current.biomes.daily
        let name: String?
        switch goal {
        case .survive: name = daily.survive
        case .kill: name = daily.kill
        case .elites: name = daily.elites
        case .boss: name = daily.boss
        }
        return name.flatMap(named) ?? forWave(1)
    }

    static func random() -> Biome {
        all.randomElement()!
    }

    static func named(_ name: String) -> Biome? { all.first { $0.name == name } }

    /// Биом волны: по `wavesPerBiome` волн на каждый из `waveOrder` (у зомби-игры — 10 по 10, как в 2.0.1),
    /// дальше последний (на скриншоте 2.0.1 волны 102 — bg_flesh)
    static func forWave(_ wave: Int) -> Biome {
        let biomes = GameContent.current.biomes
        let order = biomes.waveOrder
        let index = min(order.count - 1, max(0, (wave - 1) / max(1, biomes.wavesPerBiome)))
        return named(order[index])!
    }
}

/// Файл `content/biomes.json`
struct BiomesFile: Decodable {
    /// Карты задания дня по виду цели (нет — биом первой волны)
    struct Daily: Decodable {
        var survive: String?
        var kill: String?
        var elites: String?
        var boss: String?
    }
    let biomes: [Biome]
    let waveOrder: [String]
    let wavesPerBiome: Int
    let daily: Daily

    var list: [Biome] { biomes }
}
