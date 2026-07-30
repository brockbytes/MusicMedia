import SwiftUI

struct NearbyView: View {
    @EnvironmentObject var musicManager: MusicManager
    @EnvironmentObject var locationManager: LocationManager
    @EnvironmentObject var permissionsManager: PermissionsManager
    @StateObject private var viewModel = ViewModel()
    @State private var selectedProfile: ProfilePresentation?
    
    var body: some View {
        NavigationView {
            List {
                let nearbyUsers = musicManager.nearbyManager.nearbyUsers
                let isEmpty = nearbyUsers.isEmpty
                
                // Debug print
                let _ = print("🔄 NearbyView updating - Users count: \(nearbyUsers.count)")
                
                if !isEmpty {
                    ForEach(Array(nearbyUsers), id: \.key) { _, update in
                        let _ = print("📱 Displaying user: \(update.username) with song: \(update.song.title)")
                        UserSongListItem(
                            song: update.song,
                            username: update.username,
                            profileImageUrl: update.profileImageUrl,
                            timestamp: update.song.playbackDate,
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
                    ContentUnavailableView(
                        "No One Nearby",
                        systemImage: "wave.3.right",
                        description: Text("When people around you are listening to music, you'll see them here.")
                    )
                }
            }
            .listStyle(.plain)
            .navigationTitle("Nearby")
            .sheet(item: $selectedProfile) { profile in
                NavigationView {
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
                permissionsManager.requestLocationPermissionIfNeeded()
                locationManager.startUpdatingLocation()
            }
            .onDisappear {
                locationManager.stopUpdatingLocation()
            }
        }
    }
    
    class ViewModel: ObservableObject {
        private var timer: Timer?
        
        func startUpdateTimer(nearbyManager: NearbyConnectionManager) {
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    print("🔍 Checking nearby users - count: \(nearbyManager.nearbyUsers.count)")
                    print("🎵 Current songs: \(nearbyManager.nearbyUsers.map { "\($0.key): \($0.value.song.title)" }.joined(separator: ", "))")
                    self?.objectWillChange.send()
                }
            }
        }
        
        deinit {
            timer?.invalidate()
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