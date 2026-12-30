import Foundation
import FirebaseAuth
import FirebaseFirestore

@MainActor
final class ListeningHistoryManager: ObservableObject {
    static let minimumListenDurationRange: ClosedRange<Double> = 5...60
    static let defaultMinimumListenDuration: TimeInterval = 15
    private static let minimumListenDurationKey = "minimumListenDuration"
    
    @Published private(set) var recentPlays: [PlayHistoryEntry] = []
    @Published private(set) var pinnedSongs: [PinnedSong] = []
    @Published private(set) var isLoading = false
    @Published private(set) var minimumListenDuration: TimeInterval
    @Published private(set) var committedListenSongId: String?
    
    private let db = Firestore.firestore()
    private var lastRecordedSongId: String?
    private let recentPlayLimit = 20
    
    private var pendingSong: Song?
    private var accumulatedListenTime: TimeInterval = 0
    private var lastPlaybackTick: Date?
    private var didCommitPendingSong = false
    
    init() {
        let stored = UserDefaults.standard.object(forKey: Self.minimumListenDurationKey) as? Double
        minimumListenDuration = Self.clampedListenDuration(stored ?? Self.defaultMinimumListenDuration)
    }
    
    func updateMinimumListenDuration(_ duration: TimeInterval) {
        let clamped = Self.clampedListenDuration(duration)
        minimumListenDuration = clamped
        UserDefaults.standard.set(clamped, forKey: Self.minimumListenDurationKey)
    }
    
    func reset() {
        recentPlays = []
        pinnedSongs = []
        lastRecordedSongId = nil
        isLoading = false
        committedListenSongId = nil
        clearPendingPlay()
    }
    
    func notePlayback(song: Song?, isPlaying: Bool) async -> Song? {
        if song?.id != pendingSong?.id {
            pendingSong = song
            accumulatedListenTime = 0
            lastPlaybackTick = Date()
            didCommitPendingSong = false
            committedListenSongId = nil
        }
        
        guard let song, isPlaying else {
            lastPlaybackTick = Date()
            return nil
        }
        
        let now = Date()
        if let lastPlaybackTick {
            accumulatedListenTime += now.timeIntervalSince(lastPlaybackTick)
        }
        lastPlaybackTick = now
        
        guard !didCommitPendingSong, accumulatedListenTime >= minimumListenDuration else { return nil }
        didCommitPendingSong = true
        committedListenSongId = song.id
        await recordPlay(song)
        return song
    }
    
    private func clearPendingPlay() {
        pendingSong = nil
        accumulatedListenTime = 0
        lastPlaybackTick = nil
        didCommitPendingSong = false
        committedListenSongId = nil
    }
    
    private static func clampedListenDuration(_ duration: TimeInterval) -> TimeInterval {
        min(max(duration, minimumListenDurationRange.lowerBound), minimumListenDurationRange.upperBound)
    }
    
    func load() async {
        guard let userId = Auth.auth().currentUser?.uid else {
            reset()
            return
        }
        
        isLoading = true
        defer { isLoading = false }
        
        (recentPlays, pinnedSongs) = await fetchHistory(for: userId)
    }
    
    /// Loads any user's history. Firestore rules return nothing unless the
    /// viewer is allowed by that user's privacy setting.
    func fetchHistory(for userId: String) async -> (recentPlays: [PlayHistoryEntry], pinnedSongs: [PinnedSong]) {
        async let plays = fetchRecentPlays(for: userId)
        async let pins = fetchPinnedSongs(for: userId)
        return await (plays, pins)
    }
    
    func recordPlay(_ song: Song) async {
        guard let userId = Auth.auth().currentUser?.uid else { return }
        guard lastRecordedSongId != song.id else { return }
        
        lastRecordedSongId = song.id
        let artworkURL = ArtworkStore.saveArtwork(songId: song.id, from: song.artworkURL) ?? song.artworkURL
        let entry = PlayHistoryEntry(
            id: UUID().uuidString,
            songId: song.id,
            title: song.title,
            artist: song.artist,
            albumTitle: song.albumTitle,
            timestamp: Date(),
            duration: song.duration,
            artworkURL: artworkURL
        )
        
        do {
            try await playHistoryCollection(for: userId)
                .document(entry.id)
                .setData(entry.firestorePayload)
            recentPlays.insert(entry, at: 0)
            if recentPlays.count > recentPlayLimit {
                recentPlays = Array(recentPlays.prefix(recentPlayLimit))
            }
        } catch {
            lastRecordedSongId = nil
            print("Failed to record play history: \(error)")
        }
    }
    
    func isPinned(_ song: Song) -> Bool {
        pinnedSongs.contains { $0.id == song.id }
    }
    
    func togglePin(for song: Song) async {
        if isPinned(song) {
            await unpin(songId: song.id)
        } else {
            await pin(song)
        }
    }
    
    func pin(_ song: Song) async {
        guard let userId = Auth.auth().currentUser?.uid else { return }
        let pinned = PinnedSong(song: song)
        
        do {
            try await pinnedSongsCollection(for: userId)
                .document(documentId(for: song.id))
                .setData(pinned.firestorePayload)
            pinnedSongs.removeAll { $0.id == song.id }
            pinnedSongs.insert(pinned, at: 0)
        } catch {
            print("Failed to pin song: \(error)")
        }
    }
    
    func unpin(songId: String) async {
        guard let userId = Auth.auth().currentUser?.uid else { return }
        
        do {
            try await pinnedSongsCollection(for: userId)
                .document(documentId(for: songId))
                .delete()
            pinnedSongs.removeAll { $0.id == songId }
        } catch {
            print("Failed to unpin song: \(error)")
        }
    }
    
    private func fetchRecentPlays(for userId: String) async -> [PlayHistoryEntry] {
        do {
            let snapshot = try await playHistoryCollection(for: userId)
                .order(by: "timestamp", descending: true)
                .limit(to: recentPlayLimit)
                .getDocuments()
            return snapshot.documents.compactMap { PlayHistoryEntry(id: $0.documentID, data: $0.data()) }
        } catch {
            print("Failed to load play history: \(error)")
            return []
        }
    }
    
    private func fetchPinnedSongs(for userId: String) async -> [PinnedSong] {
        do {
            let snapshot = try await pinnedSongsCollection(for: userId)
                .order(by: "pinnedAt", descending: true)
                .getDocuments()
            return snapshot.documents.compactMap { PinnedSong(id: $0.documentID, data: $0.data()) }
        } catch {
            print("Failed to load pinned songs: \(error)")
            return []
        }
    }
    
    private func playHistoryCollection(for userId: String) -> CollectionReference {
        db.collection("users").document(userId).collection("playHistory")
    }
    
    private func pinnedSongsCollection(for userId: String) -> CollectionReference {
        db.collection("users").document(userId).collection("pinnedSongs")
    }
    
    private func documentId(for songId: String) -> String {
        songId.replacingOccurrences(of: "/", with: "_")
    }
}
