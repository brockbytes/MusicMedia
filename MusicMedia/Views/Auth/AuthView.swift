import SwiftUI
import AuthenticationServices
import GoogleSignInSwift

struct AuthView: View {
    @EnvironmentObject var authManager: AuthManager
    @State private var isShowingLogin = true
    @State private var email = ""
    @State private var password = ""
    @State private var username = ""
    @State private var isSubmittingSignUp = false
    @State private var signOutError: String?

    private var showsSignIn: Bool {
        isShowingLogin && !authManager.needsEmailSignUpCompletion
    }
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    // Logo and App Name
                    VStack(spacing: 12) {
                        Image(systemName: "music.note.list")
                            .font(.system(size: 60))
                            .foregroundColor(.accentColor)
                        
                        Text("MusicMedia")
                            .font(.largeTitle)
                            .fontWeight(.bold)
                    }
                    .padding(.top, 40)
                    
                    if showsSignIn {
                        SocialSignInButtons()
                    }
                    
                    // Auth Form
                    if showsSignIn {
                        LoginView(email: $email, password: $password)
                    } else {
                        if authManager.needsEmailSignUpCompletion {
                            Text("Your login already exists. Choose a username and confirm your credentials to finish creating your profile.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        SignUpView(
                            email: $email,
                            password: $password,
                            username: $username,
                            isLoading: $isSubmittingSignUp
                        )
                    }

                    if authManager.needsEmailSignUpCompletion {
                        Button("Use a different account") {
                            Task {
                                do {
                                    try await authManager.signOut()
                                    isShowingLogin = true
                                    password = ""
                                } catch {
                                    signOutError = error.localizedDescription
                                }
                            }
                        }
                    } else {
                        Button(action: { isShowingLogin.toggle() }) {
                            Text(isShowingLogin ? "New user? Create an account" : "Already have an account? Sign in")
                                .foregroundColor(.accentColor)
                        }
                        .padding(.vertical, 8)
                    }
                    if let signOutError {
                        Text(signOutError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                .padding()
                .disabled(isSubmittingSignUp)
            }
            .navigationBarHidden(true)
            .onAppear {
                if authManager.needsEmailSignUpCompletion {
                    email = authManager.currentUser?.email ?? email
                }
            }
            .onChange(of: authManager.needsEmailSignUpCompletion) { _, needsCompletion in
                if needsCompletion {
                    email = authManager.currentUser?.email ?? email
                }
            }
        }
    }
}

struct LoginView: View {
    @EnvironmentObject var authManager: AuthManager
    @Binding var email: String
    @Binding var password: String
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showingPasswordReset = false
    
    var body: some View {
        VStack(spacing: 20) {
            TextField("Email", text: $email)
                .textFieldStyle(.roundedBorder)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
                .keyboardType(.emailAddress)
            
            SecureField("Password", text: $password)
                .textFieldStyle(.roundedBorder)
                .textContentType(.password)
            
            if let error = errorMessage {
                Text(error)
                    .foregroundColor(.red)
                    .font(.caption)
            }
            
            Button(action: login) {
                if isLoading {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle())
                } else {
                    Text("Sign In")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(isLoading || !isValidInput)
            
            Button("Forgot Password?") {
                showingPasswordReset = true
            }
            .font(.body)
            .foregroundColor(.accentColor)
        }
        .sheet(isPresented: $showingPasswordReset) {
            PasswordResetView(isPresented: $showingPasswordReset, email: email)
        }
    }
    
    private var isValidInput: Bool {
        !email.isEmpty && !password.isEmpty
    }
    
    private func login() {
        isLoading = true
        errorMessage = nil
        
        Task {
            defer { isLoading = false }
            do {
                try await authManager.signIn(email: email, password: password)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

struct SignUpView: View {
    @EnvironmentObject var authManager: AuthManager
    @Binding var email: String
    @Binding var password: String
    @Binding var username: String
    @Binding var isLoading: Bool
    @State private var confirmPassword = ""
    @State private var errorMessage: String?
    
    // Password requirements
    private let minPasswordLength = 8
    private let requiresUppercase = true
    private let requiresLowercase = true
    private let requiresNumber = true
    private let requiresSpecialCharacter = true
    
    // Validation computed properties
    private var isValidEmail: Bool {
        let emailRegex = "[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,64}"
        let emailPredicate = NSPredicate(format:"SELF MATCHES %@", emailRegex)
        return emailPredicate.evaluate(with: email.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    
    private var isValidPassword: Bool {
        let hasMinLength = password.count >= minPasswordLength
        let hasUppercase = requiresUppercase ? password.contains(where: { $0.isUppercase }) : true
        let hasLowercase = requiresLowercase ? password.contains(where: { $0.isLowercase }) : true
        let hasNumber = requiresNumber ? password.contains(where: { $0.isNumber }) : true
        let hasSpecialChar = requiresSpecialCharacter ? password.contains(where: { !$0.isLetter && !$0.isNumber }) : true
        
        return hasMinLength && hasUppercase && hasLowercase && hasNumber && hasSpecialChar
    }
    
    private var passwordRequirementsMessage: String {
        var requirements: [String] = []
        
        if password.count < minPasswordLength {
            requirements.append("At least \(minPasswordLength) characters")
        }
        if requiresUppercase && !password.contains(where: { $0.isUppercase }) {
            requirements.append("One uppercase letter")
        }
        if requiresLowercase && !password.contains(where: { $0.isLowercase }) {
            requirements.append("One lowercase letter")
        }
        if requiresNumber && !password.contains(where: { $0.isNumber }) {
            requirements.append("One number")
        }
        if requiresSpecialCharacter && !password.contains(where: { !$0.isLetter && !$0.isNumber }) {
            requirements.append("One special character")
        }
        
        return requirements.isEmpty ? "Password meets all requirements" : "Password must contain: " + requirements.joined(separator: ", ")
    }
    
    private var isValidInput: Bool {
        !email.isEmpty && !password.isEmpty && password == confirmPassword &&
        isValidEmail && isValidPassword &&
        AuthManager.isValidUsername(username.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Group {
                TextField("Email", text: $email)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.emailAddress)
                    .onChange(of: email) { _, _ in
                        if errorMessage?.contains("email is already registered") ?? false {
                            errorMessage = nil
                        }
                    }
                
                if !email.isEmpty && !isValidEmail {
                    Text("Please enter a valid email address")
                        .foregroundColor(.red)
                        .font(.caption)
                }
                
                SecureField("Password", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.newPassword)
                
                if !password.isEmpty {
                    Text(passwordRequirementsMessage)
                        .foregroundColor(isValidPassword ? .green : .red)
                        .font(.caption)
                }
                
                SecureField("Confirm Password", text: $confirmPassword)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.newPassword)
                
                if !confirmPassword.isEmpty && password != confirmPassword {
                    Text("Passwords do not match")
                        .foregroundColor(.red)
                        .font(.caption)
                }

                TextField("Username", text: $username)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: username) { _, _ in
                        errorMessage = nil
                    }

                Text(AuthManager.usernameRequirementMessage)
                    .font(.caption)
                    .foregroundStyle(
                        username.isEmpty || AuthManager.isValidUsername(username.trimmingCharacters(in: .whitespacesAndNewlines))
                        ? Color.secondary : Color.red
                    )
            }
            
            if let error = errorMessage {
                Text(error)
                    .foregroundColor(.red)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            
            Button(action: signUp) {
                ZStack {
                    if isLoading {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle())
                    } else {
                        Text("Create Account")
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isLoading || !isValidInput)
        }
        .padding(.horizontal)
    }
    
    private func signUp() {
        isLoading = true
        errorMessage = nil
        
        Task {
            defer { isLoading = false }
            do {
                try await authManager.signUp(
                    email: email,
                    password: password,
                    confirmPassword: confirmPassword,
                    username: username
                )
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

struct PasswordResetView: View {
    @EnvironmentObject var authManager: AuthManager
    @Binding var isPresented: Bool
    @State var email: String
    @State private var isLoading = false
    @State private var message: String?
    @State private var isError = false
    
    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text("Reset Password")
                    .font(.title2)
                    .fontWeight(.bold)
                
                Text("Enter your email address and we'll send you a link to reset your password.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                
                TextField("Email", text: $email)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.emailAddress)
                
                if let message {
                    Text(message)
                        .foregroundStyle(isError ? .red : .green)
                        .font(.caption)
                }
                
                Button(action: sendResetEmail) {
                    if isLoading {
                        ProgressView()
                    } else {
                        Text("Send Reset Link")
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isLoading || email.isEmpty)
            }
            .padding()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        isPresented = false
                    }
                }
            }
        }
    }
    
    private func sendResetEmail() {
        isLoading = true
        message = nil
        
        Task {
            do {
                try await authManager.sendPasswordReset(email: email)
                message = "Password reset email sent. Please check your inbox."
                isError = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    isPresented = false
                }
            } catch {
                message = error.localizedDescription
                isError = true
            }
            isLoading = false
        }
    }
}

struct SocialSignInButtons: View {
    @EnvironmentObject var authManager: AuthManager
    @Environment(\.colorScheme) private var colorScheme
    @State private var errorMessage: String?
    @State private var isLoading = false
    
    var body: some View {
        VStack(spacing: 12) {
            SignInWithAppleButton(.signIn) { request in
                request.requestedScopes = [.fullName, .email]
                request.nonce = authManager.prepareAppleSignIn()
            } onCompletion: { result in
                handleAppleResult(result)
            }
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            .frame(height: 48)
            .disabled(isLoading)
            
            GoogleSignInButton(scheme: .light, style: .wide, state: isLoading ? .disabled : .normal) {
                signInWithGoogle()
            }
            .frame(height: 48)
            
            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
            
            HStack {
                Rectangle()
                    .fill(Color.secondary.opacity(0.3))
                    .frame(height: 1)
                Text("or")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Rectangle()
                    .fill(Color.secondary.opacity(0.3))
                    .frame(height: 1)
            }
        }
    }
    
    private func handleAppleResult(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let authorization):
            isLoading = true
            errorMessage = nil
            Task {
                do {
                    try await authManager.signInWithApple(authorization: authorization)
                } catch {
                    errorMessage = error.localizedDescription
                }
                isLoading = false
            }
        case .failure(let error):
            if (error as NSError).code != ASAuthorizationError.canceled.rawValue {
                errorMessage = error.localizedDescription
            }
        }
    }
    
    private func signInWithGoogle() {
        isLoading = true
        errorMessage = nil
        Task {
            do {
                try await authManager.signInWithGoogle()
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }
} 