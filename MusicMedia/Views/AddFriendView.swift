import SwiftUI

struct AddFriendView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var authManager: AuthManager
    @State private var searchText = ""
    @State private var searchResults: [User] = []
    @State private var pendingRequestUserIds: Set<String> = []
    @State private var isSearching = false
    @State private var showError = false
    @State private var errorMessage = ""
    @State private var searchGeneration = 0
    
    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Search by username or name", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: searchText) { _, _ in
                            searchUsers()
                        }
                }
                
                if isSearching {
                    Section {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                    }
                } else if searchResults.isEmpty && !searchText.isEmpty {
                    Section {
                        Text("No users found")
                            .foregroundColor(.secondary)
                    }
                } else {
                    Section {
                        ForEach(searchResults) { user in
                            HStack(spacing: 12) {
                                ProfileAvatarView(
                                    profileImageUrl: user.profileImageUrl,
                                    size: 40
                                )
                                
                                NavigationLink {
                                    UserProfileView(user: user)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        if authManager.canViewListening(of: user) {
                                            Text(user.displayName)
                                                .font(.body)
                                                .foregroundColor(.primary)
                                            Text(user.username)
                                                .font(.caption)
                                                .foregroundColor(.secondary)
                                        } else {
                                            Text("@\(user.username)")
                                                .font(.body)
                                                .foregroundColor(.primary)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .navigationLinkIndicatorVisibility(.hidden)
                                
                                Spacer(minLength: 0)
                                
                                friendAction(for: user)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle("Add Friends")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
            }
            .task {
                await loadPendingRequests()
            }
            .alert("Error", isPresented: $showError) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(errorMessage)
            }
        }
    }
    
    @ViewBuilder
    private func friendAction(for user: User) -> some View {
        if user.id == authManager.currentUser?.id {
            EmptyView()
        } else if authManager.isFriend(user) {
            Text("Friends")
                .font(.caption)
                .foregroundColor(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.secondary.opacity(0.1))
                .cornerRadius(20)
        } else if let userId = user.id, pendingRequestUserIds.contains(userId) {
            Text("Requested")
                .font(.caption)
                .foregroundColor(.blue)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.blue.opacity(0.1))
                .cornerRadius(20)
        } else {
            Button(action: { sendFriendRequest(to: user) }) {
                Text("Add Friend")
                    .font(.caption)
                    .fontWeight(.medium)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.bordered)
        }
    }
    
    private func loadPendingRequests() async {
        if let pending = try? await authManager.fetchOutgoingPendingRequestUserIds() {
            pendingRequestUserIds = pending
        }
    }
    
    private func searchUsers() {
        guard !searchText.isEmpty else {
            searchResults = []
            return
        }
        
        isSearching = true
        searchGeneration += 1
        let generation = searchGeneration
        let query = searchText
        Task {
            do {
                async let resultsTask = authManager.searchUsers(matching: query)
                async let pendingTask = authManager.fetchOutgoingPendingRequestUserIds()
                let results = try await resultsTask
                let pending = try await pendingTask
                guard generation == searchGeneration else { return }
                searchResults = results
                pendingRequestUserIds = pending
            } catch {
                guard generation == searchGeneration else { return }
                errorMessage = error.localizedDescription
                showError = true
            }
            if generation == searchGeneration {
                isSearching = false
            }
        }
    }
    
    private func sendFriendRequest(to user: User) {
        guard let userId = user.id else { return }
        
        Task {
            do {
                try await authManager.sendFriendRequest(to: user)
                pendingRequestUserIds.insert(userId)
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }
}
