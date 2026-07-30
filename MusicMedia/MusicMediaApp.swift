//
//  MusicMediaApp.swift
//  MusicMedia
//
//  Created by Brockton Carnes on 3/13/25.
//

import SwiftUI
import FirebaseCore
import FirebaseStorage

@main
struct MusicMediaApp: App {
    @StateObject private var authManager = AuthManager()
    @StateObject private var permissionsManager = PermissionsManager()
    @StateObject private var musicManager = MusicManager()
    @StateObject private var locationManager = LocationManager()
    @StateObject private var notificationManager = NotificationManager()
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    
    var body: some Scene {
        WindowGroup {
            Group {
                if authManager.isAuthenticated {
                    AuthenticatedRootView()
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
            .environmentObject(locationManager)
            .environmentObject(notificationManager)
        }
    }
}

private struct AuthenticatedRootView: View {
    @EnvironmentObject var musicManager: MusicManager
    @EnvironmentObject var authManager: AuthManager
    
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
        .onAppear {
            syncNearbyUserProfile()
            Task {
                await musicManager.setup()
            }
        }
        .onChange(of: authManager.currentUser?.username) { _, _ in
            syncNearbyUserProfile()
        }
        .onChange(of: authManager.currentUser?.profileImageUrl) { _, _ in
            syncNearbyUserProfile()
        }
    }
    
    @available(iOS 26.1, *)
    private var modernTabShell: some View {
        tabView
            .tabBarMinimizeBehavior(.never)
            .tabViewBottomAccessory(isEnabled: musicManager.currentSong != nil) {
                miniPlayerAccessory
            }
    }
    
    @available(iOS 26.0, *)
    private var modernTabShellWithoutEnabledFlag: some View {
        tabView
            .tabBarMinimizeBehavior(.never)
            .tabViewBottomAccessory {
                if musicManager.currentSong != nil {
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
            
            if musicManager.currentSong != nil {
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
