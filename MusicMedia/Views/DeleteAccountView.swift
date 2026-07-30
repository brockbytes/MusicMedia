import SwiftUI

struct DeleteAccountView: View {
    @EnvironmentObject var authManager: AuthManager
    @State private var showingPasswordPrompt = false
    @State private var password = ""
    @State private var error: Error?
    @State private var showError = false
    @Environment(\.dismiss) var dismiss
    
    var body: some View {
        VStack(spacing: 20) {
            Text("Delete Account")
                .font(.title)
                .fontWeight(.bold)
            
            Text("This action cannot be undone. All your data will be permanently deleted.")
                .multilineTextAlignment(.center)
                .foregroundColor(.gray)
                .padding(.horizontal)
            
            Button(role: .destructive) {
                Task {
                    do {
                        try await authManager.deleteAccount()
                    } catch AuthError.requiresReauthentication {
                        showingPasswordPrompt = true
                    } catch {
                        self.error = error
                        showError = true
                    }
                }
            } label: {
                Text("Delete Account")
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.red)
                    .cornerRadius(10)
            }
            .padding(.horizontal)
        }
        .alert("Confirm Deletion", isPresented: $showingPasswordPrompt) {
            SecureField("Password", text: $password)
            Button("Cancel", role: .cancel) {
                password = ""
            }
            Button("Delete", role: .destructive) {
                Task {
                    do {
                        try await authManager.reauthenticateWithPassword(password)
                        try await authManager.deleteAccount()
                        dismiss()
                    } catch {
                        self.error = error
                        showError = true
                    }
                }
                password = ""
            }
        } message: {
            Text("Please enter your password to confirm account deletion")
        }
        .alert("Error", isPresented: $showError) {
            Button("OK") {
                error = nil
            }
        } message: {
            if let error = error {
                Text(error.localizedDescription)
            }
        }
    }
} 