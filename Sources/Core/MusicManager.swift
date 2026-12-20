import AVFoundation

/// Фоновая музыка: menu_theme / main_game_theme / boss_theme.
/// Босс-тема включается на время энкаунтера и возвращает основную.
final class MusicManager {
    static let shared = MusicManager()

    enum Track: String {
        case menu = "menu_theme"
        case game = "main_game_theme"
        case boss = "boss_theme"
    }

    private var player: AVAudioPlayer?
    private var currentTrack: Track?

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

        player?.stop()
        let url = AssetStore.musicURL(track.rawValue)
        player = try? AVAudioPlayer(contentsOf: url)
        player?.numberOfLoops = -1
        player?.volume = MetaStore.musicVolume
        player?.play()
    }

    /// Применить громкость из настроек к играющему треку
    func applyVolume() {
        player?.volume = MetaStore.musicVolume
    }

    func stop() {
        player?.stop()
        currentTrack = nil
    }

    /// Пауза на время полноэкранной рекламы (у ролика свой звук) и продолжение с того же места
    func pause() { player?.pause() }
    func resume() { player?.play() }
}
