import SwiftUI

/// One person and what they're playing. Nearby and Friends both use this row,
/// so a change here updates both lists.
struct ListenerRow: View {
    @EnvironmentObject private var discoveryManager: DiscoveryManager
    
    let username: String
    let profileImageUrl: String?
    let song: Song?
    /// Shown under the username when nothing is playing.
    let idleText: String
    let onViewProfile: () -> Void
    let onSaveSong: (Song) -> Void
    /// The person to credit when their song is shared.
    let sourceUserId: () async throws -> String
    
    var body: some View {
        Group {
            if let song {
                UserSongListItem(
                    song: song,
                    username: username,
                    profileImageUrl: profileImageUrl,
                    timestamp: song.playbackDate,
                    showsElapsedPlaybackTime: true,
                    onViewProfile: onViewProfile,
                    onSaveSong: { onSaveSong(song) },
                    shareLinkProvider: {
                        try await discoveryManager.creditedShareURL(
                            for: song,
                            sourceUserId: try await sourceUserId()
                        )
                    }
                )
            } else {
                idleRow
            }
        }
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
    }
    
    private var idleRow: some View {
        Button(action: onViewProfile) {
            HStack(spacing: 12) {
                ProfileAvatarView(profileImageUrl: profileImageUrl, size: 50)
                VStack(alignment: .leading, spacing: 3) {
                    Text("@\(username)")
                        .font(.body)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    Text(idleText)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
