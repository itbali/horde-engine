@testable import HordeEngine

/// Содержимое пакета для тестов — по блокам поведения, а не по id: «враг с прыжком», «босс с рывком», «класс,
/// которому принадлежит удар оземь», «стартовый ствол». Так тесты движка не знают ни одной игры и годятся для любого
/// пакета (Timber Fury берёт часть этих тестов в свой таргет). Всё вычисляется при обращении: тест, которому блок не
/// нужен, его и не ищет. Нужного блока в пакете нет — понятное падение с названием блока.
enum PackPick {
    static func first<T>(_ what: String, in all: [T], where match: (T) -> Bool) -> T {
        guard let found = all.first(where: match) else { preconditionFailure("в пакете нет: \(what)") }
        return found
    }
}

extension EnemyDef.DeathEffect {
    /// Имя блока, как в `enemies.json` → `onDeath[].kind`
    var kind: String {
        switch self {
        case .spawn: return "spawn"
        case .blast: return "blast"
        case .toxicCloud: return "toxicCloud"
        case .split: return "split"
        case .iceSlick: return "iceSlick"
        }
    }
}

extension EnemyType {
    /// Первый в рулетке спавна враг с особой атакой `kind`
    static func special(_ kind: EnemyDef.Special.Kind) -> EnemyType {
        PackPick.first("враг с особой атакой \(kind)", in: allCases) { $0.def.special?.kind == kind }
    }

    /// Первый враг с блоком смерти `kind` (`spawn`, `blast`, `toxicCloud`, `split`, `iceSlick`)
    static func dying(_ kind: String) -> EnemyType {
        PackPick.first("враг с блоком смерти \(kind)", in: allCases) { $0.def.onDeath.contains { $0.kind == kind } }
    }

    /// Обычный враг первой волны: без особой атаки, блоков смерти, щита, брони и прочего — «рядовой» пакета
    static var basic: EnemyType {
        PackPick.first("рядовой враг первой волны", in: allCases) {
            let d = $0.def
            return d.unlockWave == 1 && d.special == nil && d.onDeath.isEmpty && !d.shield && !$0.stats.isEthereal
                && d.damageTaken == 1 && d.keepDistance == nil && d.contact == nil
        }
    }

    /// Щит спереди
    static var shielded: EnemyType { PackPick.first("враг со щитом", in: allCases) { $0.def.shield } }
    /// Сквозь стены и толпу
    static var ethereal: EnemyType { PackPick.first("бесплотный враг", in: allCases) { $0.stats.isEthereal } }
    /// Броня: множитель входящего урона меньше 1
    static var armored: EnemyType { PackPick.first("бронированный враг", in: allCases) { $0.def.damageTaken < 1 } }
    /// Только по призыву босса
    static var summonOnly: EnemyType { PackPick.first("враг только по призыву", in: allCases) { $0.isSummonOnly } }
    /// Издалека: держится поодаль и бьёт особой атакой (`rangedThreat`)
    static var rangedThreat: EnemyType { PackPick.first("враг rangedThreat", in: allCases) { $0.isRangedThreat } }
}

extension BossType {
    /// Первый босс пакета с механикой `mechanic`
    static func mechanic(_ mechanic: BossMechanic) -> BossType {
        PackPick.first("босс с механикой \(mechanic)", in: allCases) { $0.def.mechanic == mechanic }
    }
}

extension WeaponType {
    /// Ствол со снарядами «как винтовка»: по одной пуле, без очереди, магазин от 20 — для расчётов урона в секунду
    static var rifleLike: WeaponType {
        PackPick.first("ствол: одна пуля, без очереди, магазин от 20", in: allCases) {
            $0.def.melee == nil && $0.stats.pellets == 1 && $0.burst == 1 && $0.stats.magazine >= 20
        }
    }

    /// Любой ствол, кроме стартового (задание дня, лоадаут)
    static var other: WeaponType { PackPick.first("второй ствол", in: allCases) { $0 != .starting } }
}

extension PlayerClass {
    /// Класс, которому принадлежит навык `skill` (`skills.json` → `requiredClass`)
    static func owning(_ skill: String) -> PlayerClass {
        let owner = PackPick.first("навык \(skill) с классом", in: SkillDef.all) { $0.id == skill && $0.requiredClass != nil }
        return PlayerClass(rawValue: owner.requiredClass!)!
    }

    /// Класс удара оземь (`ground_slam`), мины и стены (`trap_mine`, `barricade`), облака (`poison_cloud`)
    static var slammer: PlayerClass { owning("ground_slam") }
    static var builder: PlayerClass { owning("trap_mine") }
    static var brewer: PlayerClass { owning("poison_cloud") }

    /// Развилки 30-й волны (в порядке файла) и ветки 100-й из `root`-й
    func roots() -> [ClassSpec] { ClassSpecs.options(self, tier: 30) }
    func branches(_ root: Int) -> [ClassSpec] { ClassSpecs.children(of: roots()[root]) }
}

extension ClassSpec {
    /// Первая развилка пакета, чьё изменение навыка подходит под `match`
    static func with(_ what: String, _ match: (ClassSpec) -> Bool) -> ClassSpec {
        PackPick.first("развилка: \(what)", in: ClassSpecs.all, where: match)
    }
}

extension EquipmentSetDef {
    /// Первый сет класса
    static func of(_ playerClass: PlayerClass) -> EquipmentSetDef {
        PackPick.first("сет класса \(playerClass)", in: EquipmentSets.all) { $0.targetClass == playerClass.rawValue }
    }

    /// Вещи сета в порядке файла
    var pieces: [ItemTemplate] { ItemTemplate.all.filter { $0.set == id } }
    /// Вещь сета в слот
    func piece(_ slot: ItemType) -> ItemTemplate {
        PackPick.first("\(id) — вещь в слот \(slot)", in: pieces) { $0.type == slot }
    }

    /// Первый сет, бонусы которого укорачивают рывок
    static var dash: EquipmentSetDef {
        PackPick.first("сет, укорачивающий рывок", in: EquipmentSets.all) { $0.bonuses.contains { $0.stats.dashCooldown < 0 } }
    }
}

extension RunPerk {
    /// Усиление с эффектом-блоком (`bloodlust`, `dashMine`) или первым под `match`
    static func with(_ what: String, _ match: (RunPerk) -> Bool) -> RunPerk {
        PackPick.first("усиление: \(what)", in: allCases, where: match)
    }
}
