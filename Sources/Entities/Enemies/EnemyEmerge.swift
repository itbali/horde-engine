import SpriteKit

/// Появление врагов и боссов у всех на виду: кадры смерти задом наперёд — встаёт из своих останков,
/// а вокруг — эффекты стиля, который выбрал пакет (`emerge`: земля, кислота, искры, туман…). Формат тот же, что у
/// постановки смерти босса (`BossDeathScript`): длительность кадров и эффекты по кадрам.
enum EnemyEmerge {
    /// Доля врагов волны, которые вылезают в кадре, а не приходят из-за края (`rules.json` → `waves.emerge`)
    static func share(wave: Int) -> Double {
        #if DEBUG
        // `-demoEmerge` — вылезают все (проверка появления)
        if forceAll { return 1 }
        #endif
        let emerge = GameRules.current.waves.emerge
        return wave < emerge.fromWave ? 0 : emerge.share
    }
    #if DEBUG
    private static let forceAll = ProcessInfo.processInfo.arguments.contains("-demoEmerge")
    #endif

    /// Ближе этого к герою враг не вылезает — успеть увидеть и отойти
    static var minDistance: CGFloat { CGFloat(GameRules.current.waves.emerge.minDistance) }

    private static func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> SKColor {
        SKColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }

    private static let dirt = [c(110, 85, 55), c(80, 62, 40), c(140, 112, 75)]
    private static let dust = c(150, 130, 100)

    typealias Beat = BossDeathScript.Beat

    /// Обычный враг: 6 кадров смерти назад + эффекты стиля `emerge` из пакета. `fadeIn` — проступает из прозрачности
    static func script(for type: EnemyType) -> (script: BossDeathScript, fadeIn: Bool) {
        script(style: type.def.emerge) ?? script(style: defaultStyle)!
    }

    /// Стиль врага без `emerge` в пакете
    static let defaultStyle = "dirt"

    /// Стили появления врага (`enemies.json` → `emerge`), что видно — `content/README.md`; nil — такого нет
    static func script(style: String) -> (script: BossDeathScript, fadeIn: Bool)? {
        func even(_ t: TimeInterval) -> [TimeInterval] { Array(repeating: t, count: 6) }
        switch style {
        case "dirt":
            return (BossDeathScript(timings: even(0.12), hold: 0, beats: [
                Beat(0, .debris(colors: dirt, count: 8, spread: 0.5, pieceSize: 0.07)),
                Beat(0, .wisps(dust, count: 5, spread: 0.4, rise: 0.25, duration: 0.8)),
            ]), false)
        case "dirt_dash":
            return (BossDeathScript(timings: even(0.06), hold: 0, beats: [
                Beat(0, .debris(colors: dirt, count: 6, spread: 0.6, pieceSize: 0.06)),
            ]), false)
        case "dirt_swarm":
            return (BossDeathScript(timings: even(0.1), hold: 0, beats: [
                Beat(0, .debris(colors: dirt, count: 12, spread: 0.6, pieceSize: 0.05)),
                Beat(2, .wisps(dust, count: 6, spread: 0.5, rise: 0.2, duration: 0.7)),
            ]), false)
        case "quake":
            return (BossDeathScript(timings: even(0.16), hold: 0, beats: [
                Beat(0, .vfx("shockwave", dy: -0.4, size: 1.4, tint: dust, under: true)),
                Beat(0, .debris(colors: dirt, count: 14, spread: 0.7, pieceSize: 0.08)),
                Beat(0, .shake(3, 0.2)),
            ]), false)
        case "dirt_clank":
            return (BossDeathScript(timings: even(0.13), hold: 0, beats: [
                Beat(0, .debris(colors: dirt, count: 8, spread: 0.5, pieceSize: 0.07)),
                Beat(5, .vfx("hits", anim: "impact", dy: 0.1, size: 0.45, tint: c(220, 230, 255))),
            ]), false)
        case "acid_swell":
            // Кадров смерти нет (он взрывается) — вспухает из кислотной лужи
            return (BossDeathScript(timings: [], hold: 0, beats: [
                Beat(0, .vfx("acid", anim: "splash", dy: -0.2, size: 0.9)),
                Beat(0, .wisps(c(150, 220, 60), count: 6, spread: 0.4, rise: 0.4, duration: 0.8)),
            ]), true)
        case "spirit":
            return (BossDeathScript(timings: even(0.14), hold: 0, beats: [
                Beat(0, .wisps(c(150, 230, 220), count: 10, spread: 0.4, rise: 0.6, duration: 1.0)),
                Beat(3, .vfx("emp", dy: 0.05, size: 0.9, tint: c(150, 230, 220), alpha: 0.6)),
            ]), true)
        case "acid_splat":
            return (BossDeathScript(timings: even(0.12), hold: 0, beats: [
                Beat(0, .vfx("splat", dy: -0.35, size: 1.1, tint: c(140, 200, 40), under: true)),
                Beat(0, .debris(colors: [c(140, 200, 40), c(90, 150, 30)], count: 8, spread: 0.5, pieceSize: 0.05)),
            ]), false)
        case "dirt_shout":
            return (BossDeathScript(timings: even(0.12), hold: 0, beats: [
                Beat(0, .debris(colors: dirt, count: 8, spread: 0.5, pieceSize: 0.07)),
                Beat(5, .vfx("shockwave", dy: 0.2, size: 1.3, tint: c(230, 220, 255), alpha: 0.7)),
            ]), false)
        case "radiation":
            return (BossDeathScript(timings: even(0.13), hold: 0, beats: [
                Beat(0, .vfx("heal", dy: -0.1, size: 1.2, tint: c(120, 255, 90))),
                Beat(1, .wisps(c(140, 255, 100), count: 8, spread: 0.4, rise: 0.6, duration: 1.0)),
            ]), false)
        case "crystal":
            return (BossDeathScript(timings: even(0.12), hold: 0, beats: [
                Beat(0, .vfx("ice_shatter", dy: 0, size: 1.1, tint: c(190, 120, 255))),
                Beat(3, .vfx("tesla_bolt", anim: "impact", dy: 0.15, size: 0.4, tint: c(210, 140, 255))),
            ]), false)
        case "embers":
            return (BossDeathScript(timings: even(0.12), hold: 0, beats: [
                Beat(0, .wisps(c(255, 140, 40), count: 12, spread: 0.4, rise: 0.7, duration: 1.0)),
                Beat(4, .vfx("explosion", dy: 0.1, size: 0.8)),
            ]), false)
        case "sparks":
            return (BossDeathScript(timings: even(0.13), hold: 0, beats: [
                Beat(0, .debris(colors: [c(90, 90, 95), c(150, 90, 50)], count: 8, spread: 0.5, pieceSize: 0.06)),
                Beat(2, .scatter("tesla_bolt", anim: "impact", count: 2, spread: 0.3, size: 0.35, tint: c(130, 220, 255))),
            ]), false)
        case "dirt_brisk":
            return (BossDeathScript(timings: even(0.11), hold: 0, beats: [
                Beat(0, .debris(colors: dirt, count: 8, spread: 0.5, pieceSize: 0.07)),
                Beat(0, .wisps(dust, count: 5, spread: 0.4, rise: 0.25, duration: 0.8)),
            ]), false)
        case "dig":
            // Землерой и так из земли: больше комьев
            return (BossDeathScript(timings: even(0.1), hold: 0, beats: [
                Beat(0, .debris(colors: dirt, count: 16, spread: 0.7, pieceSize: 0.08)),
                Beat(0, .vfx("shockwave", dy: -0.4, size: 1.1, tint: dust, under: true)),
            ]), false)
        case "acid_dirt":
            return (BossDeathScript(timings: even(0.11), hold: 0, beats: [
                Beat(0, .vfx("acid", anim: "splash", dy: -0.2, size: 0.9)),
                Beat(0, .debris(colors: dirt, count: 6, spread: 0.5, pieceSize: 0.07)),
            ]), false)
        case "green_mist":
            // Плащ поднимается с земли, в нём собирается тело — зелёные огоньки
            return (BossDeathScript(timings: even(0.12), hold: 0, beats: [
                Beat(0, .wisps(c(140, 230, 90), count: 10, spread: 0.4, rise: 0.7, duration: 1.0)),
                Beat(3, .vfx("spectral_mist", anim: "burst", dy: 0.1, size: 0.9, tint: c(140, 230, 90))),
            ]), false)
        case "ice":
            // Из кучи льда собирается ледяной
            return (BossDeathScript(timings: even(0.11), hold: 0, beats: [
                Beat(0, .vfx("ice_shatter", dy: 0, size: 1.0)),
                Beat(0, .debris(colors: [c(200, 230, 255), c(150, 200, 240)], count: 8, spread: 0.5, pieceSize: 0.06)),
            ]), false)
        case "dirt_puff":
            // Крыс выпускает король, из земли они не вылезают; на всякий случай — короткая пыль
            return (BossDeathScript(timings: even(0.06), hold: 0, beats: [
                Beat(0, .debris(colors: dirt, count: 4, spread: 0.5, pieceSize: 0.08)),
            ]), false)
        default:
            return nil
        }
    }

    /// Выход босса: встаёт из своих останков (кадры смерти назад, медленнее), со своими эффектами
    static func boss(_ type: BossType) -> BossDeathScript {
        boss(style: type.def.emerge, death: BossDeathScript.script(for: type))
            ?? boss(style: bossDefaultStyle, death: BossDeathScript.script(for: type))!
    }

    /// Стиль босса без `emerge` в пакете
    static let bossDefaultStyle = "dust"

    /// Стили выхода босса (`bosses.json` → `emerge`); ритм — кадры его постановки смерти (`death`) назад,
    /// медленнее. nil — такого стиля нет
    static func boss(style: String, death: BossDeathScript) -> BossDeathScript? {
        let timings = death.timings.reversed().map { max(0.12, $0 * 1.2) }
        let beats: [Beat]
        switch style {
        case "crystal":
            beats = [Beat(0, .vfx("ice_shatter", size: 1.6, tint: c(200, 90, 255))),
                     Beat(4, .vfx("emp", dy: 0.1, size: 1.2, tint: c(200, 90, 255))),
                     Beat(7, .flash(c(200, 90, 255), alpha: 0.2)), Beat(7, .shake(8, 0.3))]
        case "quake":
            beats = [Beat(0, .vfx("shockwave", dy: -0.4, size: 2.0, tint: dust, under: true)),
                     Beat(0, .debris(colors: dirt, count: 16, spread: 0.9, pieceSize: 0.07)),
                     Beat(0, .shake(10, 0.4)), Beat(6, .shake(6, 0.3))]
        case "smoke_eyes":
            beats = [Beat(0, .vfx("poison_cloud", dy: -0.2, size: 1.2, tint: c(70, 40, 100), alpha: 0.5)),
                     Beat(1, .wisps(c(70, 40, 100), count: 14, spread: 0.5, rise: 0.8, duration: 1.6)),
                     Beat(6, .vfx("hits", anim: "impact", dx: -0.06, dy: 0.3, size: 0.3, tint: c(255, 60, 40))),
                     Beat(6, .vfx("hits", anim: "impact", dx: 0.06, dy: 0.3, size: 0.3, tint: c(255, 60, 40)))]
        case "surge":
            beats = [Beat(0, .vfx("emp", dy: -0.2, size: 1.4, tint: c(255, 60, 200))),
                     Beat(3, .vfx("emp", dy: 0.1, size: 1.6, tint: c(255, 60, 200))),
                     Beat(7, .flash(c(255, 60, 200), alpha: 0.25)), Beat(7, .shake(12, 0.45)),
                     Beat(7, .vfx("shockwave", dy: -0.3, size: 2.2, tint: c(255, 60, 200)))]
        case "acid_cloud":
            beats = [Beat(0, .vfx("acid", anim: "splash", dy: -0.2, size: 1.4)),
                     Beat(2, .wisps(c(120, 230, 60), count: 12, spread: 0.5, rise: 0.6, duration: 1.4)),
                     Beat(5, .vfx("poison_cloud", dy: 0, size: 1.3, alpha: 0.4))]
        case "spirit":
            beats = [Beat(0, .wisps(c(110, 255, 200), count: 16, spread: 0.5, rise: 0.9, duration: 1.8)),
                     Beat(6, .vfx("emp", dy: 0.1, size: 1.2, tint: c(110, 255, 200))),
                     Beat(7, .flash(c(110, 255, 200), alpha: 0.15))]
        case "blood":
            beats = [Beat(0, .vfx("splat", dy: -0.35, size: 1.9, tint: c(150, 20, 20), under: true)),
                     Beat(2, .scatter("splat", count: 3, spread: 0.5, size: 0.45, tint: c(150, 20, 20), interval: 0.1)),
                     Beat(7, .shake(8, 0.35))]
        case "sparks":
            beats = [Beat(0, .wisps(c(90, 90, 90), count: 10, spread: 0.6, rise: 0.8, duration: 1.6)),
                     Beat(2, .scatter("tesla_bolt", anim: "impact", count: 3, spread: 0.4, size: 0.4, tint: c(130, 220, 255))),
                     Beat(7, .vfx("hits", anim: "muzzle", dx: 0.3, dy: 0.4, size: 0.5)), Beat(7, .shake(7, 0.3))]
        case "slime":
            beats = [Beat(0, .vfx("splat", dy: -0.3, size: 1.7, tint: c(140, 200, 60), under: true)),
                     Beat(3, .scatter("acid", anim: "splash", count: 4, spread: 0.5, size: 0.45, interval: 0.1))]
        case "embers":
            beats = [Beat(0, .wisps(c(255, 140, 40), count: 14, spread: 0.5, rise: 0.8, duration: 1.6)),
                     Beat(5, .vfx("explosion", dy: 0.1, size: 1.4)), Beat(5, .shake(8, 0.3))]
        case "dust_slam":
            // Поднимается со своего щита, щит и мегафон последними
            beats = [Beat(0, .vfx("shockwave", dy: -0.4, size: 1.4, tint: dust, under: true)),
                     Beat(0, .debris(colors: dirt, count: 12, spread: 0.7, pieceSize: 0.07)),
                     Beat(6, .shake(7, 0.3))]
        case "swamp":
            // Встаёт из болотной лужи
            beats = [Beat(0, .vfx("splat", dy: -0.35, size: 1.4, tint: c(70, 110, 40), under: true)),
                     Beat(1, .wisps(c(140, 230, 90), count: 12, spread: 0.5, rise: 0.7, duration: 1.4)),
                     Beat(6, .vfx("spectral_mist", anim: "burst", dy: 0.1, size: 1.1, tint: c(140, 230, 90)))]
        case "blood_dust":
            // Встаёт из лужи крови, тесак последним
            beats = [Beat(0, .vfx("splat", dy: -0.35, size: 1.4, tint: c(140, 20, 20), under: true)),
                     Beat(0, .debris(colors: dirt, count: 10, spread: 0.7, pieceSize: 0.07)),
                     Beat(6, .shake(6, 0.3))]
        case "fur":
            // Крысы сбегаются обратно на спину, король поднимается из кучи
            beats = [Beat(0, .debris(colors: [c(110, 95, 85), c(80, 68, 60), c(200, 130, 140)], count: 14,
                                     spread: 0.8, pieceSize: 0.06)),
                     Beat(1, .wisps(dust, count: 8, spread: 0.6, rise: 0.3, duration: 1.2)),
                     Beat(6, .shake(5, 0.3))]
        case "dust":
            // Пыль и обломки
            beats = [Beat(0, .vfx("shockwave", dy: -0.4, size: 1.4, tint: dust, under: true)),
                     Beat(0, .debris(colors: dirt, count: 12, spread: 0.7, pieceSize: 0.07)),
                     Beat(6, .shake(6, 0.3))]
        default:
            return nil
        }
        return BossDeathScript(timings: timings, hold: 0, beats: beats)
    }
}
