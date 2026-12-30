import SwiftUI

/// Pinned and Recent Plays lists, shared by the user's own profile and other
/// people's profiles. Empty lists are hidden.
struct ListeningHistorySections: View {
    @EnvironmentObject private var musicManager: MusicManager
    
    let pinnedSongs: [PinnedSong]
    let recentPlays: [PlayHistoryEntry]
    
    var body: some View {
        if !pinnedSongs.isEmpty {
            listeningSection(
                title: "Pinned",
                rows: pinnedSongs.map { song in
                    ListeningRow(
                        id: song.id,
                        songId: song.id,
                        title: song.title,
                        artist: song.artist,
                        albumTitle: song.albumTitle,
                        detail: formattedDuration(song.duration),
                        artworkURL: song.artworkURL
                    )
                }
            )
        }
        
        if !recentPlays.isEmpty {
            listeningSection(
                title: "Recent Plays",
                rows: recentPlays.map { play in
                    ListeningRow(
                        id: play.id,
                        songId: play.songId,
                        title: play.title,
                        artist: play.artist,
                        albumTitle: play.albumTitle,
                        detail: UserSongListItem.formatTimeAgo(play.timestamp),
                        artworkURL: artworkURL(for: play)
                    )
                }
            )
        }
    }
    
    private struct ListeningRow: Identifiable {
        let id: String
        let songId: String
        let title: String
        let artist: String
        let albumTitle: String
        let detail: String
        let artworkURL: URL?
    }
    
    @ViewBuilder
    private func listeningSection(title: String, rows: [ListeningRow]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .padding(.horizontal)
            
            ForEach(rows) { row in
                HStack(spacing: 12) {
                    artworkView(for: row.artworkURL)
                    
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title)
                            .font(.body)
                            .fontWeight(.medium)
                            .lineLimit(1)
                        Text(row.artist)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    
                    Spacer(minLength: 8)
                    
                    if !row.detail.isEmpty {
                        Text(row.detail)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                    }
                    
                    SongShareButton(
                        songId: row.songId,
                        title: row.title,
                        artist: row.artist,
                        albumTitle: row.albumTitle
                    )
                }
                .padding(.horizontal)
            }
        }
    }
    
    private func artworkURL(for play: PlayHistoryEntry) -> URL? {
        if let artworkURL = play.artworkURL {
            return artworkURL
        }
        if musicManager.currentSong?.id == play.songId {
            return musicManager.currentSong?.artworkURL
        }
        return ArtworkStore.cachedURL(for: play.songId)
    }
    
    @ViewBuilder
    private func artworkView(for artworkURL: URL?) -> some View {
        if let artworkURL,
           let artworkData = try? Data(contentsOf: artworkURL),
           let artwork = UIImage(data: artworkData) {
            Image(uiImage: artwork)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 36, height: 36)
                .cornerRadius(4)
        } else {
            Image(systemName: "music.note")
                .frame(width: 36, height: 36)
                .background(Color.gray.opacity(0.2))
                .cornerRadius(4)
        }
    }
    
    private func formattedDuration(_ duration: TimeInterval) -> String {
        guard duration > 0 else { return "" }
        return ElapsedPlaybackTimeView.format(duration)
    }
}
