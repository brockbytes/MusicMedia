import SwiftUI

struct CompleteProfileView: View {
    @EnvironmentObject var authManager: AuthManager
    @State private var username = ""
    @State private var displayName = ""
    @State private var isSaving = false
    @State private var errorMessage: String?
    
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Username", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Display Name", text: $displayName)
                } footer: {
                    Text(AuthManager.usernameRequirementMessage)
                }
                
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundColor(.red)
                    }
                }
                
                Section {
                    Button(isSaving ? "Saving..." : "Continue") {
                        saveProfile()
                    }
                    .disabled(isSaving || !AuthManager.isValidUsername(username) || displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    
                    Button("Sign Out", role: .destructive) {
                        Task { try? await authManager.signOut() }
                    }
                }
            }
            .navigationTitle("Finish Your Profile")
            .onAppear {
                if displayName.isEmpty {
                    displayName = authManager.currentUser?.displayName ?? ""
                }
            }
        }
    }
    
    private func saveProfile() {
        isSaving = true
        errorMessage = nil
        Task {
            do {
                try await authManager.completeProfileSetup(username: username, displayName: displayName)
            } catch {
                errorMessage = error.localizedDescription
            }
            isSaving = false
        }
    }
}
