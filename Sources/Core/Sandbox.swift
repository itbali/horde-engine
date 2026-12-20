#if DEBUG
import Foundation

/// Полигон (только отладочная сборка; 18.12.2026): забег, после которого сохранение остаётся как было.
/// Карта и волна — на выбор, враги по умолчанию не выходят (пустая карта: ходить, вызывать нужных
/// из DEV-панели, менять ствол, класс, навыки). Ничего не пишется на диск; на выходе в меню или
/// оружейную прогресс, рюкзак и история забегов возвращаются к снимку при входе.
/// Состояние — на процесс, а не на сцену: сцена забега пересоздаётся (повтор волны, смена класса,
/// задание из панели), полигон остаётся. Процесс убит в полигоне — на диске сохранение до входа.
enum Sandbox {
    /// Что после закрытой волны: следующая (как в забеге), та же заново, та же — и стоит, пока не включить
    enum AfterWave: String, CaseIterable {
        case next, again, stop

        var title: String {
            switch self {
            case .next: return "AFTER: NEXT"
            case .again: return "AFTER: REPEAT"
            case .stop: return "AFTER: STOP"
            }
        }
    }

    static private(set) var isActive = false
    /// Карта (имя биома); nil — по волне, как в забеге
    static var mapName: String?
    static var wave = 1
    /// Враги волны выходят; false — волна стоит (`WaveSystem.debugHold`), на карте никого
    static var enemies = false
    /// По умолчанию STOP: волна не уходит дальше и после неё стоит (просьба владельца — «чтобы дальше прогресс не шёл»)
    static var afterWave: AfterWave = .stop

    private static var snapshot: (progress: ProgressionData, inventory: InventoryData, history: RunHistory.Stored)?

    static var map: Biome? { mapName.flatMap { name in Biome.all.first { $0.name == name } } }

    /// Карты полигона: волновые по порядку забега (`waveOrder`), остальные биомы, карты заданий дня — без повторов
    static var maps: [String] {
        let biomes = GameContent.current.biomes
        let daily = [biomes.daily.survive, biomes.daily.kill, biomes.daily.elites, biomes.daily.boss].compactMap { $0 }
        var out: [String] = []
        for name in biomes.waveOrder + Biome.all.map(\.name).filter({ !daily.contains($0) }) + daily where !out.contains(name) {
            out.append(name)
        }
        return out
    }

    /// Подпись карты на кнопке — не длиннее 13 знаков: слова имени заглавными, длинное — первые слова
    /// (`wasteland_floor` → WASTELAND)
    static func title(_ map: String) -> String {
        var words = map.uppercased().split(separator: "_").map(String.init)
        while words.count > 1, words.joined(separator: " ").count > 13 { words.removeLast() }
        return String(words.joined(separator: " ").prefix(13))
    }

    /// Вход: несохранённое — на диск, снимок всех трёх хранилищ, запись на диск выключена
    static func enter() {
        guard !isActive else { return }
        ProgressionStore.saveNow()
        snapshot = (ProgressionStore.data, InventoryStore.data, RunHistory.stored)
        isActive = true
        log("enter")
    }

    /// Строка в лог проверки: что в сохранении (в памяти) сейчас
    private static func log(_ step: String) {
        let data = ProgressionStore.data
        print("SANDBOX \(step) coins=\(data.coins) maxWave=\(data.maxWaveReached) class=\(data.selectedClass ?? "-") " +
              "loadout=\(data.skillLoadout) backpack=\(InventoryStore.data.backpack.count) runs=\(RunHistory.stored.runsTotal)")
    }

    /// Выход: хранилища — к снимку (пока запись выключена: на диске и так он), затем запись включается
    static func exit() {
        guard isActive else { return }
        if let snapshot {
            ProgressionStore.data = snapshot.progress
            InventoryStore.data = snapshot.inventory
            RunHistory.debugRestore(snapshot.history)
        }
        snapshot = nil
        isActive = false
        log("exit")
    }

    /// Тесты: настройки полигона по умолчанию
    static func resetSetup() {
        mapName = nil
        wave = 1
        enemies = false
        afterWave = .stop
    }
}
#endif
