import SwiftUI

struct NearbyView: View {
    @EnvironmentObject var musicManager: MusicManager
    @EnvironmentObject var authManager: AuthManager
    @State private var selectedProfile: ProfilePresentation?
    @State private var saveTarget: SharedSongPresentation?
    @State private var saveError: String?
    @State private var showSaveError = false
    
    var body: some View {
        NavigationStack {
            List {
                let nearbyUsers = musicManager.nearbyManager.nearbyUsers
                let isEmpty = nearbyUsers.isEmpty
                
                if !isEmpty {
                    ForEach(Array(nearbyUsers), id: \.key) { _, update in
                        ListenerRow(
                            username: update.username,
                            profileImageUrl: update.profileImageUrl,
                            song: update.song,
                            idleText: "Nearby",
                            onViewProfile: { showProfile(for: update) },
                            onSaveSong: { song in
                                Task { await presentNearbySave(for: update, song: song) }
                            },
                            sourceUserId: { try await nearbyUserId(for: update) }
                        )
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
}

// Helper struct to make the type explicit for ForEach
struct NearbyUser: Identifiable {
    let id: String
    let name: String
    let currentSong: Song?
    let profileImage: UIImage?
} 