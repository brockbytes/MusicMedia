//
//  ContentView.swift
//  MusicMedia
//
//  Created by Brockton Carnes on 3/13/25 Initial Commit.
//

import SwiftUI

struct ContentView: View {
    @EnvironmentObject var authManager: AuthManager
    
    var body: some View {
        Group {
            if authManager.isAuthenticated {
                if authManager.needsEmailVerification {
                    EmailVerificationView()
                } else {
                    MainTabView()
                }
            } else {
                AuthView()
            }
        }
        .animation(.default, value: authManager.isAuthenticated)
        .animation(.default, value: authManager.needsEmailVerification)
    }
}

#Preview {
    ContentView()
        .environmentObject(AuthManager())
}
