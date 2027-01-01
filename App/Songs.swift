import AVFoundation
import CuratorCore
import Observation

struct Song: Decodable, Identifiable, Hashable {
    let trackId: Int
    let trackName: String
    let artistName: String
    let artworkUrl100: URL?
    let previewUrl: URL?
    let trackViewUrl: URL?
    let trackExplicitness: String?
    var id: Int { trackId }
}

/// Finds songs through Apple's public iTunes Search API. Only an artist's name and the store's country are sent.
enum SongFinder {
    private struct Answer: Decodable { let results: [Song] }

    static func songs(for mood: Mood, roll: Int, artists count: Int) async -> [Song] {
        let list = mood.artists
        let chosen = (0..<count).map { list[(roll * count + $0) % list.count] }
        var found: [[Song]] = []
        for artist in chosen {
            var link = URLComponents(string: "https://itunes.apple.com/search")!
            link.queryItems = [
                URLQueryItem(name: "term", value: artist), URLQueryItem(name: "entity", value: "song"), URLQueryItem(name: "attribute", value: "artistTerm"),
                URLQueryItem(name: "limit", value: "12"), URLQueryItem(name: "country", value: Locale.current.region?.identifier ?? "US"),
            ]
            guard let url = link.url, let (data, _) = try? await URLSession.shared.data(from: url), let answer = try? JSONDecoder().decode(Answer.self, from: data) else { continue }
            var names = Set<String>()
            found.append(answer.results.filter { $0.artistName.localizedCaseInsensitiveContains(artist) && $0.trackExplicitness != "explicit" && $0.previewUrl != nil && names.insert($0.trackName).inserted })
        }
        // One from each artist, then a second from each.
        return (0..<3).flatMap { n in found.compactMap { n < $0.count ? $0[n] : nil } }
    }
}

/// A set's songs, and the one 30-second preview that's playing.
@MainActor
@Observable
final class SongBox {
    private(set) var songs: [Song]?
    var roll = 0
    @ObservationIgnored private var loaded: Int?
    private(set) var playing: Int?
    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var end: NSObjectProtocol?

    /// Does nothing when this page was only laid out again.
    func load(_ mood: Mood, first: Int) async {
        guard loaded != roll else { return }
        stop()
        let wanted = roll
        let found = await SongFinder.songs(for: mood, roll: first + wanted, artists: 3)
        guard wanted == roll, !Task.isCancelled else { return }
        songs = found
        loaded = wanted
    }

    func toggle(_ song: Song) {
        if playing == song.id { stop(); return }
        stop()
        guard let url = song.previewUrl else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        let item = AVPlayerItem(url: url)
        end = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
        player = AVPlayer(playerItem: item)
        player?.play()
        playing = song.id
    }

    func stop() {
        guard playing != nil else { return }
        player?.pause()
        player = nil
        if let end { NotificationCenter.default.removeObserver(end) }
        end = nil
        playing = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
