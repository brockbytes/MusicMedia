import SwiftUI

struct ProfileView: View {
    @EnvironmentObject var authManager: AuthManager
    @EnvironmentObject var musicManager: MusicManager
    @EnvironmentObject var listeningHistoryManager: ListeningHistoryManager
    @State private var showingSettings = false
    @State private var showingEditProfile = false
    @State private var isRefreshing = false
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    // Profile Header
                    VStack(spacing: 12) {
                        HStack(alignment: .top, spacing: 20) {
                            // Profile Image
                            if let user = authManager.currentUser,
                               let profileImageUrl = user.profileImageUrl,
                               let url = URL(string: profileImageUrl) {
                                AsyncImage(url: url) { phase in
                                    switch phase {
                                    case .empty:
                                        ProgressView()
                                            .frame(width: 86, height: 86)
                                    case .success(let image):
                                        image
                                            .resizable()
                                            .aspectRatio(contentMode: .fill)
                                            .frame(width: 86, height: 86)
                                            .clipShape(Circle())
                                    case .failure(_):
                                        Image(systemName: "person.circle.fill")
                                            .resizable()
                                            .foregroundColor(.gray)
                                            .frame(width: 86, height: 86)
                                    @unknown default:
                                        Image(systemName: "person.circle.fill")
                                            .resizable()
                                            .foregroundColor(.gray)
                                            .frame(width: 86, height: 86)
                                    }
                                }
                            } else {
                                Image(systemName: "person.circle.fill")
                                    .resizable()
                                    .foregroundColor(.gray)
                                    .frame(width: 86, height: 86)
                            }
                            
                            VStack(alignment: .leading, spacing: 8) {
                                if let user = authManager.currentUser {
                                    Text(user.displayName)
                                        .font(.subheadline)
                                }
                                
                                // Stats
                                HStack(spacing: 30) {
                                    VStack {
                                        Text("\(authManager.currentUser?.posts.count ?? 0)")
                                            .font(.headline)
                                        Text("Posts")
                                            .font(.caption)
                                    }
                                    
                                    VStack {
                                        Text("\(authManager.currentUser?.followers.count ?? 0)")
                                            .font(.headline)
                                        Text("Followers")
                                            .font(.caption)
                                    }
                                    
                                    VStack {
                                        Text("\(authManager.currentUser?.following.count ?? 0)")
                                            .font(.headline)
                                        Text("Following")
                                            .font(.caption)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        
                        if let user = authManager.currentUser,
                           let bio = user.bio,
                           !bio.isEmpty {
                            Text(bio)
                                .font(.subheadline)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        
                        if let links = authManager.currentUser?.socialMediaLinks, !links.isEmpty {
                            socialLinksView(links)
                        }
                        
                        // Edit Profile Button
                        Button(action: { showingEditProfile = true }) {
                            Text("Edit Profile")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(.primary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(Color(.systemBackground))
                                .cornerRadius(6)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(Color.gray.opacity(0.3), lineWidth: 1)
                                )
                        }
                    }
                    .padding(.horizontal)
                    
                    if let user = authManager.currentUser,
                       let song = musicManager.currentSong {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Currently Playing")
                                .font(.headline)
                                .padding(.horizontal)
                            
                            UserSongListItem(
                                song: song,
                                username: user.username,
                                profileImageUrl: user.profileImageUrl,
                                timestamp: song.playbackDate,
                                showsProfileActions: false,
                                showsElapsedPlaybackTime: true,
                                usesLocalPlaybackClock: true,
                                tracksListenCommit: true,
                                showsListenCommit: listeningHistoryManager.committedListenSongId == song.id
                            )
                            .listenCommitGlow(listeningHistoryManager.committedListenSongId == song.id)
                        }
                    } else {
                        Text("Play something in Apple Music and it will show up here.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal)
                    }
                    
                    if !listeningHistoryManager.pinnedSongs.isEmpty {
                        listeningSection(
                            title: "Pinned",
                            rows: listeningHistoryManager.pinnedSongs.map { song in
                                ListeningRow(
                                    id: song.id,
                                    title: song.title,
                                    artist: song.artist,
                                    detail: formattedDuration(song.duration),
                                    artworkURL: song.artworkURL
                                )
                            }
                        )
                    }
                    
                    if !listeningHistoryManager.recentPlays.isEmpty {
                        listeningSection(
                            title: "Recent Plays",
                            rows: listeningHistoryManager.recentPlays.map { play in
                                ListeningRow(
                                    id: play.id,
                                    title: play.title,
                                    artist: play.artist,
                                    detail: UserSongListItem.formatTimeAgo(play.timestamp),
                                    artworkURL: artworkURL(for: play)
                                )
                            }
                        )
                    }
                    
                    Spacer()
                }
                .padding(.top, 12) // Add spacing between header and profile content
            }
            .refreshable {
                isRefreshing = true
                if let userId = authManager.currentUser?.id {
                    do {
                        try await authManager.refreshUserData(userId: userId)
                    } catch {
                        print("Error refreshing profile: \(error)")
                    }
                }
                await listeningHistoryManager.load()
                isRefreshing = false
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    if let user = authManager.currentUser {
                        Text(user.username)
                            .font(.title3)
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: { showingSettings = true }) {
                        Image(systemName: "gearshape.fill")
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
            .sheet(isPresented: $showingEditProfile) {
                NavigationStack {
                    EditProfileView()
                }
            }
            .onChange(of: showingSettings) { _, isShowing in
                if !isShowing {
                    Task {
                        if let userId = authManager.currentUser?.id {
                            try? await authManager.refreshUserData(userId: userId)
                        }
                    }
                }
            }
            .onAppear {
                Task {
                    if let userId = authManager.currentUser?.id {
                        try? await authManager.refreshUserData(userId: userId)
                    }
                    await listeningHistoryManager.load()
                }
            }
            .onChange(of: showingEditProfile) { _, isShowing in
                if !isShowing {
                    Task {
                        if let userId = authManager.currentUser?.id {
                            try? await authManager.refreshUserData(userId: userId)
                        }
                    }
                }
            }
        }
    }
    
    private struct ListeningRow: Identifiable {
        let id: String
        let title: String
        let artist: String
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
    
    @ViewBuilder
    private func socialLinksView(_ links: [String: String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(SocialMediaLink.platforms, id: \.self) { platform in
                if let username = links[platform], !username.isEmpty {
                    Label("\(platform): \(username)", systemImage: SocialMediaLink.getIcon(for: platform))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview {
    ProfileView()
        .environmentObject(AuthManager())
        .environmentObject(MusicManager())
        .environmentObject(ListeningHistoryManager())
} 