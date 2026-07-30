import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var permissionsManager: PermissionsManager
    @EnvironmentObject var authManager: AuthManager
    @EnvironmentObject var musicManager: MusicManager
    @Environment(\.dismiss) private var dismiss
    @State private var showingEditProfile = false
    @State private var errorMessage: String?
    @State private var showError = false
    @State private var isSigningOut = false
    @State private var showDeleteAccountAlert = false
    @State private var isDeletingAccount = false
    @State private var showPasswordPrompt = false
    @State private var password = ""
    
    var body: some View {
        List {
            // Profile Section
            Section("Profile") {
                Button {
                    showingEditProfile = true
                } label: {
                    HStack {
                        Text("Edit Profile")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .foregroundColor(.secondary)
                    }
                }
                .foregroundColor(.primary)
                
                NavigationLink {
                    PermissionsView()
                } label: {
                    HStack {
                        Text("Photo Library Access")
                        Spacer()
                        if permissionsManager.permissionStatuses[.photoLibrary] == .granted {
                            Text("Granted")
                                .foregroundColor(.green)
                        } else if permissionsManager.permissionStatuses[.photoLibrary] == .denied {
                            Text("Denied")
                                .foregroundColor(.red)
                        } else {
                            Text("Not Set")
                        }
                    }
                }
            }
            
            // Music Settings
            Section("Music") {
                NavigationLink {
                    PermissionsView()
                } label: {
                    HStack {
                        Text("Music Library Access")
                        Spacer()
                        if permissionsManager.permissionStatuses[.music] == .granted {
                            Text("Granted")
                                .foregroundColor(.green)
                        } else if permissionsManager.permissionStatuses[.music] == .denied {
                            Text("Denied")
                                .foregroundColor(.red)
                        } else {
                            Text("Not Set")
                        }
                    }
                }
                
                Toggle("Show Mini Player", isOn: .constant(true))
                    .tint(.accentColor)
            }
            
            // Nearby Settings
            Section("Nearby") {
                NavigationLink {
                    PermissionsView()
                } label: {
                    HStack {
                        Text("Location Access")
                        Spacer()
                        if permissionsManager.permissionStatuses[.location] == .granted {
                            Text("Granted")
                                .foregroundColor(.green)
                        } else if permissionsManager.permissionStatuses[.location] == .denied {
                            Text("Denied")
                                .foregroundColor(.red)
                        } else {
                            Text("Not Set")
                        }
                    }
                }
                
                Toggle("Visible to Nearby Users", isOn: .constant(true))
                    .tint(.accentColor)
            }
            
            // Notifications
            Section("Notifications") {
                NavigationLink {
                    PermissionsView()
                } label: {
                    HStack {
                        Text("Push Notifications")
                        Spacer()
                        if permissionsManager.permissionStatuses[.notifications] == .granted {
                            Text("Granted")
                                .foregroundColor(.green)
                        } else if permissionsManager.permissionStatuses[.notifications] == .denied {
                            Text("Denied")
                                .foregroundColor(.red)
                        } else {
                            Text("Not Set")
                        }
                    }
                }
                
                Toggle("Friend Requests", isOn: .constant(true))
                    .tint(.accentColor)
                
                Toggle("Now Playing Updates", isOn: .constant(true))
                    .tint(.accentColor)
            }
            
            // Privacy
            Section("Privacy") {
                Toggle("Share Listening Activity", isOn: .constant(true))
                    .tint(.accentColor)
                
                Toggle("Allow Friend Requests", isOn: .constant(true))
                    .tint(.accentColor)
            }
            
            // Account
            Section {
                Button(role: .destructive) {
                    isSigningOut = true
                    Task {
                        do {
                            // Clear any cached data
                            UserDefaults.standard.synchronize()
                            // Sign out
                            try await authManager.signOut()
                            await MainActor.run {
                                isSigningOut = false
                                dismiss() // This will dismiss the settings sheet
                            }
                        } catch {
                            print("❌ Error signing out: \(error)")
                            await MainActor.run {
                                isSigningOut = false
                                errorMessage = error.localizedDescription
                                showError = true
                            }
                        }
                    }
                } label: {
                    if isSigningOut {
                        HStack {
                            Spacer()
                            ProgressView()
                                .progressViewStyle(CircularProgressViewStyle())
                            Spacer()
                        }
                    } else {
                        Text("Sign Out")
                    }
                }
                .disabled(isSigningOut)
                
                Button(role: .destructive) {
                    showDeleteAccountAlert = true
                } label: {
                    Text("Delete Account")
                }
                .disabled(isSigningOut || isDeletingAccount)
            }
        }
        .sheet(isPresented: $showingEditProfile) {
            EditProfileView()
        }
        .alert("Delete Account", isPresented: $showDeleteAccountAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Delete", role: .destructive) {
                isDeletingAccount = true
                Task {
                    do {
                        try await authManager.deleteAccount()
                        await MainActor.run {
                            isDeletingAccount = false
                            dismiss()
                        }
                    } catch let error as AuthError {
                        await MainActor.run {
                            isDeletingAccount = false
                            if case .requiresReauthentication = error {
                                showPasswordPrompt = true
                            } else {
                                errorMessage = error.localizedDescription
                                showError = true
                            }
                        }
                    } catch {
                        await MainActor.run {
                            isDeletingAccount = false
                            errorMessage = error.localizedDescription
                            showError = true
                        }
                    }
                }
            }
        } message: {
            Text("This action cannot be undone. All your data will be permanently deleted. Are you sure you want to continue?")
        }
        .alert("Confirm Password", isPresented: $showPasswordPrompt) {
            SecureField("Password", text: $password)
            Button("Cancel", role: .cancel) {
                password = ""
            }
            Button("Delete Account", role: .destructive) {
                Task {
                    do {
                        try await authManager.reauthenticateWithPassword(password)
                        try await authManager.deleteAccount()
                        await MainActor.run {
                            dismiss()
                        }
                    } catch {
                        await MainActor.run {
                            errorMessage = error.localizedDescription
                            showError = true
                        }
                    }
                }
                password = ""
            }
        } message: {
            Text("Please enter your password to delete your account.")
        }
        .alert("Error", isPresented: $showError) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(errorMessage ?? "An unknown error occurred")
        }
        .interactiveDismissDisabled(isSigningOut)
    }
}

#Preview {
    NavigationView {
        SettingsView()
            .environmentObject(PermissionsManager())
            .environmentObject(AuthManager())
            .environmentObject(MusicManager())
    }
}

// Add displayText extension if not already present
extension PermissionStatus {
    var displayText: String {
        switch self {
        case .notDetermined: return "Not Set"
        case .granted: return "Allowed"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .limited: return "Limited"
        }
    }
} 