import SwiftUI

struct UserProfileView: View {
    @EnvironmentObject var authManager: AuthManager
    @EnvironmentObject private var musicManager: MusicManager
    @EnvironmentObject private var activityManager: ActivityManager
    @Environment(\.dismiss) private var dismiss
    
    private let prefilledUser: User?
    private let lookupUsername: String?
    private let currentlyPlaying: Song?
    
    @State private var user: User?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var requestSent = false
    @State private var incomingRequestPending = false
    @State private var isSendingRequest = false
    @State private var isRemovingFriend = false
    @State private var isRespondingToRequest = false
    @State private var showRemoveFriendConfirmation = false
    @State private var showError = false
    
    init(user: User, currentlyPlaying: Song? = nil) {
        self.prefilledUser = user
        self.lookupUsername = nil
        self.currentlyPlaying = currentlyPlaying
    }
    
    init(username: String, currentlyPlaying: Song? = nil) {
        self.prefilledUser = nil
        self.lookupUsername = username
        self.currentlyPlaying = currentlyPlaying
    }
    
    private var isOwnProfile: Bool {
        guard let userId = displayedUser?.id,
              let currentUserId = authManager.currentUser?.id else {
            return false
        }
        return userId == currentUserId
    }
    
    private var displayedUser: User? {
        user ?? prefilledUser
    }
    
    private var resolvedCurrentlyPlaying: Song? {
        if let displayedUser, !authManager.canViewListening(of: displayedUser) {
            return nil
        }
        if let username = displayedUser?.username,
           let nearbySong = musicManager.nearbyManager.nearbyUsers.values.first(where: { $0.username == username })?.song {
            return nearbySong
        }
        if let currentlyPlaying {
            return currentlyPlaying
        }
        return displayedUser?.currentlyPlaying
    }
    
    var body: some View {
        Group {
            if isLoading && displayedUser == nil {
                ProgressView("Loading profile...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage, displayedUser == nil {
                ContentUnavailableView(
                    "Profile Unavailable",
                    systemImage: "person.crop.circle.badge.exclamationmark",
                    description: Text(errorMessage)
                )
            } else if let displayedUser {
                ScrollView {
                    VStack(spacing: 20) {
                        profileHeader(for: displayedUser)
                        
                        if !displayedUser.socialMediaLinks.isEmpty {
                            socialLinksView(displayedUser.socialMediaLinks)
                        }
                        
                        if !isOwnProfile {
                            friendActionButton(for: displayedUser)
                        }
                        
                        if let resolvedCurrentlyPlaying {
                            currentlyPlayingSection(song: resolvedCurrentlyPlaying)
                        }
                    }
                    .padding(.top, 12)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                if let displayedUser {
                    Text(displayedUser.username)
                        .font(.title3)
                        .fontWeight(.semibold)
                }
            }
        }
        .task {
            await loadProfile()
        }
        .confirmationDialog(
            "Remove Friend?",
            isPresented: $showRemoveFriendConfirmation,
            titleVisibility: .visible
        ) {
            Button("Remove Friend", role: .destructive) {
                removeFriend()
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            if let displayedUser {
                Text("Remove \(displayedUser.username) from your friends? You can send a new friend request afterward.")
            }
        }
        .alert("Error", isPresented: $showError) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(errorMessage ?? "Something went wrong.")
        }
    }
    
    @ViewBuilder
    private func profileHeader(for user: User) -> some View {
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 20) {
                profileImage(for: user)
                
                VStack(alignment: .leading, spacing: 8) {
                    Text(user.displayName)
                        .font(.subheadline)
                    
                    HStack(spacing: 30) {
                        statItem(value: user.posts.count, label: "Posts")
                        statItem(value: user.followers.count, label: "Followers")
                        statItem(value: user.following.count, label: "Following")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            
            if let bio = user.bio, !bio.isEmpty {
                Text(bio)
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal)
    }
    
    @ViewBuilder
    private func profileImage(for user: User) -> some View {
        ProfileAvatarView(profileImageUrl: user.profileImageUrl, size: 86)
    }
    
    @ViewBuilder
    private func currentlyPlayingSection(song: Song) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Currently Playing")
                .font(.headline)
                .padding(.horizontal)
            
            UserSongListItem(
                song: song,
                username: displayedUser?.username ?? "",
                profileImageUrl: displayedUser?.profileImageUrl,
                timestamp: song.playbackDate,
                showsProfileActions: false,
                showsElapsedPlaybackTime: true,
                usesLocalPlaybackClock: isOwnProfile
            )
        }
    }
    
    @ViewBuilder
    private func friendActionButton(for user: User) -> some View {
        VStack(spacing: 10) {
            if authManager.isFriend(user) {
                Text("Friends")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.secondary.opacity(0.1))
                    .cornerRadius(8)
                
                Button(action: { showRemoveFriendConfirmation = true }) {
                    Text(isRemovingFriend ? "Removing..." : "Remove Friend")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.red)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.red.opacity(0.1))
                        .cornerRadius(8)
                }
                .disabled(isRemovingFriend)
            } else if incomingRequestPending {
                HStack(spacing: 10) {
                    Button(action: { respondToIncomingRequest(accept: true) }) {
                        Text(isRespondingToRequest ? "Saving..." : "Accept")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.accentColor)
                            .cornerRadius(8)
                    }
                    .disabled(isRespondingToRequest)
                    
                    Button(action: { respondToIncomingRequest(accept: false) }) {
                        Text("Decline")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.secondary.opacity(0.12))
                            .cornerRadius(8)
                    }
                    .disabled(isRespondingToRequest)
                }
            } else if requestSent {
                Text("Requested")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.blue)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.blue.opacity(0.1))
                    .cornerRadius(8)
            } else {
                Button(action: { sendFriendRequest(to: user) }) {
                    Text(isSendingRequest ? "Sending..." : "Add Friend")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.accentColor)
                        .cornerRadius(8)
                }
                .disabled(isSendingRequest)
            }
        }
        .padding(.horizontal)
    }
    
    private func statItem(value: Int, label: String) -> some View {
        VStack {
            Text("\(value)")
                .font(.headline)
            Text(label)
                .font(.caption)
        }
    }
    
    private func loadProfile() async {
        if let prefilledUser {
            user = prefilledUser
            isLoading = false
            if let userId = prefilledUser.id,
               let fetchedUser = try? await authManager.fetchUserProfile(userId: userId) {
                user = fetchedUser
                await loadFriendRequestState(for: fetchedUser)
            } else {
                await loadFriendRequestState(for: prefilledUser)
            }
            return
        }
        
        guard let lookupUsername else {
            isLoading = false
            return
        }
        
        isLoading = true
        errorMessage = nil
        
        do {
            let fetchedUser = try await authManager.fetchUserProfile(username: lookupUsername)
            user = fetchedUser
            await loadFriendRequestState(for: fetchedUser)
        } catch {
            errorMessage = error.localizedDescription
        }
        
        isLoading = false
    }
    
    private func loadFriendRequestState(for user: User) async {
        guard let userId = user.id, !authManager.isFriend(user) else { return }
        
        if let sent = try? await authManager.hasSentFriendRequest(to: userId) {
            requestSent = sent
        }
        if let received = try? await authManager.hasReceivedFriendRequest(from: userId) {
            incomingRequestPending = received
        }
    }
    
    private func respondToIncomingRequest(accept: Bool) {
        guard let userId = displayedUser?.id else { return }
        
        isRespondingToRequest = true
        Task {
            do {
                if accept {
                    try await authManager.acceptFriendRequest(from: userId)
                    if let currentUserId = authManager.currentUser?.id {
                        try? await activityManager.recordFriendRequestAccepted(
                            requesterId: userId,
                            acceptedById: currentUserId
                        )
                    }
                    incomingRequestPending = false
                    if let refreshedUser = try? await authManager.fetchUserProfile(userId: userId) {
                        self.user = refreshedUser
                    }
                } else {
                    try await authManager.rejectFriendRequest(from: userId)
                    incomingRequestPending = false
                }
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
            isRespondingToRequest = false
        }
    }
    
    @ViewBuilder
    private func socialLinksView(_ links: [String: String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(SocialMediaLink.platforms, id: \.self) { platform in
                if let username = links[platform], !username.isEmpty {
                    Label("\(platform): \(username)", systemImage: SocialMediaLink.getIcon(for: platform))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
    }
    
    private func sendFriendRequest(to user: User) {
        isSendingRequest = true
        Task {
            do {
                try await authManager.sendFriendRequest(to: user)
                requestSent = true
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
            isSendingRequest = false
        }
    }
    
    private func removeFriend() {
        guard let user = displayedUser, let userId = user.id else { return }
        
        isRemovingFriend = true
        Task {
            do {
                try await authManager.removeFriend(userId)
                requestSent = false
                if let refreshedUser = try? await authManager.fetchUserProfile(userId: userId) {
                    self.user = refreshedUser
                }
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
            isRemovingFriend = false
        }
    }
}
