import SpriteKit

/// Постановка смерти босса: стиль выбирает пакет (`death`). Кадры `boss_<тип>_death` (8 штук: стоит → гибнет →
/// остаётся лежать) идут со своим ритмом, а к кадрам привязаны эффекты — сцена играет их по `beats`.
/// Размеры и сдвиги эффектов — в долях роста босса, точка отсчёта — центр тела.
struct BossDeathScript {
    /// Длительность каждого кадра, с; последний держится `hold`, потом останки тают
    let timings: [TimeInterval]
    let hold: TimeInterval
    let beats: [Beat]

    struct Beat {
        let frame: Int
        let effect: Effect
        init(_ frame: Int, _ effect: Effect) {
            self.frame = frame
            self.effect = effect
        }
    }

    enum Effect {
        /// Покадровый эффект `VFX` (`under` — под телом, как лужа)
        case vfx(String, anim: String = "play", dx: CGFloat = 0, dy: CGFloat = 0, size: CGFloat,
                 tint: SKColor? = nil, under: Bool = false, speed: Double = 1, alpha: CGFloat = 1)
        /// Несколько одинаковых эффектов вразброс по телу, друг за другом
        case scatter(String, anim: String = "play", count: Int, spread: CGFloat, size: CGFloat,
                     tint: SKColor? = nil, interval: TimeInterval = 0.07)
        /// Обломки (осколки, куски плоти, железо): разлетаются от центра и падают
        case debris(colors: [SKColor], count: Int, spread: CGFloat, pieceSize: CGFloat)
        /// Струйки, дымки, угольки: поднимаются вверх и тают
        case wisps(SKColor, count: Int, spread: CGFloat, rise: CGFloat, duration: TimeInterval)
        /// Вспышка цветом по всему экрану
        case flash(SKColor, alpha: CGFloat)
        case shake(CGFloat, TimeInterval)
        case sound(SFXManager.Sound, Float)
    }

    var duration: TimeInterval { timings.reduce(0, +) }

    /// Момент начала кадра от начала смерти
    func time(ofFrame frame: Int) -> TimeInterval {
        timings.prefix(max(0, min(frame, timings.count))).reduce(0, +)
    }

    // MARK: - Постановки

    private static func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> SKColor {
        SKColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }

    /// Постановка смерти босса — стиль `death` из пакета
    static func script(for type: BossType) -> BossDeathScript {
        script(style: type.def.death) ?? script(style: defaultStyle)!
    }

    /// Стиль босса без `death` в пакете
    static let defaultStyle = "collapse"

    /// Стили смерти босса (`bosses.json` → `death`), что видно — `content/README.md`; nil — такого нет
    static func script(style: String) -> BossDeathScript? {
        switch style {
        case "shatter":
            // Сердцевина трескается, трещины бегут по телу, голем замирает — и разлетается осколками
            let shards = [c(160, 110, 200), c(120, 80, 160), c(200, 150, 235), c(90, 60, 120)]
            let violet = c(200, 90, 255)
            return BossDeathScript(timings: [0.22, 0.2, 0.2, 0.28, 0.08, 0.1, 0.14, 0.2], hold: 2.6, beats: [
                Beat(1, .shake(3, 0.2)),
                Beat(2, .vfx("tesla_bolt", anim: "impact", dx: 0.05, dy: 0.15, size: 0.5, tint: violet)),
                Beat(3, .vfx("emp", dy: 0.1, size: 1.2, tint: violet)),
                Beat(3, .shake(5, 0.25)),
                Beat(4, .vfx("ice_shatter", dy: 0.05, size: 1.7, tint: violet)),
                Beat(4, .debris(colors: shards, count: 18, spread: 0.9, pieceSize: 0.06)),
                Beat(4, .flash(violet, alpha: 0.25)),
                Beat(4, .shake(13, 0.45)),
                Beat(4, .sound(.explosion, 0.9)),
                Beat(6, .wisps(c(150, 110, 180), count: 6, spread: 0.6, rise: 0.5, duration: 1.4)),
            ])

        case "collapse":
            // Шатается, держась за грудь, падает на колени — и рушится лицом вниз, поднимая пыль
            let dust = c(150, 130, 100)
            return BossDeathScript(timings: [0.16, 0.2, 0.22, 0.16, 0.2, 0.14, 0.1, 0.2], hold: 2.8, beats: [
                Beat(3, .shake(6, 0.2)),
                Beat(3, .vfx("shockwave", dy: -0.45, size: 0.9, tint: dust, under: true)),
                Beat(6, .vfx("shockwave", dy: -0.4, size: 2.0, tint: dust, under: true)),
                Beat(6, .wisps(dust, count: 10, spread: 0.9, rise: 0.25, duration: 1.0)),
                Beat(6, .shake(15, 0.5)),
                Beat(6, .sound(.explosion, 1)),
            ])

        case "smoke":
            // Вскидывает руки, глаза вспыхивают и гаснут, тело уходит дымом — пустой балахон оседает
            let smoke = c(70, 40, 100)
            let red = c(255, 60, 40)
            return BossDeathScript(timings: [0.18, 0.24, 0.2, 0.18, 0.18, 0.18, 0.18, 0.2], hold: 2.4, beats: [
                Beat(2, .vfx("hits", anim: "impact", dx: -0.06, dy: 0.3, size: 0.3, tint: red)),
                Beat(2, .vfx("hits", anim: "impact", dx: 0.06, dy: 0.3, size: 0.3, tint: red)),
                Beat(2, .shake(4, 0.2)),
                Beat(3, .vfx("poison_cloud", dy: 0.15, size: 0.9, tint: smoke, alpha: 0.5)),
                Beat(3, .wisps(smoke, count: 14, spread: 0.5, rise: 0.8, duration: 1.8)),
                Beat(6, .vfx("poison_cloud", dy: -0.3, size: 1.1, tint: smoke, alpha: 0.45)),
                Beat(6, .shake(5, 0.25)),
            ])

        case "detonate":
            // Знак омеги разгорается, по броне бегут светящиеся трещины — и титан взрывается изнутри
            let magenta = c(255, 60, 200)
            let armor = [c(40, 50, 80), c(30, 36, 60), c(60, 70, 110), c(255, 80, 210)]
            return BossDeathScript(timings: [0.2, 0.2, 0.2, 0.24, 0.3, 0.08, 0.14, 0.22], hold: 2.6, beats: [
                Beat(1, .vfx("emp", dy: 0.1, size: 0.9, tint: magenta)),
                Beat(2, .shake(4, 0.3)),
                Beat(3, .vfx("emp", dy: 0.1, size: 1.4, tint: magenta)),
                Beat(4, .shake(7, 0.3)),
                Beat(5, .flash(magenta, alpha: 0.3)),
                Beat(5, .vfx("explosion", dy: 0.05, size: 2.0)),
                Beat(5, .vfx("shockwave", dy: -0.2, size: 2.6, tint: magenta)),
                Beat(5, .debris(colors: armor, count: 16, spread: 1.1, pieceSize: 0.08)),
                Beat(5, .shake(18, 0.6)),
                Beat(5, .sound(.explosion, 1)),
                Beat(6, .scatter("explosion", count: 3, spread: 0.5, size: 0.6, interval: 0.12)),
            ])

        case "burst_goo":
            // Хватается за противогаз, раздувается — и лопается ядовитой жижей, остаётся лужа с маской
            let green = c(120, 230, 60)
            let goo = [c(110, 200, 40), c(80, 160, 30), c(170, 240, 90)]
            return BossDeathScript(timings: [0.18, 0.2, 0.2, 0.22, 0.26, 0.08, 0.14, 0.2], hold: 2.8, beats: [
                Beat(2, .wisps(green, count: 8, spread: 0.4, rise: 0.4, duration: 1.0)),
                Beat(3, .shake(4, 0.3)),
                Beat(5, .vfx("acid", anim: "splash", dy: 0.05, size: 1.6)),
                Beat(5, .vfx("splat", dy: -0.35, size: 1.8, tint: green, under: true)),
                Beat(5, .debris(colors: goo, count: 16, spread: 1.0, pieceSize: 0.05)),
                Beat(5, .shake(10, 0.4)),
                Beat(5, .sound(.explosion, 0.8)),
                Beat(6, .vfx("poison_cloud", dy: -0.25, size: 1.2, alpha: 0.45)),
            ])

        case "dissolve":
            // Призрак корчится и расплетается струйками от хвоста вверх — и рассеивается
            let teal = c(110, 255, 200)
            return BossDeathScript(timings: [0.2, 0.22, 0.2, 0.2, 0.2, 0.22, 0.24, 0.3], hold: 1.2, beats: [
                Beat(0, .vfx("emp", dy: 0.1, size: 1.1, tint: teal)),
                Beat(2, .wisps(teal, count: 12, spread: 0.35, rise: 0.9, duration: 1.6)),
                Beat(4, .wisps(teal, count: 16, spread: 0.45, rise: 1.2, duration: 1.8)),
                Beat(5, .flash(teal, alpha: 0.15)),
                Beat(6, .wisps(teal, count: 8, spread: 0.3, rise: 1.4, duration: 1.6)),
            ])

        case "rip_apart":
            // Все головы разом визжат, туша рвётся по швам — головы и лапы разваливаются в кучу
            let blood = c(150, 20, 20)
            let flesh = [c(170, 120, 70), c(130, 80, 50), c(120, 20, 20), c(200, 150, 100)]
            return BossDeathScript(timings: [0.18, 0.2, 0.16, 0.14, 0.12, 0.14, 0.16, 0.2], hold: 2.8, beats: [
                Beat(1, .shake(5, 0.3)),
                Beat(2, .scatter("splat", count: 3, spread: 0.4, size: 0.5, tint: blood, interval: 0.08)),
                Beat(3, .debris(colors: flesh, count: 14, spread: 0.8, pieceSize: 0.06)),
                Beat(3, .shake(11, 0.4)),
                Beat(3, .sound(.explosion, 0.8)),
                Beat(4, .vfx("splat", dy: -0.35, size: 1.9, tint: blood, under: true)),
                Beat(5, .scatter("splat", count: 2, spread: 0.5, size: 0.45, tint: blood, interval: 0.1)),
            ])

        case "wreck":
            // Из механизмов бьют искры, пулемёт отваливается, взрываются трубы — и он оседает грудой лома
            let spark = c(130, 220, 255)
            let scrap = [c(90, 90, 95), c(120, 110, 100), c(150, 90, 50), c(60, 60, 65)]
            let smoke = c(90, 90, 90)
            return BossDeathScript(timings: [0.16, 0.18, 0.18, 0.18, 0.18, 0.18, 0.16, 0.22], hold: 2.8, beats: [
                Beat(1, .scatter("tesla_bolt", anim: "impact", count: 3, spread: 0.4, size: 0.4, tint: spark)),
                Beat(2, .vfx("explosion", dx: 0.25, dy: 0.3, size: 0.6)),
                Beat(2, .shake(5, 0.2)),
                Beat(3, .scatter("explosion", count: 2, spread: 0.4, size: 0.55, interval: 0.1)),
                Beat(3, .debris(colors: scrap, count: 12, spread: 0.8, pieceSize: 0.06)),
                Beat(4, .scatter("tesla_bolt", anim: "impact", count: 2, spread: 0.3, size: 0.35, tint: spark)),
                Beat(6, .shake(12, 0.45)),
                Beat(6, .sound(.explosion, 1)),
                Beat(6, .wisps(smoke, count: 12, spread: 0.6, rise: 0.8, duration: 2.0)),
            ])

        case "pop_sacs":
            // Мешки с яйцами лопаются один за другим, мешок сдувается в сморщенную шкуру
            let slime = c(140, 200, 60)
            let bits = [c(130, 140, 50), c(200, 120, 130), c(160, 190, 70)]
            return BossDeathScript(timings: [0.16, 0.16, 0.16, 0.16, 0.18, 0.2, 0.2, 0.24], hold: 2.8, beats: [
                Beat(1, .scatter("acid", anim: "splash", count: 3, spread: 0.45, size: 0.45, interval: 0.09)),
                Beat(2, .shake(4, 0.2)),
                Beat(3, .scatter("acid", anim: "splash", count: 4, spread: 0.5, size: 0.5, interval: 0.08)),
                Beat(3, .debris(colors: bits, count: 12, spread: 0.7, pieceSize: 0.05)),
                Beat(4, .shake(8, 0.35)),
                Beat(4, .sound(.explosion, 0.7)),
                Beat(5, .vfx("splat", dy: -0.3, size: 1.7, tint: slime, under: true)),
            ])

        case "ash":
            // Пламя вспыхивает и гаснет, тело чернеет в пепельную статую и осыпается горкой углей
            let ember = c(255, 140, 40)
            let ash = c(110, 105, 100)
            return BossDeathScript(timings: [0.16, 0.2, 0.2, 0.22, 0.2, 0.18, 0.18, 0.24], hold: 3.0, beats: [
                Beat(1, .wisps(ember, count: 16, spread: 0.6, rise: 0.8, duration: 1.2)),
                Beat(2, .vfx("explosion", dy: 0.1, size: 1.3)),
                Beat(2, .shake(6, 0.3)),
                Beat(4, .wisps(ash, count: 10, spread: 0.5, rise: 0.7, duration: 1.8)),
                Beat(5, .debris(colors: [c(90, 85, 80), c(60, 58, 55), c(255, 140, 40)], count: 12, spread: 0.6,
                                pieceSize: 0.05)),
                Beat(5, .shake(6, 0.3)),
                Beat(5, .wisps(ember, count: 14, spread: 0.5, rise: 0.9, duration: 2.2)),
                Beat(7, .wisps(ember, count: 8, spread: 0.4, rise: 0.6, duration: 2.4)),
            ])

        case "bleed_out":
            // Тесак выпадает из руки, мясник падает на колени и лицом вниз рядом с ним — под ним растекается кровь
            let blood = c(140, 20, 20)
            let dust = c(150, 130, 100)
            return BossDeathScript(timings: [0.16, 0.18, 0.2, 0.18, 0.18, 0.14, 0.12, 0.2], hold: 2.2, beats: [
                Beat(1, .vfx("hits", anim: "impact", dx: 0.25, dy: -0.2, size: 0.35, tint: c(220, 220, 230))),
                Beat(3, .shake(4, 0.2)),
                Beat(3, .vfx("shockwave", dy: -0.45, size: 0.7, tint: dust, under: true)),
                Beat(6, .vfx("splat", dy: -0.38, size: 1.3, tint: blood, under: true)),
                Beat(6, .debris(colors: [blood, c(100, 15, 15)], count: 10, spread: 0.7, pieceSize: 0.05)),
                Beat(6, .shake(9, 0.35)),
                Beat(6, .sound(.explosion, 0.6)),
            ])

        case "scatter_fur":
            // Крысы в панике разбегаются со спины, король оседает кучей тряпья
            let fur = [c(110, 95, 85), c(80, 68, 60), c(200, 130, 140)]
            let dust = c(150, 130, 100)
            return BossDeathScript(timings: [0.16, 0.14, 0.14, 0.18, 0.2, 0.2, 0.16, 0.22], hold: 2.2, beats: [
                Beat(1, .debris(colors: fur, count: 16, spread: 1.0, pieceSize: 0.06)),
                Beat(2, .debris(colors: fur, count: 10, spread: 1.1, pieceSize: 0.05)),
                Beat(5, .vfx("shockwave", dy: -0.42, size: 1.0, tint: dust, under: true)),
                Beat(5, .wisps(dust, count: 8, spread: 0.7, rise: 0.25, duration: 1.0)),
                Beat(5, .shake(7, 0.3)),
            ])

        case "topple":
            // Мегафон вылетает из руки, щит падает плашмя — капитан валится на него лицом вниз
            let metal = c(200, 200, 210)
            let dust = c(150, 130, 100)
            return BossDeathScript(timings: [0.16, 0.18, 0.18, 0.18, 0.18, 0.16, 0.14, 0.22], hold: 2.2, beats: [
                Beat(1, .vfx("hits", anim: "impact", dx: 0.3, dy: 0.1, size: 0.35, tint: metal)),
                Beat(3, .vfx("hits", anim: "impact", dx: -0.25, dy: -0.3, size: 0.4, tint: metal)),
                Beat(3, .shake(4, 0.2)),
                Beat(6, .vfx("shockwave", dy: -0.42, size: 1.1, tint: dust, under: true)),
                Beat(6, .debris(colors: [c(40, 45, 60), c(90, 80, 70), dust], count: 10, spread: 0.7, pieceSize: 0.05)),
                Beat(6, .shake(9, 0.35)),
                Beat(6, .sound(.explosion, 0.6)),
            ])

        case "melt":
            // Кристалл на посохе гаснет, ведьма оплывает болотной жижей — остаются тряпьё и посох в луже
            let ooze = c(70, 110, 40)
            return BossDeathScript(timings: [0.16, 0.16, 0.18, 0.2, 0.2, 0.2, 0.18, 0.24], hold: 2.2, beats: [
                Beat(1, .vfx("hits", anim: "impact", dx: 0.25, dy: 0.35, size: 0.35, tint: c(140, 255, 90))),
                Beat(2, .wisps(c(140, 230, 90), count: 12, spread: 0.5, rise: 0.8, duration: 1.4)),
                Beat(4, .vfx("splat", dy: -0.38, size: 1.3, tint: ooze, under: true)),
                Beat(5, .vfx("poison_cloud", dy: -0.1, size: 1.1, tint: ooze, alpha: 0.45)),
                Beat(5, .shake(6, 0.3)),
            ])
        default:
            return nil
        }
    }
}
