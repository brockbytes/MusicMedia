import SwiftUI

struct NearbyView: View {
    @EnvironmentObject var musicManager: MusicManager
    @EnvironmentObject var authManager: AuthManager
    @EnvironmentObject private var discoveryManager: DiscoveryManager
    @State private var selectedProfile: ProfilePresentation?
    @State private var saveTarget: SharedSongPresentation?
    @State private var saveError: String?
    @State private var showSaveError = false
    @State private var shareLinkRequests: [String: Task<URL, Error>] = [:]
    
    var body: some View {
        NavigationStack {
            List {
                let nearbyUsers = musicManager.nearbyManager.nearbyUsers
                let isEmpty = nearbyUsers.isEmpty
                
                if !isEmpty {
                    ForEach(Array(nearbyUsers), id: \.key) { _, update in
                        Group {
                            if let song = update.song {
                                UserSongListItem(
                                    song: song,
                                    username: update.username,
                                    profileImageUrl: update.profileImageUrl,
                                    timestamp: song.playbackDate,
                                    showsElapsedPlaybackTime: true,
                                    onViewProfile: { showProfile(for: update) },
                                    onSaveSong: {
                                        Task { await presentNearbySave(for: update, song: song) }
                                    },
                                    shareLinkProvider: {
                                        try await prepareNearbyShareLink(for: update, song: song)
                                    }
                                )
                            } else {
                                presenceRow(for: update)
                            }
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                    }
                } else {
                    if let user = authManager.currentUser,
                       let song = musicManager.currentSong {
                        UserSongListItem(
                            song: song,
                            username: user.username,
                            profileImageUrl: user.profileImageUrl,
                            timestamp: song.playbackDate,
                            showsProfileActions: false,
                            showsElapsedPlaybackTime: true,
                            usesLocalPlaybackClock: true
                        )
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                    }
                    
                    ContentUnavailableView(
                        "No One Nearby",
                        systemImage: "wave.3.right",
                        description: Text(
                            musicManager.currentSong == nil
                            ? "Play something in Apple Music. When people around you are listening, you'll see them here."
                            : "When people around you are listening, you'll see them here."
                        )
                    )
                }
            }
            .listStyle(.plain)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("Nearby")
                        .font(.title3)
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $selectedProfile) { profile in
                NavigationStack {
                    UserProfileView(
                        username: profile.username,
                        currentlyPlaying: profile.currentlyPlaying
                    )
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("Done") {
                                selectedProfile = nil
                            }
                        }
                    }
                }
            }
            .sheet(item: $saveTarget) { presentation in
                SharedSongView(presentation: presentation)
            }
            .alert("Couldn't Save", isPresented: $showSaveError) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(saveError ?? "Something went wrong.")
            }
            .onAppear {
                musicManager.nearbyManager.startIfNeeded()
            }
        }
    }

    private func showProfile(for update: NearbyListeningUpdate) {
        selectedProfile = ProfilePresentation(
            username: update.username,
            currentlyPlaying: update.song
        )
    }

    /// Someone who is nearby but isn't playing anything.
    private func presenceRow(for update: NearbyListeningUpdate) -> some View {
        Button {
            showProfile(for: update)
        } label: {
            HStack(spacing: 12) {
                ProfileAvatarView(profileImageUrl: update.profileImageUrl, size: 50)
                VStack(alignment: .leading, spacing: 3) {
                    Text("@\(update.username)")
                        .font(.body)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    Text("Nearby")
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

    private func presentNearbySave(for update: NearbyListeningUpdate, song: Song) async {
        do {
            let sharerUserId = try await nearbyUserId(for: update)

            saveTarget = SharedSongPresentation(
                sharerUserId: sharerUserId,
                sharerUsername: update.username,
                song: song,
                source: "nearbySave"
            )
        } catch {
            saveError = error.localizedDescription
            showSaveError = true
        }
    }

    private func nearbyUserId(for update: NearbyListeningUpdate) async throws -> String {
        if let userId = update.userId, !userId.isEmpty {
            return userId
        }
        let user = try await authManager.fetchUserProfile(username: update.username)
        guard let userId = user.id else {
            throw DiscoveryError.shareUnavailable
        }
        return userId
    }

    private func prepareNearbyShareLink(for update: NearbyListeningUpdate, song: Song) async throws -> URL {
        guard let viewerId = authManager.currentUser?.id else {
            throw DiscoveryError.notSignedIn
        }
        let key = "\(viewerId)_\(update.userId ?? update.username)_\(song.id)"
        // Share and Copy Link join the same request and reuse its completed URL.
        if let request = shareLinkRequests[key] {
            return try await request.value
        }
        let request = Task { @MainActor in
            let sourceUserId = try await nearbyUserId(for: update)
            let share = try await discoveryManager.createShareLink(
                songId: song.id,
                title: song.title,
                artist: song.artist,
                albumTitle: song.albumTitle,
                discoverySourceUserId: sourceUserId
            )
            return share.url
        }
        shareLinkRequests[key] = request
        do {
            return try await request.value
        } catch {
            shareLinkRequests.removeValue(forKey: key)
            throw error
        }
    }
}

// Helper struct to make the type explicit for ForEach
struct NearbyUser: Identifiable {
    let id: String
    let name: String
    let currentSong: Song?
    let profileImage: UIImage?
} 