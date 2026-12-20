import Foundation

/// Временные баффы из сундука (`props/buff_chest`, выпадает из ящиков). В TS сундук выбирал
/// из списка имён, которых в игре нет (speed, damage, fire_rate…), и работала только
/// регенерация; здесь — шесть настоящих баффов TS (PlayerBuffType), у infinitive_ammo
/// и vampirism эффект дописан (в TS их проверок не было).
enum PlayerBuff: String, CaseIterable {
    case adrenaline, defence, regeneration, unstoppable, vampirism
    case infiniteAmmo = "infinitive_ammo"

    /// Сколько держится бафф из сундука (TS: 20 000 мс)
    static let chestDuration: TimeInterval = 20

    /// Что выпадает из сундука — список пакета (`content/upgrades.json`, `chestBuffs`)
    static var chestPool: [PlayerBuff] { GameContent.current.chestBuffs }

    /// Иконка в HUD — набор hd_* из assets/buffs
    var iconName: String { "hd_\(rawValue)" }

    var title: String {
        switch self {
        case .adrenaline: return L("ADRENALINE: SPEED & FIRE RATE")
        case .defence: return L("DEFENCE: HALF DAMAGE")
        case .regeneration: return L("REGENERATION")
        case .unstoppable: return L("UNSTOPPABLE: NO STUN OR SLOW")
        case .vampirism: return L("VAMPIRISM: HEAL ON HIT")
        case .infiniteAmmo: return L("INFINITE AMMO")
        }
    }
}
