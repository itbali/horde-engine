import SpriteKit

/// Бестиарий (вкладка «Коллекции», 17.12.2026; есть в веб-версии): виды врагов, мини-боссы и боссы пакета (у первой игры — 20, 4 и 10).
/// Знаком — кто уже встречался: волна его появления пройдена (`maxWaveReached`), он убит или запомнен
/// в `bestiarySeen` (туда же всё знакомое переписывается перед престижем — он сбрасывает волны).
/// Задание дня прогресс не трогает, поэтому и бестиарий из него не пополняется.
/// Описания — по поведению в этой игре (у веб-версии атаки другие)
enum Bestiary {
    enum Entry: Equatable {
        case enemy(EnemyType)
        case boss(BossType)

        /// Ключ в сохранении: «walker», «boss_brute»
        var id: String {
            switch self {
            case .enemy(let type): return type.rawValue
            case .boss(let type): return "boss_" + type.rawValue
            }
        }

        var isBoss: Bool {
            if case .boss = self { return true }
            return false
        }

        /// Волна, с которой встречается: враг — порог пула спавна, босс — его боссовая волна
        var firstWave: Int {
            switch self {
            // Только призываемые (крыса) — с волны первого босса, который их зовёт; мини-боссы — со своей (5, 15)
            case .enemy(let type):
                guard type.isSummonOnly else { return type.unlockWave }
                return (BossType.miniRotation + BossType.rotation)
                    .filter { $0.def.summonPool.contains(type) }.map { Entry.boss($0).firstWave }.min() ?? Int.max
            case .boss(let type):
                let waves = GameRules.current.waves
                if let mini = BossType.miniRotation.firstIndex(of: type) { return waves.miniBossWave(index: mini) }
                return waves.bossWave(index: BossType.rotation.firstIndex(of: type) ?? 0)
            }
        }

        var name: String {
            switch self {
            case .boss(let type): return type.title
            case .enemy(let type): return L(type.def.name)
            }
        }

        var description: String {
            switch self {
            case .enemy(let type): return L(type.def.about)
            case .boss(let type): return L(type.def.about)
            }
        }

        /// Кадр ходьбы, как в бою (нарисованные кадры `characters/enemy_<вид>`), иначе спрайт 2.0.1
        var texture: SKTexture? {
            let folder: String
            let fallback: String
            switch self {
            case .enemy(let type): folder = EnemyAnimatorComponent.enemyFolder(type.art); fallback = type.art
            case .boss(let type): folder = EnemyAnimatorComponent.bossFolder(type.art); fallback = "boss_" + type.art
            }
            return AssetStore.optionalTexture(subdirectory: "characters/" + folder, "walk_01")
                ?? AssetStore.optionalTexture(subdirectory: "enemies", fallback)
        }
    }

    /// Враги — в порядке появления (крыса — с волны короля), за ними мини-боссы и боссы по волнам
    static let all: [Entry] =
        EnemyType.allCases.map(Entry.enemy).sorted { ($0.firstWave, $0.id) < ($1.firstWave, $1.id) }
        + BossType.miniRotation.map(Entry.boss) + BossType.rotation.map(Entry.boss)

    /// Знакомые по пройденным волнам и побеждённым боссам (так же заполняется `bestiarySeen` старых сохранений)
    static func reached(maxWave: Int, defeatedBosses: [String]) -> [String] {
        all.filter { maxWave >= $0.firstWave || ($0.isBoss && defeatedBosses.contains(String($0.id.dropFirst(5)))) }
            .map(\.id)
    }

    static func isKnown(_ entry: Entry, data: ProgressionData) -> Bool {
        data.bestiarySeen.contains(entry.id) || (data.enemyKills[entry.id] ?? 0) > 0
            || reached(maxWave: data.maxWaveReached, defeatedBosses: data.defeatedBosses).contains(entry.id)
    }

    static func knownIds(_ data: ProgressionData) -> [String] {
        all.filter { isKnown($0, data: data) }.map(\.id)
    }
}
