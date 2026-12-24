import Foundation
import MusicKit
import MediaPlayer
import Combine

@MainActor
class MusicManager: ObservableObject {
    @Published private(set) var currentSong: Song?
    @Published private(set) var socialCurrentlyPlaying: Song?
    @Published private(set) var authorizationStatus: MusicAuthorization.Status = .notDetermined
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var playbackTime: TimeInterval = 0
    
    private var timer: Timer?
    private let musicPlayer = SystemMusicPlayer.shared
    private let systemMusicPlayer = MPMusicPlayerController.systemMusicPlayer
    private var isSettingUp = false
    private var lastPersistedSongId: String?
    let nearbyManager: NearbyConnectionManager
    var persistCurrentlyPlaying: ((Song?) async -> Void)?
    private var cancellables = Set<AnyCancellable>()
    
    #if targetEnvironment(simulator)
    private let isSimulator = true
    #else
    private let isSimulator = false
    #endif
    
    init() {
        self.nearbyManager = NearbyConnectionManager()
        nearbyManager.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
        if isSimulator {
            print("Running in simulator - music playback disabled but nearby connections enabled")
            authorizationStatus = .authorized // Mock authorization for UI testing
        }
    }
    
    func setup() async {
        if !isSimulator {
            await requestMusicAuthorization()
            await setupMusicPlayer()
        }
    }
    
    private func requestMusicAuthorization() async {
        let status = await MusicAuthorization.request()
        authorizationStatus = status
        print("Music authorization status: \(status)")
    }
    
    private func setupMusicPlayer() async {
        guard !isSettingUp else { return }
        isSettingUp = true
        
        print("Initial player state: \(musicPlayer.state.playbackStatus)")
        startMusicMonitoring()
        isSettingUp = false
    }
    
    private func startMusicMonitoring(interval: TimeInterval = 1.0) {
        timer?.invalidate()
        
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { [weak self] in
                await self?.checkCurrentSong()
                await self?.updatePlaybackState()
            }
        }
        
        Task {
            await checkCurrentSong()
            await updatePlaybackState()
        }
    }
    
    private func checkCurrentSong() async {
        do {
            let state = musicPlayer.state
            print("Player state: \(state.playbackStatus), Queue status: \(musicPlayer.queue.currentEntry != nil ? "has entry" : "no entry")")
            
            let isActive = state.playbackStatus == .playing || state.playbackStatus == .paused
            if isActive, let nowPlaying = musicPlayer.queue.currentEntry {
                print("Current queue entry: \(nowPlaying.title)")
                
                var artworkURL: URL? = currentSong?.artworkURL
                let nowPlayingItem = MPMusicPlayerController.systemMusicPlayer.nowPlayingItem
                if currentSong?.id != nowPlaying.id.description,
                   let artwork = nowPlayingItem?.artwork,
                   let imageData = artwork.image(at: CGSize(width: 240, height: 240))?.jpegData(compressionQuality: 0.7) {
                    let tempDir = FileManager.default.temporaryDirectory
                    let fileName = "\(nowPlaying.id).jpg"
                    let fileURL = tempDir.appendingPathComponent(fileName)
                    try? imageData.write(to: fileURL)
                    artworkURL = fileURL
                }
                
                var artist = extractArtistName(from: nowPlaying.description)
                if artist.isEmpty {
                    artist = nowPlayingItem?.artist ?? currentSong?.artist ?? ""
                }
                
                let song = Song(
                    id: nowPlaying.id.description,
                    title: nowPlaying.title,
                    artist: artist,
                    albumTitle: nowPlayingItem?.albumTitle ?? currentSong?.albumTitle ?? "",
                    artworkURL: artworkURL,
                    playbackDate: currentSong?.id == nowPlaying.id.description ? (currentSong?.playbackDate ?? Date()) : Date(),
                    duration: nowPlayingItem?.playbackDuration ?? currentSong?.duration ?? 0
                )
                
                let songChanged = currentSong?.id != song.id || currentSong?.title != song.title
                if songChanged {
                    print("Updating current song to: \(song.title) by \(song.artist)")
                    currentSong = song
                } else if currentSong == nil {
                    currentSong = song
                }
                playbackTime = currentPlaybackTime()
            } else if state.playbackStatus == .stopped || musicPlayer.queue.currentEntry == nil {
                print("Player is stopped or has no current entry")
                clearCurrentSong()
            }
        } catch {
            print("Error checking current song: \(error)")
            clearCurrentSong()
        }
    }
    
    private func clearCurrentSong() {
        playbackTime = 0
        guard currentSong != nil else { return }
        currentSong = nil
        socialCurrentlyPlaying = nil
        nearbyManager.updateCurrentSong(nil)
        Task {
            await persistSongIfNeeded(nil)
        }
    }
    
    func publishCommittedListen(_ song: Song) async {
        socialCurrentlyPlaying = song
        nearbyManager.updateCurrentSong(song)
        await persistSongIfNeeded(song)
    }
    
    private func currentPlaybackTime() -> TimeInterval {
        let time = systemMusicPlayer.currentPlaybackTime
        guard time.isFinite, time >= 0 else { return 0 }
        return time
    }
    
    private func persistSongIfNeeded(_ song: Song?) async {
        let songId = song?.id
        guard songId != lastPersistedSongId else { return }
        lastPersistedSongId = songId
        await persistCurrentlyPlaying?(song)
    }
    
    private func extractArtistName(from description: String) -> String {
        if let artistStart = description.range(of: "artistName: \""),
           let artistEnd = description.range(of: "\"))", range: artistStart.upperBound..<description.endIndex) {
            return String(description[artistStart.upperBound..<artistEnd.lowerBound])
        }
        return ""
    }
    
    deinit {
        timer?.invalidate()
    }
    
    // MARK: - Playback Control Methods
    
    func togglePlayPause() async throws {
        if musicPlayer.state.playbackStatus == .playing {
            try await musicPlayer.pause()
        } else {
            try await musicPlayer.play()
        }
        await updatePlaybackState()
    }
    
    func skipToNext() async throws {
        try await musicPlayer.skipToNextEntry()
        await updatePlaybackState()
    }
    
    func skipToPrevious() async throws {
        try await musicPlayer.skipToPreviousEntry()
        await updatePlaybackState()
    }
    
    private func updatePlaybackState() async {
        isPlaying = musicPlayer.state.playbackStatus == .playing
        playbackTime = currentPlaybackTime()
        await checkCurrentSong()
    }
    
    func stopPlayback() {
        musicPlayer.stop()
        currentSong = nil
        isPlaying = false
        playbackTime = 0
        timer?.invalidate()
        timer = nil
    }
}

