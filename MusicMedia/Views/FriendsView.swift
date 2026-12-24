import SwiftUI

struct FriendsView: View {
    @EnvironmentObject var authManager: AuthManager
    @State private var showingAddFriend = false
    @State private var friends: [User] = []
    @State private var isLoading = true
    @State private var processingFriendIds: Set<String> = []
    @State private var friendPendingRemoval: User?
    @State private var errorMessage: String?
    @State private var showError = false
    
    var body: some View {
        NavigationStack {
            List {
                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 240)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                } else if friends.isEmpty {
                    ContentUnavailableView(
                        "No Friends Yet",
                        systemImage: "person.2",
                        description: Text("Add friends to see what they're listening to.")
                    )
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(friends) { friend in
                        NavigationLink {
                            UserProfileView(
                                user: friend,
                                currentlyPlaying: friend.sharesListening ? friend.currentlyPlaying : nil
                            )
                        } label: {
                            friendRow(for: friend)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                friendPendingRemoval = friend
                            } label: {
                                Label("Remove", systemImage: "person.badge.minus")
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollUpLargeTitle("Friends")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: { showingAddFriend = true }) {
                        Image(systemName: "person.badge.plus")
                    }
                }
            }
            .refreshable {
                await loadData()
            }
            .task {
                await loadData()
            }
            .onAppear {
                Task { await loadData() }
            }
            .alert("Error", isPresented: $showError) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(errorMessage ?? "Something went wrong.")
            }
            .confirmationDialog(
                "Remove Friend?",
                isPresented: Binding(
                    get: { friendPendingRemoval != nil },
                    set: { isPresented in
                        if !isPresented {
                            friendPendingRemoval = nil
                        }
                    }
                ),
                titleVisibility: .visible
            ) {
                Button("Remove Friend", role: .destructive) {
                    if let friendPendingRemoval {
                        removeFriend(friendPendingRemoval)
                    }
                }
                Button("Cancel", role: .cancel) {
                    friendPendingRemoval = nil
                }
            } message: {
                if let friendPendingRemoval {
                    Text("Remove \(friendPendingRemoval.username) from your friends? You can send a new friend request afterward.")
                }
            }
        }
        .sheet(isPresented: $showingAddFriend, onDismiss: {
            Task { await loadData() }
        }) {
            AddFriendView()
        }
    }
    
    @ViewBuilder
    private func friendRow(for friend: User) -> some View {
        HStack(spacing: 12) {
            ProfileAvatarView(profileImageUrl: friend.profileImageUrl, size: 44)
            
            VStack(alignment: .leading, spacing: 2) {
                Text(friend.displayName)
                    .font(.body)
                Text(friend.username)
                    .font(.caption)
                    .foregroundColor(.secondary)
                if friend.sharesListening, let song = friend.currentlyPlaying {
                    HStack(spacing: 4) {
                        Text("\(song.title) · \(song.artist)")
                            .lineLimit(1)
                        Text("·")
                        ElapsedPlaybackTimeView(
                            startTime: song.playbackDate,
                            duration: song.duration,
                            font: .caption,
                            color: .accentColor
                        )
                    }
                    .font(.caption)
                    .foregroundColor(.accentColor)
                }
            }
            
            Spacer(minLength: 0)
            
            if let friendId = friend.id, processingFriendIds.contains(friendId) {
                ProgressView()
            }
        }
        .padding(.vertical, 4)
    }
    
    private func loadData() async {
        isLoading = friends.isEmpty
        do {
            friends = try await authManager.fetchFriends()
        } catch {
            friends = []
            errorMessage = error.localizedDescription
            showError = true
        }
        isLoading = false
    }
    
    private func removeFriend(_ friend: User) {
        guard let friendId = friend.id else { return }
        
        processingFriendIds.insert(friendId)
        friendPendingRemoval = nil
        
        Task {
            do {
                try await authManager.removeFriend(friendId)
                friends.removeAll { $0.id == friendId }
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
            processingFriendIds.remove(friendId)
        }
    }
}
