import SwiftUI

struct NearbyView: View {
    @EnvironmentObject var musicManager: MusicManager
    @EnvironmentObject var authManager: AuthManager
    @State private var selectedProfile: ProfilePresentation?
    
    var body: some View {
        NavigationStack {
            List {
                let nearbyUsers = musicManager.nearbyManager.nearbyUsers
                let isEmpty = nearbyUsers.isEmpty
                
                if !isEmpty {
                    ForEach(Array(nearbyUsers), id: \.key) { _, update in
                        UserSongListItem(
                            song: update.song,
                            username: update.username,
                            profileImageUrl: update.profileImageUrl,
                            timestamp: update.song.playbackDate,
                            showsElapsedPlaybackTime: true,
                            onViewProfile: {
                                selectedProfile = ProfilePresentation(
                                    username: update.username,
                                    currentlyPlaying: update.song
                                )
                            }
                        )
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                    }
                } else {
                    if let user = authManager.currentUser,
                       let song = musicManager.currentSong {
                        Section("You're Listening") {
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
            .scrollUpLargeTitle("Nearby")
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
            .onAppear {
                musicManager.nearbyManager.startIfNeeded()
            }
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