import SwiftUI

struct FriendsView: View {
    @EnvironmentObject var authManager: AuthManager
    @State private var showingAddFriend = false
    @State private var friends: [User] = []
    @State private var incomingRequests: [FriendRequest] = []
    @State private var isLoading = true
    @State private var processingRequestIds: Set<String> = []
    @State private var errorMessage: String?
    @State private var showError = false
    
    var body: some View {
        NavigationView {
            Group {
                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if friends.isEmpty && incomingRequests.isEmpty {
                    ContentUnavailableView(
                        "No Friends Yet",
                        systemImage: "person.2",
                        description: Text("Add friends to see what they're listening to.")
                    )
                } else {
                    List {
                        if !incomingRequests.isEmpty {
                            Section("Friend Requests") {
                                ForEach(incomingRequests) { request in
                                    incomingRequestRow(request)
                                }
                            }
                        }
                        
                        if !friends.isEmpty {
                            Section("Friends") {
                                ForEach(friends) { friend in
                                    NavigationLink {
                                        UserProfileView(user: friend)
                                    } label: {
                                        friendRow(for: friend)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("Friends")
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
            .alert("Error", isPresented: $showError) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(errorMessage ?? "Something went wrong.")
            }
        }
        .sheet(isPresented: $showingAddFriend, onDismiss: {
            Task { await loadData() }
        }) {
            AddFriendView()
        }
    }
    
    @ViewBuilder
    private func incomingRequestRow(_ request: FriendRequest) -> some View {
        HStack(spacing: 12) {
            NavigationLink {
                UserProfileView(user: request.fromUser)
            } label: {
                HStack(spacing: 12) {
                    ProfileAvatarView(profileImageUrl: request.fromUser.profileImageUrl, size: 44)
                    
                    VStack(alignment: .leading, spacing: 2) {
                        Text(request.fromUser.displayName)
                            .font(.body)
                            .foregroundColor(.primary)
                        Text(request.fromUser.username)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
            
            Spacer(minLength: 8)
            
            if processingRequestIds.contains(request.id) {
                ProgressView()
            } else {
                HStack(spacing: 8) {
                    Button("Accept") {
                        respondToRequest(request, accept: true)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    
                    Button("Decline") {
                        respondToRequest(request, accept: false)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(.vertical, 4)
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
            }
        }
        .padding(.vertical, 4)
    }
    
    private func loadData() async {
        isLoading = true
        do {
            async let friendsTask = authManager.fetchFriends()
            async let requestsTask = authManager.fetchIncomingFriendRequests()
            friends = try await friendsTask
            incomingRequests = try await requestsTask
        } catch {
            friends = []
            incomingRequests = []
            errorMessage = error.localizedDescription
            showError = true
        }
        isLoading = false
    }
    
    private func respondToRequest(_ request: FriendRequest, accept: Bool) {
        guard let fromUserId = request.fromUser.id else { return }
        
        processingRequestIds.insert(request.id)
        Task {
            do {
                if accept {
                    try await authManager.acceptFriendRequest(from: fromUserId)
                } else {
                    try await authManager.rejectFriendRequest(from: fromUserId)
                }
                incomingRequests.removeAll { $0.id == request.id }
                friends = try await authManager.fetchFriends()
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
            processingRequestIds.remove(request.id)
        }
    }
}
