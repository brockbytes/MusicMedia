import SwiftUI

struct ComposeConversationView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var authManager: AuthManager
    @EnvironmentObject var messageManager: MessageManager
    
    let onSelectFriend: (String, User) -> Void
    
    @State private var friends: [User] = []
    @State private var searchText = ""
    @State private var isLoading = true
    @State private var isCreatingConversation = false
    @State private var errorMessage: String?
    @State private var showError = false
    
    private var filteredFriends: [User] {
        guard !searchText.isEmpty else { return friends }
        
        let query = searchText.lowercased()
        return friends.filter {
            $0.username.lowercased().contains(query) ||
            $0.displayName.lowercased().contains(query)
        }
    }
    
    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if friends.isEmpty {
                    ContentUnavailableView(
                        "No Friends Yet",
                        systemImage: "person.2",
                        description: Text("Add friends to start a conversation.")
                    )
                } else if filteredFriends.isEmpty {
                    ContentUnavailableView(
                        "No Results",
                        systemImage: "magnifyingglass",
                        description: Text("Try a different name or username.")
                    )
                } else {
                    List(filteredFriends) { friend in
                        Button {
                            startConversation(with: friend)
                        } label: {
                            HStack(spacing: 12) {
                                ProfileAvatarView(profileImageUrl: friend.profileImageUrl, size: 44)
                                
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(friend.displayName)
                                        .font(.body)
                                        .foregroundColor(.primary)
                                    Text(friend.username)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                
                                Spacer()
                                
                                if isCreatingConversation {
                                    ProgressView()
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                        .disabled(isCreatingConversation)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("New Message")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Search friends")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
            }
            .task {
                await loadFriends()
            }
            .alert("Error", isPresented: $showError) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(errorMessage ?? "Something went wrong.")
            }
        }
    }
    
    private func loadFriends() async {
        isLoading = true
        do {
            friends = try await authManager.fetchFriends()
        } catch {
            friends = []
            errorMessage = error.localizedDescription
            showError = true
        }
        isLoading = false
    }
    
    private func startConversation(with friend: User) {
        guard let currentUserId = authManager.currentUser?.id else { return }
        
        isCreatingConversation = true
        Task {
            do {
                let conversationId = try await messageManager.getOrCreateConversation(
                    with: friend,
                    currentUserId: currentUserId
                )
                onSelectFriend(conversationId, friend)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
            isCreatingConversation = false
        }
    }
}
