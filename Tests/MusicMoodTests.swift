import XCTest
import AVFoundation
@testable import HordeEngine

/// Музыка по накалу боя: слои нарастают быстро, стихают медленно, без толпы молчат; слои чужого трека не подмешиваются
final class MusicMoodTests: XCTestCase {
    func testLayersFollowIntensity() {
        var mood = MusicMood()
        XCTAssertEqual(mood.volume(.tense), 0)
        XCTAssertEqual(mood.volume(.peak), 0)
        for _ in 0..<60 { mood.advance(target: 0.55, dt: 1 / 60) }
        XCTAssertEqual(mood.volume(.tense), 1, accuracy: 0.001)
        XCTAssertEqual(mood.volume(.peak), 0)
        for _ in 0..<120 { mood.advance(target: 1, dt: 1 / 60) }
        XCTAssertEqual(mood.volume(.peak), 1, accuracy: 0.001)
        // Толпа разбежалась — через секунду музыка ещё громкая, через десять — спокойная
        for _ in 0..<60 { mood.advance(target: 0, dt: 1 / 60) }
        XCTAssertGreaterThan(mood.volume(.tense), 0.9)
        for _ in 0..<600 { mood.advance(target: 0, dt: 1 / 60) }
        XCTAssertEqual(mood.level, 0)
    }

    func testIntensity() {
        func value(near: Int, elite: Bool = false, boss: Bool = false, health: Double = 1, resting: Bool = false) -> Double {
            MusicMood.intensity(near: near, crowd: 14, elite: elite, boss: boss, health: health, resting: resting)
        }
        XCTAssertEqual(value(near: 0, health: 0.1, resting: true), 0, "передышка")
        XCTAssertLessThan(value(near: 3), 0.2, "трое врагов — спокойно")
        XCTAssertGreaterThan(value(near: 14), MusicMood.Layer.peak.range.from, "толпа")
        XCTAssertGreaterThan(value(near: 6, elite: true), value(near: 6))
        XCTAssertGreaterThanOrEqual(value(near: 0, boss: true), 0.75)
        XCTAssertGreaterThan(value(near: 6, health: 0.2), value(near: 6))
        XCTAssertLessThanOrEqual(value(near: 90, elite: true, boss: true, health: 0.1), 1)
    }

    /// Слой берётся только из папки самого трека, и длина у него та же — иначе петли разойдутся
    func testLayersBelongToTrack() throws {
        for track in ["main_game_theme", "boss_theme", "menu_theme"] {
            let folder = AssetStore.musicURL(track).deletingLastPathComponent()
            for layer in MusicMood.Layer.allCases {
                guard let url = AssetStore.optionalMusicURL(track + "_" + layer.rawValue) else { continue }
                XCTAssertEqual(url.deletingLastPathComponent(), folder)
                XCTAssertEqual(try AVAudioPlayer(contentsOf: url).duration, try AVAudioPlayer(contentsOf: AssetStore.musicURL(track)).duration,
                               accuracy: 0.02, url.lastPathComponent)
            }
        }
        XCTAssertNil(AssetStore.optionalMusicURL("menu_theme_tense"), "у меню демо-пакета слоёв нет")
    }

    func testManagerPlaysLayers() throws {
        try XCTSkipIf(AssetStore.optionalMusicURL("main_game_theme_tense") == nil, "у пакета нет слоёв")
        MusicManager.shared.stop()
        MusicManager.shared.play(.game)
        defer { MusicManager.shared.stop() }
        XCTAssertTrue(MusicManager.shared.hasLayers)
        MusicManager.shared.update(target: 1, deltaTime: 0.1)
        MusicManager.shared.calm()
        MusicManager.shared.pause()
        MusicManager.shared.resume()
        MusicManager.shared.play(.menu)
        XCTAssertFalse(MusicManager.shared.hasLayers)
    }
}
