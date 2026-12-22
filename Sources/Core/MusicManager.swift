import AVFoundation

/// Фоновая музыка: menu_theme / main_game_theme / boss_theme.
/// Босс-тема включается на время энкаунтера и возвращает основную.
///
/// У трека могут быть слои — `<трек>_tense.mp3` и `<трек>_peak.mp3` той же длины: играют вместе с ним, а слышны по накалу
/// боя (`MusicMood`). Слоёв нет — трек играет как обычно. Разложить готовый трек — `scripts/kit/make_layers.py`
final class MusicManager {
    static let shared = MusicManager()

    enum Track: String {
        case menu = "menu_theme"
        case game = "main_game_theme"
        case boss = "boss_theme"
    }

    private var player: AVAudioPlayer?
    private var currentTrack: Track?
    /// Слои текущего трека и их громкость 0…1
    private var layers: [(layer: MusicMood.Layer, player: AVAudioPlayer)] = []
    private var mood = MusicMood()

    private init() {
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    func play(_ track: Track) {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demoNoMusic") { return }
        #endif
        guard track != currentTrack else { return }
        currentTrack = track

        stopPlayers()
        player = Self.load(AssetStore.musicURL(track.rawValue))
        layers = MusicMood.Layer.allCases.compactMap { layer in
            AssetStore.optionalMusicURL(track.rawValue + "_" + layer.rawValue).flatMap(Self.load).map { (layer, $0) }
        }
        mood.calm()
        applyVolume()
        guard let player else { return }
        guard !layers.isEmpty else { player.play(); return }
        startTogether()
    }

    /// Слои — в один и тот же миг: у всех `AVAudioPlayer` общие часы звуковой карты
    private func startTogether() {
        guard let player else { return }
        player.prepareToPlay()
        layers.forEach { $0.player.prepareToPlay() }
        let start = player.deviceCurrentTime + 0.05
        player.play(atTime: start)
        layers.forEach { $0.player.play(atTime: start) }
    }

    private static func load(_ url: URL) -> AVAudioPlayer? {
        let player = try? AVAudioPlayer(contentsOf: url)
        player?.numberOfLoops = -1
        return player
    }

    /// Применить громкость из настроек к играющему треку
    func applyVolume() {
        player?.volume = MetaStore.musicVolume
        for item in layers { item.player.volume = MetaStore.musicVolume * Float(mood.volume(item.layer)) }
    }

    /// Накал боя этого кадра (0…1): слои нарастают быстро, а стихают медленно
    func update(target: Double, deltaTime dt: TimeInterval) {
        guard !layers.isEmpty else { return }
        mood.advance(target: target, dt: dt)
        let volume = MetaStore.musicVolume
        for item in layers {
            let wanted = volume * Float(mood.volume(item.layer))
            if abs(item.player.volume - wanted) > 0.004 { item.player.volume = wanted }
            // Слой не слышен — самое время догнать трек, если за петли он разошёлся (сбой, прерывание звука)
            if wanted == 0, let player, item.player.isPlaying, abs(item.player.currentTime - player.currentTime) > 0.04,
               abs(item.player.currentTime - player.currentTime) < player.duration - 0.5 {
                item.player.currentTime = player.currentTime
            }
        }
    }

    /// Есть чем играть по накалу
    var hasLayers: Bool { !layers.isEmpty }

    /// Окно поверх боя: слои уходят плавно, вернутся с боем
    func calm() {
        guard !layers.isEmpty else { return }
        mood.calm()
        layers.forEach { $0.player.setVolume(0, fadeDuration: 0.8) }
    }

    private func stopPlayers() {
        player?.stop()
        layers.forEach { $0.player.stop() }
        layers = []
    }

    func stop() {
        stopPlayers()
        currentTrack = nil
    }

    /// Пауза на время полноэкранной рекламы (у ролика свой звук) и продолжение с того же места
    func pause() {
        player?.pause()
        layers.forEach { $0.player.pause() }
    }

    func resume() {
        guard !layers.isEmpty, let player else { player?.play(); return }
        layers.forEach { $0.player.currentTime = player.currentTime }
        startTogether()
    }
}

/// Накал боя и громкость слоёв музыки — без звука, для сцены и тестов
struct MusicMood {
    enum Layer: String, CaseIterable {
        case tense, peak

        /// Между какими значениями накала слой проявляется
        var range: (from: Double, to: Double) { self == .tense ? (0.2, 0.5) : (0.6, 0.9) }
    }

    /// За сколько секунд накал проходит всю шкалу вверх и вниз: спад медленный, иначе музыка дёргалась бы
    /// от каждого убитого врага
    static let rise: TimeInterval = 1.6, fall: TimeInterval = 7

    private(set) var level: Double = 0

    mutating func calm() { level = 0 }

    mutating func advance(target: Double, dt: TimeInterval) {
        let target = max(0, min(1, target))
        level = target > level ? min(target, level + dt / Self.rise) : max(target, level - dt / Self.fall)
    }

    func volume(_ layer: Layer) -> Double {
        let (from, to) = layer.range
        let t = max(0, min(1, (level - from) / (to - from)))
        return t * t * (3 - 2 * t)
    }

    /// Накал: сколько врагов рядом (`crowd` — толпа «на полную»), элита и мини-босс, босс, герой на грани
    static func intensity(near: Int, crowd: Int, elite: Bool, boss: Bool, health: Double, resting: Bool) -> Double {
        if resting, near == 0 { return 0 }
        var value = Double(near) / Double(max(1, crowd)) * 0.8
        if elite { value += 0.2 }
        if boss { value = max(value, 0.75) }
        if health < 0.35 { value += 0.25 }
        return min(1, value)
    }
}

extension GameRules {
    /// `rules.json` → `music`: сколько врагов рядом — уже «толпа» (слой `peak`); без поля — 14 в радиусе 700
    struct MusicRules: Decodable {
        var crowd: Int?
        var radius: Double?
    }
}
