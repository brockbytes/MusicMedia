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
                                    
                                    UserListStat(title: "Followers", userIds: authManager.currentUser?.followers ?? [])
                                    
                                    UserListStat(title: "Following", userIds: authManager.currentUser?.following ?? [])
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
                        
                        if let discoveryCount = authManager.currentUser?.discoveryCount, discoveryCount > 0 {
                            Text(discoveryCount == 1 ? "put you onto 1 song" : "put you onto \(discoveryCount) songs")
                                .font(.subheadline)
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity, alignment: .leading)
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
                    
                    ListeningHistorySections(
                        pinnedSongs: listeningHistoryManager.pinnedSongs,
                        recentPlays: listeningHistoryManager.recentPlays
                    )
                    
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
        .environmentObject(DiscoveryManager())
} 