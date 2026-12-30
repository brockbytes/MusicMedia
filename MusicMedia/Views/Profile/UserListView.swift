import SwiftUI

/// The people in a followers or following list.
struct UserListView: View {
    @EnvironmentObject private var authManager: AuthManager
    
    let title: String
    let userIds: [String]
    
    @State private var users: [User] = []
    @State private var isLoading = true
    
    var body: some View {
        List(users) { user in
            NavigationLink {
                UserProfileView(user: user)
            } label: {
                HStack(spacing: 12) {
                    ProfileAvatarView(profileImageUrl: user.profileImageUrl, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        if authManager.canViewListening(of: user) {
                            Text(user.displayName)
                                .font(.body)
                            Text(user.username)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("@\(user.username)")
                                .font(.body)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .navigationLinkIndicatorVisibility(.hidden)
        }
        .listStyle(.plain)
        .overlay {
            if isLoading {
                ProgressView()
            } else if users.isEmpty {
                ContentUnavailableView("No \(title)", systemImage: "person.2")
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: userIds) {
            isLoading = users.isEmpty
            let loaded = await authManager.fetchUserProfiles(userIds: userIds)
            guard !Task.isCancelled else { return }
            users = loaded
            isLoading = false
        }
    }
}

/// A tappable count on a profile that opens the matching list of people.
struct UserListStat: View {
    let title: String
    let userIds: [String]
    
    var body: some View {
        NavigationLink {
            UserListView(title: title, userIds: userIds)
        } label: {
            VStack {
                Text("\(userIds.count)")
                    .font(.headline)
                Text(title)
                    .font(.caption)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
