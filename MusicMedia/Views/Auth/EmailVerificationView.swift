import SwiftUI

struct EmailVerificationView: View {
    @EnvironmentObject var authManager: AuthManager
    @State private var showingResendAlert = false
    @State private var resendError: Error?
    @State private var isCheckingVerification = false
    
    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "envelope.circle.fill")
                .font(.system(size: 60))
                .foregroundColor(.blue)
            
            Text("Verify Your Email")
                .font(.title2)
                .fontWeight(.bold)
            
            Text("Check your inbox and verify your email address to continue. If you haven't received an email, tap Resend Verification Email.")
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
                .padding(.horizontal)
            
            if isCheckingVerification {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle())
            } else {
                Button(action: checkVerification) {
                    Text("I've Verified My Email")
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color.blue)
                        .foregroundColor(.white)
                        .cornerRadius(10)
                }
                
                Button(action: resendVerificationEmail) {
                    Text("Resend Verification Email")
                        .foregroundColor(.blue)
                }
            }
            
            Button(action: signOut) {
                Text("Sign Out")
                    .foregroundColor(.red)
            }
            .padding(.top)
        }
        .padding()
        .alert("Verification Email", isPresented: $showingResendAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            if let error = resendError {
                Text("Error: \(error.localizedDescription)")
            } else {
                Text("Verification email has been sent. Please check your inbox.")
            }
        }
    }
    
    private func checkVerification() {
        isCheckingVerification = true
        Task {
            do {
                try await authManager.reloadUser()
                if authManager.isEmailVerified() {
                    // Email is verified, the AuthManager's state will update automatically
                } else {
                    resendError = AuthError.emailNotVerified
                    showingResendAlert = true
                }
            } catch {
                resendError = error
                showingResendAlert = true
            }
            isCheckingVerification = false
        }
    }
    
    private func resendVerificationEmail() {
        Task {
            do {
                try await authManager.resendVerificationEmail()
                resendError = nil
            } catch {
                resendError = error
            }
            showingResendAlert = true
        }
    }
    
    private func signOut() {
        Task {
            try? await authManager.signOut()
        }
    }
} 