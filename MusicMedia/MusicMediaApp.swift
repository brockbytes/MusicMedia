//
//  MusicMediaApp.swift
//  MusicMedia
//
//  Created by Brockton Carnes on 3/13/25.
//

import SwiftUI
import FirebaseCore
import FirebaseStorage
import GoogleSignIn

@main
struct MusicMediaApp: App {
    @StateObject private var authManager = AuthManager()
    @StateObject private var permissionsManager = PermissionsManager()
    @StateObject private var musicManager = MusicManager()
    @StateObject private var notificationManager = NotificationManager()
    @StateObject private var messageManager = MessageManager()
    @StateObject private var activityManager = ActivityManager()
    @StateObject private var listeningHistoryManager = ListeningHistoryManager()
    @StateObject private var discoveryManager = DiscoveryManager()
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    
    var body: some Scene {
        WindowGroup {
            Group {
                if authManager.isAuthenticated {
                    if authManager.needsProfileSetup {
                        CompleteProfileView()
                    } else if authManager.needsEmailVerification {
                        EmailVerificationView()
                    } else {
                        AuthenticatedRootView()
                    }
                } else if authManager.isInitialized {
                    AuthView()
                } else {
                    ProgressView()
                        .onAppear {
                            Task {
                                await authManager.initialize()
                            }
                        }
                }
            }
            .environmentObject(authManager)
            .environmentObject(permissionsManager)
            .environmentObject(musicManager)
            .environmentObject(notificationManager)
            .environmentObject(messageManager)
            .environmentObject(activityManager)
            .environmentObject(listeningHistoryManager)
            .environmentObject(discoveryManager)
            .onOpenURL { url in
                if url.scheme == "musicmedia" {
                    discoveryManager.handleIncomingURL(url)
                } else {
                    GIDSignIn.sharedInstance.handle(url)
                }
            }
            .onChange(of: authManager.isAuthenticated) { _, isAuthenticated in
                if isAuthenticated {
                    Task { await discoveryManager.openPendingShareIfPossible() }
                }
            }
            .onAppear {
                messageManager.configure(authManager: authManager)
                activityManager.configure(
                    authManager: authManager,
                    notificationManager: notificationManager
                )
            }
        }
    }
}

private struct AuthenticatedRootView: View {
    @EnvironmentObject var musicManager: MusicManager
    @EnvironmentObject var authManager: AuthManager
    @EnvironmentObject var notificationManager: NotificationManager
    @EnvironmentObject var messageManager: MessageManager
    @EnvironmentObject var activityManager: ActivityManager
    @EnvironmentObject var listeningHistoryManager: ListeningHistoryManager
    @EnvironmentObject var discoveryManager: DiscoveryManager
    
    var body: some View {
        Group {
            if #available(iOS 26.1, *) {
                modernTabShell
            } else if #available(iOS 26.0, *) {
                modernTabShellWithoutEnabledFlag
            } else {
                legacyTabShell
            }
        }
        .sheet(item: $discoveryManager.pendingShare) { presentation in
            SharedSongView(presentation: presentation)
        }
        .onAppear {
            syncNearbyUserProfile()
            startSocialListeners()
            Task { await discoveryManager.openPendingShareIfPossible() }
            musicManager.persistCurrentlyPlaying = { song in
                await authManager.updateCurrentlyPlaying(song)
            }
            musicManager.nearbyManager.updateIdentity(
                userId: authManager.currentUser?.id,
                privacy: authManager.currentUser?.listeningPrivacy ?? .private_
            )
            musicManager.nearbyManager.updateFriends(authManager.friendIds)
            musicManager.nearbyManager.startIfNeeded()
            Task {
                await musicManager.setup()
            }
        }
        .onDisappear {
            messageManager.stopListening()
            activityManager.stopListening()
            musicManager.nearbyManager.stop()
            listeningHistoryManager.reset()
        }
        .onChange(of: musicManager.currentSong?.id) { _, _ in
            Task {
                await notePlaybackAndPublishIfCommitted()
            }
        }
        .onChange(of: musicManager.playbackTime) { _, _ in
            Task {
                await notePlaybackAndPublishIfCommitted()
            }
        }
        .onChange(of: musicManager.isPlaying) { _, _ in
            Task {
                await notePlaybackAndPublishIfCommitted()
            }
        }
        .onChange(of: authManager.currentUser?.id) { _, userId in
            startSocialListeners()
            musicManager.nearbyManager.updateIdentity(
                userId: userId,
                privacy: authManager.currentUser?.listeningPrivacy ?? .private_
            )
        }
        .onChange(of: authManager.friendIds) { _, friendIds in
            musicManager.nearbyManager.updateFriends(friendIds)
        }
        .onChange(of: authManager.currentUser?.username) { _, _ in
            syncNearbyUserProfile()
        }
        .onChange(of: authManager.currentUser?.profileImageUrl) { _, _ in
            syncNearbyUserProfile()
        }
        .onChange(of: authManager.currentUser?.listeningPrivacy) { _, privacy in
            musicManager.nearbyManager.updateIdentity(
                userId: authManager.currentUser?.id,
                privacy: privacy ?? .private_
            )
        }
    }
    
    private func notePlaybackAndPublishIfCommitted() async {
        guard let committedSong = await listeningHistoryManager.notePlayback(
            song: musicManager.currentSong,
            isPlaying: musicManager.isPlaying
        ) else { return }
        await musicManager.publishCommittedListen(committedSong)
    }
    
    private func startSocialListeners() {
        guard let userId = authManager.currentUser?.id else { return }
        messageManager.startListening(for: userId)
        Task {
            await activityManager.prepareFeed(for: userId)
        }
        Task {
            await listeningHistoryManager.load()
        }
    }
    
    private var showsMiniPlayer: Bool {
        musicManager.currentSong != nil && !messageManager.isChatOpen
    }
    
    @available(iOS 26.1, *)
    private var modernTabShell: some View {
        tabView
            .tabBarMinimizeBehavior(.never)
            .tabViewBottomAccessory(isEnabled: showsMiniPlayer) {
                miniPlayerAccessory
            }
    }
    
    @available(iOS 26.0, *)
    private var modernTabShellWithoutEnabledFlag: some View {
        tabView
            .tabBarMinimizeBehavior(.never)
            .tabViewBottomAccessory {
                if showsMiniPlayer {
                    miniPlayerAccessory
                }
            }
    }
    
    private var miniPlayerAccessory: some View {
        MiniPlayerView(style: .systemAccessory)
            .padding(.horizontal, BottomBarMetrics.horizontalInset)
    }
    
    private var legacyTabShell: some View {
        ZStack(alignment: .bottom) {
            legacyTabView
            
            if showsMiniPlayer {
                VStack(spacing: BottomBarMetrics.barSpacing) {
                    MiniPlayerView(style: .standalone)
                        .padding(.horizontal, BottomBarMetrics.horizontalInset)
                    
                    Color.clear
                        .frame(height: BottomBarMetrics.tabBarContentHeight)
                }
            }
        }
    }
    
    private var tabView: some View {
        TabView {
            NearbyView()
                .tabItem {
                    Label("Nearby", systemImage: "wave.3.right")
                }
            
            FriendsView()
                .tabItem {
                    Label("Friends", systemImage: "person.2")
                }
            
            ActivityView()
                .tabItem {
                    Label("Activity", systemImage: "bell")
                }
            
            InboxView()
                .tabItem {
                    Label("Inbox", systemImage: "paperplane")
                }
            
            ProfileView()
                .tabItem {
                    Label("Profile", systemImage: "person.circle")
                }
        }
    }
    
    private var legacyTabView: some View {
        tabView
            .toolbarBackground(.ultraThinMaterial, for: .tabBar)
            .toolbarBackground(.visible, for: .tabBar)
    }
    
    private func syncNearbyUserProfile() {
        musicManager.nearbyManager.updateUserProfile(
            username: authManager.currentUser?.username,
            profileImageUrl: authManager.currentUser?.profileImageUrl
        )
    }
}
