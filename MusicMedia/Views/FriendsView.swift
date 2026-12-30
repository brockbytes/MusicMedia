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
    @State private var saveTarget: SharedSongPresentation?
    @State private var selectedFriendId: String?
    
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
                        friendRow(for: friend)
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
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("Friends")
                        .font(.title3)
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: { showingAddFriend = true }) {
                        Image(systemName: "person.badge.plus")
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $selectedFriendId) { friendId in
                if let friend = friends.first(where: { $0.id == friendId }) {
                    UserProfileView(user: friend, currentlyPlaying: friend.currentlyPlaying)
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
        .sheet(item: $saveTarget) { presentation in
            SharedSongView(presentation: presentation)
        }
    }
    
    private func friendRow(for friend: User) -> some View {
        let isRemoving = friend.id.map(processingFriendIds.contains) ?? false
        return ListenerRow(
            username: friend.username,
            profileImageUrl: friend.profileImageUrl,
            song: friend.currentlyPlaying,
            idleText: "Not playing",
            onViewProfile: { selectedFriendId = friend.id },
            onSaveSong: { song in
                guard let friendId = friend.id else { return }
                saveTarget = SharedSongPresentation(
                    sharerUserId: friendId,
                    sharerUsername: friend.username,
                    song: song,
                    source: "friendSave"
                )
            },
            sourceUserId: {
                guard let friendId = friend.id else { throw DiscoveryError.shareUnavailable }
                return friendId
            }
        )
        .opacity(isRemoving ? 0.5 : 1)
        .disabled(isRemoving)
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
