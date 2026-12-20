import Foundation
@testable import HordeEngine

/// Пакеты игры в бандле тестов: базовый (`assets/content`) и пакеты скинов (`skins/<id>/content`).
/// Пакет скина собирается так же, как при запуске со скином: файл ищется сначала в скине, потом в базе
enum PackTestSupport {
    static var bundle: URL { Bundle.main.bundleURL }

    /// id скинов в бандле (в отладочной сборке — все из skins/)
    static func skinIDs() -> [String] {
        let dir = bundle.appendingPathComponent("skins")
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }

    /// Пакет скина `id` («base» — базовый пакет движка) — как его соберёт игра, запущенная с этим скином:
    /// целиком из скина, если у него своя папка content, иначе базовый (`AssetStore.packData`)
    static func load(_ id: String) throws -> GameContent {
        let root = id != "base" && hasContent(id) ? "skins/" + id : "assets"
        return try GameContent { name in
            try? Data(contentsOf: bundle.appendingPathComponent("\(root)/content/\(name).json"))
        }
    }

    /// Есть ли у скина своё содержимое (другая игра, а не перекраска)
    static func hasContent(_ id: String) -> Bool {
        FileManager.default.fileExists(atPath: bundle.appendingPathComponent("skins/\(id)/content").path)
    }

    /// Картинки, которые пакет запрашивает сам (свои файлы скина-игры): иконки стволов, спрайты и кадры врагов и боссов
    static func referencedArt(_ pack: GameContent) -> (files: Set<String>, folders: [String]) {
        var files = Set<String>(), folders: [String] = []
        for w in pack.weapons { files.insert("weapons/\(w.icon).webp") }
        for e in pack.enemies {
            files.insert("enemies/\(e.sprite).webp")
            folders.append("characters/enemy_\(e.sprite)")
        }
        for b in pack.bosses {
            files.insert("enemies/boss_\(b.sprite).webp")
            folders.append("characters/boss_\(b.sprite)")
        }
        for biome in pack.biomes.biomes {
            files.insert("backgrounds/bg_\(biome.name).webp")
            for item in biome.obstacles { files.insert("obstacles/\(item.name).webp"); folders.append("obstacles_anim/\(item.name)") }
            for item in biome.props { files.insert("props/\(item.name).webp"); folders.append("obstacles_anim/\(item.name)") }
        }
        return (files, folders)
    }

    /// Ключи перевода, которые объявляет пакет (имена и описания)
    static func textKeys(_ pack: GameContent) -> Set<String> {
        Set(pack.weapons.map(\.name) + pack.enemies.flatMap { [$0.name, $0.about] } + pack.bosses.flatMap { [$0.name, $0.about] })
    }
}
