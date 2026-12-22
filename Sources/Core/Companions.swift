import Foundation

/// Спутники игрока: куплен ли, кто выбран, какого уровня. Хранится в сохранении (`ProgressionData.companions` — id → убийства
/// вместе с ним, `companion` — кто ходит с героем)
enum Companions {
    static var file: CompanionsFile? { GameContent.current.companions }
    static var all: [CompanionDef] { file?.companions ?? [] }
    static var maxLevel: Int { (file?.levels.count ?? 0) + 1 }

    static func level(kills: Int) -> Int { 1 + (file?.levels.filter { kills >= $0 }.count ?? 0) }
    /// Сколько убийств на уровень
    static func kills(for level: Int) -> Int { level <= 1 ? 0 : file.map { $0.levels.isEmpty ? 0 : $0.levels[min(level - 1, $0.levels.count) - 1] } ?? 0 }
    /// Убийств до следующего уровня (nil — последний)
    static func nextLevel(kills: Int) -> Int? { file?.levels.first { kills < $0 } }

    static func current(_ data: ProgressionData) -> (def: CompanionDef, level: Int)? {
        guard let id = data.companion, let kills = data.companions[id], let def = all.first(where: { $0.id == id }) else { return nil }
        return (def, level(kills: kills))
    }

    static func isUnlocked(_ def: CompanionDef, _ data: ProgressionData) -> Bool {
        data.prestige > 0 || data.maxWaveReached >= def.unlockWave ?? 1
    }

    /// Купить и сразу взять с собой; false — уже есть, рано или не хватает монет
    static func buy(_ def: CompanionDef, _ data: inout ProgressionData) -> Bool {
        guard data.companions[def.id] == nil, isUnlocked(def, data), data.coins >= def.price else { return false }
        data.coins -= def.price
        data.companions[def.id] = 0
        data.companion = def.id
        return true
    }

    /// Взять с собой или оставить дома
    static func toggle(_ def: CompanionDef, _ data: inout ProgressionData) {
        guard data.companions[def.id] != nil else { return }
        data.companion = data.companion == def.id ? nil : def.id
    }

    /// Убийства забега: спутник растёт. Возвращает новый уровень, если он вырос
    static func grow(kills: Int, _ data: inout ProgressionData) -> Int? {
        guard kills > 0, let id = data.companion, let had = data.companions[id], all.contains(where: { $0.id == id }) else { return nil }
        data.companions[id] = had + kills
        let after = level(kills: had + kills)
        return after > level(kills: had) ? after : nil
    }

    /// Что умеет на этом уровне: «Бьёт на 12% урона твоего оружия», «Приносит добычу с 9 м»
    static func summary(_ def: CompanionDef, level: Int) -> [String] {
        var out: [String] = []
        if def.shoot != nil { out.append(L("Shoots for %d%% of your weapon damage", Int((def.share(level) * 100).rounded()))) }
        if def.collect != nil { out.append(L("Fetches loot from %d m away", Int((def.radius(level) / 40).rounded()))) }
        return out
    }

    /// «Уровень 3/10 · 420/700 убийств»
    static func progress(kills: Int) -> String {
        let level = level(kills: kills)
        guard let next = nextLevel(kills: kills) else { return L("Level %d (max)", level) }
        return L("Level %d/%d · %d/%d kills", level, maxLevel, kills, next)
    }
}
