import SwiftUI

struct ActivityView: View {
    @EnvironmentObject var authManager: AuthManager
    @EnvironmentObject var activityManager: ActivityManager
    @EnvironmentObject var notificationManager: NotificationManager
    @State private var incomingRequests: [FriendRequest] = []
    @State private var hasLoadedOnce = false
    @State private var processingRequestIds: Set<String> = []
    @State private var errorMessage: String?
    @State private var showError = false
    @State private var showFriendConfirmation = false
    @State private var confirmedFriendUsername = ""
    
    private var hasContent: Bool {
        !incomingRequests.isEmpty || !activityManager.events.isEmpty
    }
    
    var body: some View {
        NavigationStack {
            List {
                if !hasLoadedOnce {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 240)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                } else if !hasContent {
                    ContentUnavailableView(
                        "No Activity",
                        systemImage: "bell",
                        description: Text("Friend requests and other updates will appear here.")
                    )
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                } else {
                    if !incomingRequests.isEmpty {
                        Section("Friend Requests") {
                            ForEach(incomingRequests) { request in
                                incomingRequestRow(request)
                            }
                        }
                    }
                    
                    if !activityManager.events.isEmpty {
                        Section("Recent Activity") {
                            ForEach(activityManager.events) { event in
                                activityEventRow(event)
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("Activity")
                        .font(.title3)
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if !incomingRequests.isEmpty {
                        Text("\(incomingRequests.count)")
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.accentColor)
                            .clipShape(Capsule())
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .refreshable {
                await reloadFriendRequests()
            }
            .task {
                await bootstrap()
                try? await notificationManager.requestAuthorization()
            }
            .onAppear {
                Task { await reloadFriendRequests() }
            }
            .alert("Error", isPresented: $showError) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(errorMessage ?? "Something went wrong.")
            }
            .alert("You're Now Friends", isPresented: $showFriendConfirmation) {
                Button("OK", role: .cancel) { }
            } message: {
                Text("You and \(confirmedFriendUsername) are now friends. You can message each other from Inbox.")
            }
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
            .navigationLinkIndicatorVisibility(.hidden)
            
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
    private func activityEventRow(_ event: ActivityEvent) -> some View {
        NavigationLink {
            UserProfileView(user: event.actorUser)
        } label: {
            HStack(spacing: 12) {
                ProfileAvatarView(profileImageUrl: event.actorUser.profileImageUrl, size: 44)
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.summaryText)
                        .font(.body)
                        .fontWeight(event.isRead ? .regular : .semibold)
                        .foregroundColor(.primary)
                        .multilineTextAlignment(.leading)
                    
                    if let songTitle = event.songTitle, !songTitle.isEmpty {
                        Text(songTitle)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        Text(UserSongListItem.formatTimeAgo(event.timestamp, relativeTo: context.date))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .navigationLinkIndicatorVisibility(.hidden)
        .simultaneousGesture(TapGesture().onEnded {
            markEventReadIfNeeded(event)
        })
    }
    
    private func bootstrap() async {
        guard let currentUserId = authManager.currentUser?.id else {
            hasLoadedOnce = true
            return
        }
        
        await reloadFriendRequests()
        await activityManager.prepareFeed(for: currentUserId)
        hasLoadedOnce = true
    }
    
    private func reloadFriendRequests() async {
        do {
            incomingRequests = try await authManager.fetchIncomingFriendRequests()
        } catch {
            errorMessage = error.localizedDescription
            showError = true
        }
    }
    
    private func markEventReadIfNeeded(_ event: ActivityEvent) {
        guard !event.isRead,
              let currentUserId = authManager.currentUser?.id else { return }
        
        Task {
            try? await activityManager.markEventAsRead(
                userId: currentUserId,
                eventId: event.id
            )
        }
    }
    
    private func respondToRequest(_ request: FriendRequest, accept: Bool) {
        guard let fromUserId = request.fromUser.id else { return }
        
        processingRequestIds.insert(request.id)
        Task {
            do {
                if accept {
                    try await authManager.acceptFriendRequest(from: fromUserId)
                    
                    if let currentUserId = authManager.currentUser?.id {
                        try? await activityManager.recordFriendRequestAccepted(
                            requesterId: fromUserId,
                            acceptedById: currentUserId
                        )
                    }
                    
                    confirmedFriendUsername = request.fromUser.username
                    showFriendConfirmation = true
                    
                    notificationManager.scheduleNotification(
                        title: "Friend Added",
                        body: "You and \(request.fromUser.username) are now friends.",
                        identifier: "friend-accepted-\(fromUserId)"
                    )
                } else {
                    try await authManager.rejectFriendRequest(from: fromUserId)
                }
                incomingRequests.removeAll { $0.fromUser.id == fromUserId }
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
            processingRequestIds.remove(request.id)
        }
    }
}
