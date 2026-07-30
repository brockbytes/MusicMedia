import Foundation
import FirebaseAuth
import FirebaseFirestore
import Combine
import FirebaseStorage
import AuthenticationServices
import GoogleSignIn
import CryptoKit
import UIKit
import ObjectiveC

@MainActor
class AuthManager: ObservableObject {
    @Published var currentUser: User?
    @Published var isAuthenticated = false
    @Published var isInitialized = false
    @Published var authError: AuthError?
    @Published var needsEmailVerification = false
    
    private let auth = Auth.auth()
    private let db = Firestore.firestore()
    private var cancellables = Set<AnyCancellable>()
    private var handle: AuthStateDidChangeListenerHandle?
    private var isSigningUp = false
    
    init() {
        // Start listening for auth state changes
        auth.addStateDidChangeListener { [weak self] _, user in
            guard let self = self else { return }
            guard !self.isSigningUp else { return }
            if let user = user {
                Task {
                    do {
                        try await self.fetchUserData(userId: user.uid)
                    } catch {
                        print("Error fetching user data: \(error)")
                    }
                }
            } else {
                self.currentUser = nil
                self.isAuthenticated = false
            }
        }
        
        // Initialize with current auth state
        self.isAuthenticated = auth.currentUser != nil
        
        if let currentUser = auth.currentUser {
            self.needsEmailVerification = !currentUser.isEmailVerified
            // Fetch user data immediately
            Task {
                do {
                    try await fetchUserData(userId: currentUser.uid)
                } catch {
                    print("Error fetching initial user data: \(error)")
                    self.isAuthenticated = false
                }
            }
        }
        
        setupAuthStateListener()
        setupSessionRestorationListener()
    }
    
    deinit {
        if let handle = handle {
            Auth.auth().removeStateDidChangeListener(handle)
        }
        NotificationCenter.default.removeObserver(self)
    }
    
    private func setupAuthStateListener() {
        handle = Auth.auth().addStateDidChangeListener { [weak self] (auth, firebaseUser) in
            guard let self = self, !self.isSigningUp else { return }
            if let firebaseUser = firebaseUser {
                print("🔐 Auth state changed - User signed in with ID: \(firebaseUser.uid)")
                Task { @MainActor in
                    do {
                        self.isAuthenticated = false
                        try await self.fetchUserData(userId: firebaseUser.uid)
                        
                        if self.currentUser != nil {
                            print("✅ Successfully loaded user data after auth state change")
                            self.isAuthenticated = true
                        } else {
                            print("❌ Failed to load user data after auth state change")
                            self.currentUser = nil
                            self.isAuthenticated = false
                        }
                    } catch {
                        print("❌ Error fetching user data after auth state change: \(error)")
                        self.currentUser = nil
                        self.isAuthenticated = false
                    }
                }
            } else {
                print("🔐 Auth state changed - User signed out")
                currentUser = nil
                isAuthenticated = false
            }
        }
    }
    
    private func setupSessionRestorationListener() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSessionRestoration(_:)),
            name: NSNotification.Name("UserSessionRestored"),
            object: nil
        )
    }
    
    @objc private func handleSessionRestoration(_ notification: Notification) {
        guard let userId = notification.userInfo?["userId"] as? String else {
            print("❌ Session restoration failed - No user ID provided")
            return
        }
        
        print("🔄 Attempting to restore session for user: \(userId)")
        
        Task {
            do {
                // Set authenticated to false while we restore the session
                await MainActor.run {
                    self.isAuthenticated = false
                }
                
                // Verify the Firebase user is still valid
                guard let firebaseUser = Auth.auth().currentUser,
                      firebaseUser.uid == userId else {
                    print("❌ Session restoration failed - Firebase user is invalid")
                    await MainActor.run {
                        self.currentUser = nil
                        self.isAuthenticated = false
                    }
                    return
                }
                
                try await fetchUserData(userId: userId)
                
                // Verify user data was loaded
                if currentUser != nil {
                    print("✅ Successfully restored session")
                    await MainActor.run {
                        self.isAuthenticated = true
                    }
                } else {
                    print("❌ Session restoration failed - Could not load user data")
                    await MainActor.run {
                        self.currentUser = nil
                        self.isAuthenticated = false
                    }
                }
            } catch {
                print("❌ Error restoring session: \(error)")
                await MainActor.run {
                    self.currentUser = nil
                    self.isAuthenticated = false
                }
            }
        }
    }
    
    func signUp(email: String, password: String, username: String, displayName: String) async throws {
        isSigningUp = true
        defer { isSigningUp = false }

        do {
            // Create Firebase Auth user first so Firestore rules allow the username query
            let authResult: AuthDataResult
            do {
                authResult = try await auth.createUser(withEmail: email, password: password)
            } catch let error as NSError {
                switch error.code {
                case AuthErrorCode.emailAlreadyInUse.rawValue:
                    throw AuthError.emailAlreadyInUse
                case AuthErrorCode.invalidEmail.rawValue:
                    throw AuthError.invalidEmail
                case AuthErrorCode.weakPassword.rawValue:
                    throw AuthError.weakPassword
                default:
                    throw AuthError.unknown(message: error.localizedDescription)
                }
            }

            let userId = authResult.user.uid

            do {
                let snapshot = try await db.collection("users")
                    .whereField("username", isEqualTo: username)
                    .getDocuments()

                guard snapshot.documents.isEmpty else {
                    try await authResult.user.delete()
                    throw AuthError.usernameAlreadyExists
                }

                try await authResult.user.sendEmailVerification()
                needsEmailVerification = true

                let user = User(username: username, email: email, displayName: displayName)
                try await db.collection("users").document(userId).setData(from: user)

                try await fetchUserData(userId: userId)
                isAuthenticated = true
            } catch {
                if auth.currentUser?.uid == userId {
                    try? await authResult.user.delete()
                }
                throw error
            }
        } catch let error as AuthError {
            authError = error
            throw error
        } catch {
            let authError = AuthError.unknown(message: error.localizedDescription)
            self.authError = authError
            throw authError
        }
    }
    
    func signIn(email: String, password: String) async throws {
        do {
            let result = try await auth.signIn(withEmail: email, password: password)
            needsEmailVerification = !result.user.isEmailVerified
            
            // Ensure user data is fetched before marking as authenticated
            try await fetchUserData(userId: result.user.uid)
            
            // Double check that the user data was properly loaded
            guard currentUser != nil else {
                throw AuthError.userDataNotFound
            }
            
            print("✅ Successfully signed in and loaded user data")
            print("👤 Current user state:")
            print("👤 - User ID: \(result.user.uid)")
            print("👤 - Display Name: \(currentUser?.displayName ?? "nil")")
            print("👤 - Username: \(currentUser?.username ?? "nil")")
            print("👤 - Email Verified: \(!needsEmailVerification)")
            
            isAuthenticated = true
        } catch let error as NSError {
            switch error.code {
            case AuthErrorCode.userNotFound.rawValue:
                throw AuthError.userNotFound
            case AuthErrorCode.wrongPassword.rawValue:
                throw AuthError.wrongPassword
            case AuthErrorCode.invalidEmail.rawValue:
                throw AuthError.invalidEmail
            default:
                throw AuthError.unknown(message: error.localizedDescription)
            }
        } catch let error as AuthError {
            throw error
        } catch {
            throw AuthError.unknown(message: error.localizedDescription)
        }
    }
    
    func signOut() async throws {
        do {
            // Clear user data first
            currentUser = nil
            isAuthenticated = false
            UserDefaults.standard.removeObject(forKey: "lastSignedInUser")
            
            // Sign out from Firebase
            try auth.signOut()
            
            print("👋 User signed out successfully")
        } catch let error as AuthError {
            authError = error
            throw error
        } catch {
            let authError = AuthError.unknown(message: error.localizedDescription)
            self.authError = authError
            throw authError
        }
    }
    
    private func fetchUserData(userId: String) async throws {
        print("👤 Fetching user data for userId: \(userId)")
        do {
            let documentSnapshot = try await db.collection("users").document(userId).getDocument()
            guard let data = documentSnapshot.data() else {
                print("❌ No user data found for userId: \(userId)")
                throw AuthError.userDataNotFound
            }
            print("👤 Successfully retrieved user data from Firestore")
            print("👤 Raw user data: \(data)")
            
            let decoder = Firestore.Decoder()
            var user = try decoder.decode(User.self, from: data)
            // Explicitly set the document ID since @DocumentID might not be working correctly
            user.id = userId
            currentUser = user
            
            print("👤 Successfully decoded user data:")
            print("👤 - User ID: \(currentUser?.id ?? "nil")")
            print("👤 - Display Name: \(currentUser?.displayName ?? "nil")")
            print("👤 - Username: \(currentUser?.username ?? "nil")")
            print("👤 - Profile Image URL: \(currentUser?.profileImageUrl ?? "nil")")
        } catch {
            print("❌ Error fetching user data: \(error)")
            throw error
        }
    }
    
    // MARK: - Profile Management
    
    func updateUserData(displayName: String, username: String, bio: String?, profileImageUrl: String?) async throws {
        guard let userId = auth.currentUser?.uid else {
            throw AuthError.userDataNotFound
        }
        
        // Check if the new username is available (if it's different from current)
        if let currentUser = currentUser, username != currentUser.username {
            let snapshot = try await db.collection("users")
                .whereField("username", isEqualTo: username)
                .getDocuments()
            
            guard snapshot.documents.isEmpty else {
                throw AuthError.usernameAlreadyExists
            }
        }
        
        // Update the user document
        var updateData: [String: Any] = [
            "displayName": displayName,
            "username": username
        ]
        
        if let bio = bio {
            updateData["bio"] = bio
        }
        
        if let profileImageUrl = profileImageUrl {
            updateData["profileImageUrl"] = profileImageUrl
        }
        
        try await db.collection("users").document(userId).updateData(updateData)
        
        // Fetch updated user data
        try await fetchUserData(userId: userId)
    }
    
    func updateUserProfile(fields: [String: Any]) async throws {
        guard let userId = Auth.auth().currentUser?.uid else {
            print("❌ No authenticated user found when trying to update profile")
            throw NSError(domain: "AuthManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "No authenticated user"])
        }
        
        print("👤 Updating user profile for userId: \(userId)")
        print("👤 Fields to update: \(fields)")
        
        do {
            try await db.collection("users").document(userId).updateData(fields)
            print("👤 Successfully updated user profile in Firestore")
            
            // Fetch the updated user data
            try await fetchUserData(userId: userId)
            print("👤 Profile update complete. Current user state:")
            print("👤 - Display Name: \(currentUser?.displayName ?? "nil")")
            print("👤 - Username: \(currentUser?.username ?? "nil")")
            print("👤 - Profile Image URL: \(currentUser?.profileImageUrl ?? "nil")")
        } catch {
            print("❌ Error updating user profile: \(error)")
            throw error
        }
    }
    
    // MARK: - Friend Management
    
    func searchUsers(matching query: String) async throws -> [User] {
        guard !query.isEmpty else { return [] }
        
        let usersRef = db.collection("users")
        let querySnapshot = try await usersRef
            .whereField("username", isGreaterThanOrEqualTo: query)
            .whereField("username", isLessThan: query + "\u{f8ff}")
            .limit(to: 20)
            .getDocuments()
        
        return try querySnapshot.documents.compactMap { document in
            var user = try Firestore.Decoder().decode(User.self, from: document.data())
            user.id = document.documentID
            print("🔍 Search result: \(user.username), profileImageUrl: \(user.profileImageUrl ?? "nil")")
            return user
        }
    }
    
    func fetchUserProfile(userId: String) async throws -> User {
        let documentSnapshot = try await db.collection("users").document(userId).getDocument()
        guard let data = documentSnapshot.data() else {
            throw AuthError.userDataNotFound
        }
        var user = try Firestore.Decoder().decode(User.self, from: data)
        user.id = userId
        return user
    }
    
    func fetchUserProfile(username: String) async throws -> User {
        let snapshot = try await db.collection("users")
            .whereField("username", isEqualTo: username)
            .limit(to: 1)
            .getDocuments()
        
        guard let document = snapshot.documents.first else {
            throw AuthError.userDataNotFound
        }
        
        var user = try document.data(as: User.self)
        user.id = document.documentID
        return user
    }
    
    func hasSentFriendRequest(to userId: String) async throws -> Bool {
        guard let currentUserId = auth.currentUser?.uid else { return false }
        
        let snapshot = try await db.collection("friendRequests")
            .whereField("fromUserId", isEqualTo: currentUserId)
            .whereField("toUserId", isEqualTo: userId)
            .whereField("status", isEqualTo: "pending")
            .limit(to: 1)
            .getDocuments()
        
        return !snapshot.documents.isEmpty
    }
    
    func fetchOutgoingPendingRequestUserIds() async throws -> Set<String> {
        guard let currentUserId = auth.currentUser?.uid else { return [] }
        
        let snapshot = try await db.collection("friendRequests")
            .whereField("fromUserId", isEqualTo: currentUserId)
            .whereField("status", isEqualTo: "pending")
            .getDocuments()
        
        return Set(snapshot.documents.compactMap { $0.data()["toUserId"] as? String })
    }
    
    func isFriend(_ user: User) -> Bool {
        guard let userId = user.id,
              let currentUserId = currentUser?.id else { return false }
        let iFollowThem = currentUser?.following.contains(userId) == true
        let theyFollowMe = user.followers.contains(currentUserId)
        return iFollowThem || theyFollowMe
    }
    
    func fetchIncomingFriendRequests() async throws -> [FriendRequest] {
        guard let currentUserId = auth.currentUser?.uid else { return [] }
        
        let snapshot = try await db.collection("friendRequests")
            .whereField("toUserId", isEqualTo: currentUserId)
            .whereField("status", isEqualTo: "pending")
            .getDocuments()
        
        var requests: [FriendRequest] = []
        for document in snapshot.documents {
            guard let fromUserId = document.data()["fromUserId"] as? String,
                  let fromUser = try? await fetchUserProfile(userId: fromUserId) else { continue }
            
            let timestamp = (document.data()["timestamp"] as? Timestamp)?.dateValue() ?? Date()
            requests.append(FriendRequest(id: document.documentID, fromUser: fromUser, timestamp: timestamp))
        }
        
        return requests.sorted { $0.timestamp > $1.timestamp }
    }
    
    func fetchFriends() async throws -> [User] {
        guard let currentUserId = currentUser?.id ?? auth.currentUser?.uid else { return [] }
        
        var friendIds = Set(currentUser?.following ?? [])
        
        let sentAccepted = try await db.collection("friendRequests")
            .whereField("fromUserId", isEqualTo: currentUserId)
            .whereField("status", isEqualTo: "accepted")
            .getDocuments()
        for document in sentAccepted.documents {
            if let toUserId = document.data()["toUserId"] as? String {
                friendIds.insert(toUserId)
            }
        }
        
        let receivedAccepted = try await db.collection("friendRequests")
            .whereField("toUserId", isEqualTo: currentUserId)
            .whereField("status", isEqualTo: "accepted")
            .getDocuments()
        for document in receivedAccepted.documents {
            if let fromUserId = document.data()["fromUserId"] as? String {
                friendIds.insert(fromUserId)
            }
        }
        
        var friends: [User] = []
        for friendId in friendIds {
            guard let friend = try? await fetchUserProfile(userId: friendId),
                  friend.id != currentUserId else { continue }
            friends.append(friend)
        }
        
        return friends.sorted { $0.username.localizedCaseInsensitiveCompare($1.username) == .orderedAscending }
    }
    
    func sendFriendRequest(to user: User) async throws {
        guard let currentUserId = auth.currentUser?.uid,
              let targetUserId = user.id else {
            throw AuthError.userDataNotFound
        }
        
        if try await hasSentFriendRequest(to: targetUserId) {
            return
        }
        
        // Create friend request document
        let requestData: [String: Any] = [
            "fromUserId": currentUserId,
            "toUserId": targetUserId,
            "status": "pending",
            "timestamp": Timestamp()
        ]
        
        try await db.collection("friendRequests").addDocument(data: requestData)
    }
    
    func acceptFriendRequest(from userId: String) async throws {
        guard let currentUserId = auth.currentUser?.uid else {
            throw AuthError.userDataNotFound
        }
        
        // Update friend request status
        let requestSnapshot = try await db.collection("friendRequests")
            .whereField("fromUserId", isEqualTo: userId)
            .whereField("toUserId", isEqualTo: currentUserId)
            .whereField("status", isEqualTo: "pending")
            .getDocuments()
        
        guard let requestDoc = requestSnapshot.documents.first else {
            throw AuthError.unknown(message: "Friend request not found")
        }
        
        // Update request status
        try await requestDoc.reference.updateData(["status": "accepted"])
        
        // Add users to each other's friends lists
        let batch = db.batch()
        let currentUserRef = db.collection("users").document(currentUserId)
        let otherUserRef = db.collection("users").document(userId)
        
        batch.updateData([
            "following": FieldValue.arrayUnion([userId])
        ], forDocument: currentUserRef)
        
        batch.updateData([
            "followers": FieldValue.arrayUnion([currentUserId])
        ], forDocument: otherUserRef)
        
        try await batch.commit()
        
        if let currentUserId = auth.currentUser?.uid {
            try await fetchUserData(userId: currentUserId)
        }
    }
    
    func rejectFriendRequest(from userId: String) async throws {
        guard let currentUserId = auth.currentUser?.uid else {
            throw AuthError.userDataNotFound
        }
        
        let requestSnapshot = try await db.collection("friendRequests")
            .whereField("fromUserId", isEqualTo: userId)
            .whereField("toUserId", isEqualTo: currentUserId)
            .whereField("status", isEqualTo: "pending")
            .getDocuments()
        
        guard let requestDoc = requestSnapshot.documents.first else {
            throw AuthError.unknown(message: "Friend request not found")
        }
        
        try await requestDoc.reference.updateData(["status": "rejected"])
    }
    
    func removeFriend(_ userId: String) async throws {
        guard let currentUserId = auth.currentUser?.uid else {
            throw AuthError.userDataNotFound
        }
        
        let batch = db.batch()
        let currentUserRef = db.collection("users").document(currentUserId)
        let otherUserRef = db.collection("users").document(userId)
        
        batch.updateData([
            "following": FieldValue.arrayRemove([userId])
        ], forDocument: currentUserRef)
        
        batch.updateData([
            "followers": FieldValue.arrayRemove([currentUserId])
        ], forDocument: otherUserRef)
        
        try await batch.commit()
    }
    
    func refreshUserData(userId: String) async throws {
        try await fetchUserData(userId: userId)
    }
    
    // MARK: - Email Verification
    
    func isEmailVerified() -> Bool {
        return auth.currentUser?.isEmailVerified ?? false
    }
    
    func resendVerificationEmail() async throws {
        guard let user = auth.currentUser else {
            throw AuthError.userDataNotFound
        }
        try await user.sendEmailVerification()
    }
    
    func reloadUser() async throws {
        guard let user = auth.currentUser else {
            throw AuthError.userDataNotFound
        }
        try await user.reload()
        needsEmailVerification = !user.isEmailVerified
    }
    
    // MARK: - Password Reset
    
    func sendPasswordReset(email: String) async throws {
        try await auth.sendPasswordReset(withEmail: email)
    }
    
    // MARK: - Account Management
    
    func deleteAccount() async throws {
        print("🗑️ Starting account deletion process")
        
        guard let user = auth.currentUser else {
            print("❌ No authenticated user found")
            throw AuthError.userNotFound
        }
        
        // First, reauthenticate the user
        print("🔐 Reauthenticating user before deletion")
        do {
            // Try to reauthenticate with the current provider
            if let provider = user.providerData.first?.providerID {
                print("🔐 Using provider: \(provider)")
                switch provider {
                case "google.com":
                    // For Google, we need to get a fresh ID token
                    guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
                          let window = windowScene.windows.first else {
                        throw AuthError.unknown(message: "Could not access window scene")
                    }
                    let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: window.rootViewController!)
                    guard let idToken = result.user.idToken?.tokenString else {
                        throw AuthError.invalidCredential
                    }
                    let credential = GoogleAuthProvider.credential(
                        withIDToken: idToken,
                        accessToken: result.user.accessToken.tokenString
                    )
                    try await user.reauthenticate(with: credential)
                case "apple.com":
                    // For Apple, we need to get a fresh credential
                    let nonce = randomNonceString()
                    let appleIDProvider = ASAuthorizationAppleIDProvider()
                    let request = appleIDProvider.createRequest()
                    request.requestedScopes = [.fullName, .email]
                    request.nonce = sha256(nonce)
                    
                    let result = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ASAuthorization, Error>) in
                        let controller = ASAuthorizationController(authorizationRequests: [request])
                        let delegate = AppleSignInDelegate(
                            completion: { authorization in
                                continuation.resume(returning: authorization)
                            },
                            failureHandler: { error in
                                continuation.resume(throwing: error)
                            }
                        )
                        // Store delegate as associated object to prevent it from being deallocated
                        objc_setAssociatedObject(controller, "delegate", delegate, .OBJC_ASSOCIATION_RETAIN)
                        
                        controller.delegate = delegate
                        controller.performRequests()
                    }
                    
                    guard let appleIDCredential = result.credential as? ASAuthorizationAppleIDCredential,
                          let identityToken = appleIDCredential.identityToken,
                          let idTokenString = String(data: identityToken, encoding: .utf8) else {
                        throw AuthError.invalidCredential
                    }
                    
                    let credential = OAuthProvider.credential(
                        withProviderID: "apple.com",
                        idToken: idTokenString,
                        rawNonce: nonce
                    )
                    try await user.reauthenticate(with: credential)
                case "password":
                    // For password auth, we need to prompt the user for their password
                    throw AuthError.requiresReauthentication(message: "Please enter your password to delete your account")
                default:
                    print("❌ Unsupported provider: \(provider)")
                    throw AuthError.unsupportedProvider
                }
            }
        } catch {
            print("❌ Reauthentication failed: \(error)")
            throw AuthError.reauthenticationFailed
        }
        
        // Now proceed with account deletion
        let userId = user.uid
        guard let currentUser = self.currentUser else {
            print("❌ User data not found")
            throw AuthError.userDataNotFound
        }
        
        print("🗑️ Deleting account for user: \(userId)")
        
        // 1. Delete user's profile image from Storage if it exists
        if let profileImageUrl = currentUser.profileImageUrl {
            print("🗑️ Attempting to delete profile image for user: \(userId)")
            let storage = Storage.storage()
            let storageRef = storage.reference()
            
            // Extract the path from the full URL
            if let url = URL(string: profileImageUrl) {
                let path = url.path
                let profileImageRef = storageRef.child(path)
                do {
                    try await profileImageRef.delete()
                    print("✅ Successfully deleted profile image at path: \(path)")
                } catch {
                    print("⚠️ Failed to delete profile image: \(error)")
                    // Continue with account deletion even if image deletion fails
                }
            } else {
                print("⚠️ Invalid profile image URL format")
            }
        }
        
        // 2. Remove user from other users' followers/following lists
        let batch = db.batch()
        
        // Remove user from followers' following lists
        for followerId in currentUser.followers {
            let followerRef = db.collection("users").document(followerId)
            batch.updateData([
                "following": FieldValue.arrayRemove([userId])
            ], forDocument: followerRef)
        }
        
        // Remove user from following users' followers lists
        for followingId in currentUser.following {
            let followingRef = db.collection("users").document(followingId)
            batch.updateData([
                "followers": FieldValue.arrayRemove([userId])
            ], forDocument: followingRef)
        }
        
        // 3. Delete user document from Firestore
        let userRef = db.collection("users").document(userId)
        batch.deleteDocument(userRef)
        
        // Commit the batch
        do {
            try await batch.commit()
            print("✅ Successfully deleted user data from Firestore")
        } catch {
            print("❌ Failed to delete user data: \(error)")
            throw AuthError.deleteFailed
        }
        
        // 4. Delete Firebase Auth user
        do {
            try await user.delete()
            print("✅ Successfully deleted Firebase Auth user")
        } catch {
            print("❌ Failed to delete Firebase Auth user: \(error)")
            throw AuthError.deleteFailed
        }
        
        // 5. Clear local state
        self.currentUser = nil
        self.isAuthenticated = false
        print("✅ Account deletion completed successfully")
    }
    
    // MARK: - Helper Functions for Authentication
    
    private func randomNonceString(length: Int = 32) -> String {
        precondition(length > 0)
        let charset: [Character] =
        Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var result = ""
        var remainingLength = length
        
        while remainingLength > 0 {
            let randoms: [UInt8] = (0 ..< 16).map { _ in
                var random: UInt8 = 0
                let errorCode = SecRandomCopyBytes(kSecRandomDefault, 1, &random)
                if errorCode != errSecSuccess {
                    fatalError("Unable to generate nonce. SecRandomCopyBytes failed with OSStatus \(errorCode)")
                }
                return random
            }
            
            randoms.forEach { random in
                if remainingLength == 0 {
                    return
                }
                
                if random < charset.count {
                    result.append(charset[Int(random)])
                    remainingLength -= 1
                }
            }
        }
        
        return result
    }
    
    private func sha256(_ input: String) -> String {
        let inputData = Data(input.utf8)
        let hashedData = SHA256.hash(data: inputData)
        let hashString = hashedData.compactMap {
            String(format: "%02x", $0)
        }.joined()
        
        return hashString
    }
    
    // Add this new method after the deleteAccount function
    func reauthenticateWithPassword(_ password: String) async throws {
        guard let user = Auth.auth().currentUser,
              let email = user.email else {
            throw AuthError.userNotFound
        }
        
        let credential = EmailAuthProvider.credential(withEmail: email, password: password)
        try await user.reauthenticate(with: credential)
    }
    
    func initialize() async {
        // Check if there's a persisted user
        if let user = auth.currentUser {
            do {
                try await fetchUserData(userId: user.uid)
            } catch {
                print("Error initializing user data: \(error)")
            }
        }
        isInitialized = true
    }
}

enum AuthError: LocalizedError {
    case usernameAlreadyExists
    case userDataNotFound
    case emailNotVerified
    case emailAlreadyInUse
    case invalidEmail
    case unknown(message: String)
    case userNotFound
    case reauthenticationFailed
    case unsupportedProvider
    case deleteFailed
    case invalidCredential
    case requiresReauthentication(message: String)
    case weakPassword
    case wrongPassword
    
    var errorDescription: String? {
        switch self {
        case .usernameAlreadyExists:
            return "This username is already taken. Please choose another one."
        case .userDataNotFound:
            return "User data not found"
        case .emailNotVerified:
            return "Please verify your email address"
        case .emailAlreadyInUse:
            return "This email is already registered. Please use a different email or try signing in."
        case .invalidEmail:
            return "Please enter a valid email address"
        case .unknown(let message):
            return message
        case .userNotFound:
            return "User not found"
        case .reauthenticationFailed:
            return "Reauthentication failed"
        case .unsupportedProvider:
            return "Unsupported provider"
        case .deleteFailed:
            return "Account deletion failed"
        case .invalidCredential:
            return "Invalid credential"
        case .requiresReauthentication(let message):
            return message
        case .weakPassword:
            return "The password is too weak. Please choose a stronger password."
        case .wrongPassword:
            return "The password is incorrect. Please try again."
        }
    }
}

// Replace the ASAuthorizationControllerDelegate class at the bottom with:
private class AppleSignInDelegate: NSObject, ASAuthorizationControllerDelegate {
    private let completion: (ASAuthorization) -> Void
    private let failureHandler: (Error) -> Void
    
    init(completion: @escaping (ASAuthorization) -> Void, failureHandler: @escaping (Error) -> Void) {
        self.completion = completion
        self.failureHandler = failureHandler
        super.init()
    }
    
    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        completion(authorization)
    }
    
    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        failureHandler(error)
    }
} 
