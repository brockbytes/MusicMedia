import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var permissionsManager: PermissionsManager
    @EnvironmentObject var authManager: AuthManager
    @EnvironmentObject var musicManager: MusicManager
    @EnvironmentObject var listeningHistoryManager: ListeningHistoryManager
    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String?
    @State private var showError = false
    @State private var isSigningOut = false
    @State private var showDeleteAccountAlert = false
    @State private var isDeletingAccount = false
    @State private var showPasswordPrompt = false
    @State private var password = ""
    @State private var isUpdatingPrivacy = false
    
    private var listeningPrivacy: Binding<User.ListeningPrivacy> {
        Binding(
            get: { authManager.currentUser?.listeningPrivacy ?? .discoverable },
            set: { privacy in
                Task { await updateListeningPrivacy(privacy) }
            }
        )
    }
    
    var body: some View {
        NavigationStack {
            List {
                Section("Profile") {
                    NavigationLink {
                        EditProfileView()
                    } label: {
                        Text("Edit Profile")
                    }
                    
                    NavigationLink {
                        PermissionsView()
                    } label: {
                        HStack {
                            Text("Permissions")
                            Spacer()
                            if permissionNeedsAttention {
                                Text("Needs Attention")
                                    .foregroundStyle(.red)
                            }
                        }
                    }
                }
                
                Section {
                    ProfilePrivacyPicker(selection: listeningPrivacy)
                        .disabled(isUpdatingPrivacy)
                } header: {
                    Text("Profile Privacy")
                } footer: {
                    Text("This controls who can see your profile, what you're playing, and your recent plays. Private hides you from Nearby except to friends, and non-friends who search for you see your photo, username, social links, counts, and what you're playing. Discoverable also shows your bio and puts you in Nearby for everyone. Only friends see the rest.")
                }
                
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Listen threshold")
                            Spacer()
                            Text("\(Int(listeningHistoryManager.minimumListenDuration)) seconds")
                                .foregroundStyle(.secondary)
                        }
                        
                        Slider(
                            value: Binding(
                                get: { listeningHistoryManager.minimumListenDuration },
                                set: { listeningHistoryManager.updateMinimumListenDuration($0) }
                            ),
                            in: ListeningHistoryManager.minimumListenDurationRange,
                            step: 1
                        )
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Listening")
                } footer: {
                    Text("A song is saved to history and shown to Nearby and Friends after this much playback. Your own mini player and profile update immediately.")
                }
                
                Section {
                    Button(role: .destructive) {
                        isSigningOut = true
                        Task {
                            do {
                                try await authManager.signOut()
                                isSigningOut = false
                                dismiss()
                            } catch {
                                isSigningOut = false
                                errorMessage = error.localizedDescription
                                showError = true
                            }
                        }
                    } label: {
                        if isSigningOut {
                            HStack {
                                Spacer()
                                ProgressView()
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
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Delete Account", isPresented: $showDeleteAccountAlert) {
                Button("Cancel", role: .cancel) { }
                Button("Delete", role: .destructive) {
                    isDeletingAccount = true
                    Task {
                        do {
                            try await authManager.deleteAccount()
                            isDeletingAccount = false
                            dismiss()
                        } catch let error as AuthError {
                            isDeletingAccount = false
                            if case .requiresReauthentication = error {
                                showPasswordPrompt = true
                            } else {
                                errorMessage = error.localizedDescription
                                showError = true
                            }
                        } catch {
                            isDeletingAccount = false
                            errorMessage = error.localizedDescription
                            showError = true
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
                            try await authManager.deleteAccount(alreadyReauthenticated: true)
                            dismiss()
                        } catch {
                            errorMessage = error.localizedDescription
                            showError = true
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
            .task {
                permissionsManager.updateAllPermissionStatuses()
            }
        }
    }
    
    private var permissionNeedsAttention: Bool {
        PermissionType.allCases.contains { type in
            guard type != .localNetwork else { return false }
            switch permissionsManager.permissionStatuses[type] {
            case .denied, .restricted:
                return true
            default:
                return false
            }
        }
    }
    
    private func updateListeningPrivacy(_ privacy: User.ListeningPrivacy) async {
        isUpdatingPrivacy = true
        do {
            try await authManager.setListeningPrivacy(privacy)
            musicManager.nearbyManager.updateIdentity(
                userId: authManager.currentUser?.id,
                privacy: privacy
            )
        } catch {
            errorMessage = error.localizedDescription
            showError = true
        }
        isUpdatingPrivacy = false
    }
}

#Preview {
    SettingsView()
        .environmentObject(PermissionsManager())
        .environmentObject(AuthManager())
        .environmentObject(MusicManager())
        .environmentObject(ListeningHistoryManager())
}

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
