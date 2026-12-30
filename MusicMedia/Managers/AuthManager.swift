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
    @Published var needsProfileSetup = false
    @Published private(set) var needsEmailSignUpCompletion = false
    @Published private(set) var friendIds: Set<String> = []
    private var lastSyncedPublicProfile: (userId: String, card: NSDictionary)?
    private var currentAppleNonce: String?
    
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
                    } catch AuthError.userDataNotFound {
                        self.prepareMissingProfile(for: user)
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
            self.needsEmailVerification = Self.requiresEmailVerification(for: currentUser)
            // Fetch user data immediately
            Task {
                do {
                    try await fetchUserData(userId: currentUser.uid)
                } catch AuthError.userDataNotFound {
                    self.prepareMissingProfile(for: currentUser)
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
                        if self.currentUser?.id != firebaseUser.uid {
                            self.isAuthenticated = false
                        }
                        try await self.fetchUserData(userId: firebaseUser.uid)
                        
                        if self.currentUser != nil {
                            print("✅ Successfully loaded user data after auth state change")
                            self.isAuthenticated = true
                        } else {
                            print("❌ Failed to load user data after auth state change")
                            self.currentUser = nil
                            self.isAuthenticated = false
                        }
                    } catch AuthError.userDataNotFound {
                        self.prepareMissingProfile(for: firebaseUser)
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
            } catch AuthError.userDataNotFound {
                await MainActor.run {
                    if let user = self.auth.currentUser {
                        self.prepareMissingProfile(for: user)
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
    
    func signUp(email: String, password: String, confirmPassword: String, username: String) async throws {
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidUsername(username) else {
            throw AuthError.unknown(message: Self.usernameRequirementMessage)
        }
        guard email.range(of: "^[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,64}$", options: .regularExpression) != nil else {
            throw AuthError.invalidEmail
        }
        guard password == confirmPassword else {
            throw AuthError.unknown(message: "Passwords do not match")
        }
        guard password.count >= 8,
              password.contains(where: { $0.isUppercase }),
              password.contains(where: { $0.isLowercase }),
              password.contains(where: { $0.isNumber }),
              password.contains(where: { !$0.isLetter && !$0.isNumber }) else {
            throw AuthError.weakPassword
        }
        guard !isSigningUp else {
            throw AuthError.unknown(message: "Account creation is already in progress.")
        }
        isSigningUp = true
        defer { isSigningUp = false }
        authError = nil

        do {
            let firebaseUser: FirebaseAuth.User
            let isNewAccount: Bool
            if needsEmailSignUpCompletion,
               let existingUser = auth.currentUser,
               existingUser.email?.caseInsensitiveCompare(email) == .orderedSame {
                let credential = EmailAuthProvider.credential(withEmail: email, password: password)
                try await existingUser.reauthenticate(with: credential)
                firebaseUser = existingUser
                isNewAccount = false

                // A previous attempt may have committed despite losing its
                // response. Never overwrite an already-completed profile.
                let existingProfile = try await db.collection("users").document(existingUser.uid).getDocument(source: .server)
                if existingProfile.exists {
                    try await fetchUserData(userId: existingUser.uid)
                    isAuthenticated = true
                    return
                }
            } else {
                do {
                    firebaseUser = (try await auth.createUser(withEmail: email, password: password)).user
                    isNewAccount = true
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
            }

            // Display names are editable later; no separate profile gate is
            // needed for email signup.
            var profile = User(username: username, email: email, displayName: username)
            profile.id = firebaseUser.uid
            try await createEmailProfile(profile, for: firebaseUser, isNewAccount: isNewAccount)
            currentUser = profile
            needsProfileSetup = false
            needsEmailSignUpCompletion = false
            needsEmailVerification = Self.requiresEmailVerification(for: firebaseUser)
            isInitialized = true
            isAuthenticated = true

            do {
                if needsEmailVerification {
                    try await firebaseUser.sendEmailVerification()
                }
            } catch {
                print("Could not send verification email; use Resend Verification Email: \(error)")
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

    private func createEmailProfile(_ profile: User, for firebaseUser: FirebaseAuth.User, isNewAccount: Bool) async throws {
        var attemptedProfileWrite = false
        do {
            try await ensureUsernameAvailable(profile.username)
            attemptedProfileWrite = true
            // This transaction includes users/{uid}, usernames/{lowercase},
            // and users/{uid}/private/account. None are written separately.
            try await createUserProfile(profile, userId: firebaseUser.uid, email: profile.email)
        } catch {
            let profileError = error
            if attemptedProfileWrite {
                let savedProfile: DocumentSnapshot
                do {
                    savedProfile = try await db.collection("users").document(firebaseUser.uid).getDocument(source: .server)
                } catch {
                    // Auth and Firestore cannot share an atomic transaction.
                    // Do not delete the login if a commit may have succeeded.
                    prepareMissingProfile(for: firebaseUser)
                    throw AuthError.unknown(message: "Could not confirm account creation. Sign in with this email to resume signup. \(profileError.localizedDescription)")
                }
                if let data = savedProfile.data() {
                    let savedUsername = (data["usernameLower"] as? String) ?? (data["username"] as? String)?.lowercased()
                    guard savedUsername == profile.username.lowercased() else {
                        prepareMissingProfile(for: firebaseUser)
                        throw AuthError.unknown(message: "This account already has a profile. Please sign in.")
                    }
                    return
                }
            }

            if isNewAccount {
                do {
                    try await firebaseUser.delete()
                } catch {
                    prepareMissingProfile(for: firebaseUser)
                    throw AuthError.unknown(message: "\(profileError.localizedDescription) The new login could not be removed. Sign in with this email to finish signup.")
                }
                currentUser = nil
                needsProfileSetup = false
                needsEmailSignUpCompletion = false
                needsEmailVerification = false
                isAuthenticated = false
                isInitialized = true
            } else {
                // An account from an earlier incomplete signup is not ours to
                // delete. Let its owner retry the same single-page form.
                prepareMissingProfile(for: firebaseUser)
            }
            throw profileError
        }
    }

    private func prepareMissingProfile(for firebaseUser: FirebaseAuth.User) {
        guard auth.currentUser?.uid == firebaseUser.uid else { return }
        let isSocial = firebaseUser.providerData.contains {
            $0.providerID == "apple.com" || $0.providerID == "google.com"
        }
        currentUser = User(username: "", email: firebaseUser.email ?? "", displayName: firebaseUser.displayName ?? "")
        currentUser?.id = firebaseUser.uid
        needsEmailVerification = Self.requiresEmailVerification(for: firebaseUser)
        needsProfileSetup = isSocial
        needsEmailSignUpCompletion = !isSocial
        isAuthenticated = isSocial
        isInitialized = true
    }
    
    func signIn(email: String, password: String) async throws {
        do {
            let result = try await auth.signIn(withEmail: email, password: password)
            needsEmailVerification = Self.requiresEmailVerification(for: result.user)
            
            do {
                try await fetchUserData(userId: result.user.uid)
            } catch AuthError.userDataNotFound {
                prepareMissingProfile(for: result.user)
                return
            }
            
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
        } catch let error as AuthError {
            throw error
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
        } catch {
            throw AuthError.unknown(message: error.localizedDescription)
        }
    }
    
    func signOut() async throws {
        do {
            // Clear user data first
            currentUser = nil
            isAuthenticated = false
            needsProfileSetup = false
            needsEmailSignUpCompletion = false
            needsEmailVerification = false
            UserDefaults.standard.removeObject(forKey: "lastSignedInUser")
            
            // Sign out from Firebase
            try auth.signOut()
            GIDSignIn.sharedInstance.signOut()
            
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
            user.email = auth.currentUser?.email ?? user.email
            currentUser = user
            currentUser?.currentlyPlaying = await loadNowPlaying(for: user)
            needsProfileSetup = false
            needsEmailSignUpCompletion = false
            await migratePrivateAccountData(userId: userId, publicData: data)
            let card = Self.publicProfile(from: data) as NSDictionary
            if lastSyncedPublicProfile?.userId != userId || lastSyncedPublicProfile?.card != card {
                lastSyncedPublicProfile = (userId, card)
                // Creates the card for older accounts and keeps its counts current.
                Task {
                    do {
                        try await writeProfile(fields: [:], userId: userId)
                    } catch {
                        lastSyncedPublicProfile = nil
                        print("Failed to sync public profile: \(error)")
                    }
                }
            }
            
            print("👤 Successfully decoded user data:")
            print("👤 - User ID: \(currentUser?.id ?? "nil")")
            print("👤 - Display Name: \(currentUser?.displayName ?? "nil")")
            print("👤 - Username: \(currentUser?.username ?? "nil")")
            print("👤 - Profile Image URL: \(currentUser?.profileImageUrl ?? "nil")")
            await refreshFriendIds()
            if let firebaseUser = auth.currentUser {
                needsEmailVerification = Self.requiresEmailVerification(for: firebaseUser)
            }
        } catch {
            print("❌ Error fetching user data: \(error)")
            throw error
        }
    }
    
    // MARK: - Profile Management
    
    func updateUserProfile(fields: [String: Any]) async throws {
        guard let userId = Auth.auth().currentUser?.uid else {
            print("❌ No authenticated user found when trying to update profile")
            throw NSError(domain: "AuthManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "No authenticated user"])
        }
        
        print("👤 Updating user profile for userId: \(userId)")
        print("👤 Fields to update: \(fields)")
        
        do {
            try await writeProfile(fields: fields, userId: userId)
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
    
    /// Updates the full profile and its public card together, so the card never
    /// shows more than the current privacy tier allows. Empty fields just
    /// create or refresh the card.
    private func writeProfile(fields: [String: Any], userId: String) async throws {
        let userRef = db.collection("users").document(userId)
        let cardRef = publicProfileDocument(for: userId)
        
        _ = try await db.runTransaction { transaction, errorPointer in
            do {
                let snapshot = try transaction.getDocument(userRef)
                guard var profile = snapshot.data() else { throw AuthError.userDataNotFound }
                for (key, value) in fields {
                    profile[key] = value is FieldValue ? nil : value
                }
                
                let card = Self.publicProfile(from: profile)
                var updates = fields
                // Older profiles may have no tier or a retired one.
                if profile["listeningPrivacy"] as? String != card["listeningPrivacy"] as? String {
                    updates["listeningPrivacy"] = card["listeningPrivacy"]
                }
                if !updates.isEmpty {
                    transaction.updateData(updates, forDocument: userRef)
                }
                transaction.setData(card, forDocument: cardRef)
            } catch {
                errorPointer?.pointee = error as NSError
            }
            return nil
        }
    }
    
    private func publicProfileDocument(for userId: String) -> DocumentReference {
        db.collection("publicProfiles").document(userId)
    }
    
    /// The part of a profile anyone signed in can see.
    nonisolated private static func publicProfile(from profile: [String: Any]) -> [String: Any] {
        let username = profile["username"] as? String ?? ""
        let privacy = User.ListeningPrivacy(storedValue: profile["listeningPrivacy"] as? String)
        var card: [String: Any] = [
            "username": username,
            "usernameLower": username.lowercased(),
            "displayName": profile["displayName"] as? String ?? username,
            "listeningPrivacy": privacy.rawValue,
            "postsCount": (profile["posts"] as? [Any])?.count ?? 0,
            "followersCount": (profile["followers"] as? [Any])?.count ?? 0,
            "followingCount": (profile["following"] as? [Any])?.count ?? 0
        ]
        card["profileImageUrl"] = profile["profileImageUrl"] as? String
        card["socialMediaLinks"] = profile["socialMediaLinks"] as? [String: String]
        if privacy != .private_ {
            card["bio"] = profile["bio"] as? String
        }
        return card
    }
    
    func saveProfile(
        displayName: String,
        username: String,
        bio: String,
        socialMediaLinks: [String: String]
    ) async throws {
        let trimmedDisplayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBio = bio.trimmingCharacters(in: .whitespacesAndNewlines)
        
        guard !trimmedDisplayName.isEmpty else {
            throw AuthError.unknown(message: "Display name cannot be empty.")
        }
        
        let previousUsername = currentUser?.username
        let usernameChanged = previousUsername?.caseInsensitiveCompare(trimmedUsername) != .orderedSame
        if usernameChanged {
            guard Self.isValidUsername(trimmedUsername) else {
                throw AuthError.unknown(message: Self.usernameRequirementMessage)
            }
            try await ensureUsernameAvailable(trimmedUsername)
        }
        
        try await updateUserProfile(fields: [
            "displayName": trimmedDisplayName,
            "username": trimmedUsername,
            "usernameLower": trimmedUsername.lowercased(),
            "bio": trimmedBio,
            "socialMediaLinks": socialMediaLinks
        ])
        
        if let previousUsername,
           previousUsername.caseInsensitiveCompare(trimmedUsername) != .orderedSame,
           let userId = auth.currentUser?.uid {
            try await reserveUsername(trimmedUsername, userId: userId)
            try? await db.collection("usernames").document(previousUsername.lowercased()).delete()
        }
    }
    
    private func reserveUsername(_ username: String, userId: String) async throws {
        try await db.collection("usernames").document(username.lowercased()).setData([
            "uid": userId,
            "usernameLower": username.lowercased()
        ])
    }
    
    func setListeningPrivacy(_ privacy: User.ListeningPrivacy) async throws {
        var fields: [String: Any] = ["listeningPrivacy": privacy.rawValue]
        fields["currentlyPlaying"] = FieldValue.delete()
        try await updateUserProfile(fields: fields)
    }
    
    func updateCurrentlyPlaying(_ song: Song?) async {
        guard let userId = auth.currentUser?.uid else { return }

        do {
            if let song {
                try await nowPlayingDocument(for: userId).setData(song.firestorePayload)
            } else {
                try await nowPlayingDocument(for: userId).delete()
            }
            try? await db.collection("users").document(userId).updateData([
                "currentlyPlaying": FieldValue.delete()
            ])
            currentUser?.currentlyPlaying = song
        } catch {
            print("Failed to update currently playing: \(error)")
        }
    }
    
    func canViewListening(of user: User) -> Bool {
        user.canShareListening(
            withViewerId: currentUser?.id ?? auth.currentUser?.uid,
            isFriend: isFriend(user)
        )
    }
    
    static let usernameRequirementMessage = "Username must be 3-20 characters and use only letters, numbers, periods, or underscores. It cannot start or end with a period or contain consecutive periods."
    
    static func isValidUsername(_ username: String) -> Bool {
        let pattern = "^[A-Za-z0-9._]{3,20}$"
        guard username.range(of: pattern, options: .regularExpression) != nil else {
            return false
        }
        return !username.hasPrefix(".")
            && !username.hasSuffix(".")
            && !username.contains("..")
    }
    
    private func ensureUsernameAvailable(_ username: String) async throws {
        let lowered = username.lowercased()
        let reserved = try await db.collection("usernames").document(lowered).getDocument()
        if reserved.exists, reserved.data()?["uid"] as? String != auth.currentUser?.uid {
            throw AuthError.usernameAlreadyExists
        }
        
        let snapshot = try await db.collection("publicProfiles")
            .whereField("usernameLower", isEqualTo: lowered)
            .getDocuments()
        let currentUserId = auth.currentUser?.uid
        guard !snapshot.documents.contains(where: { $0.documentID != currentUserId }) else {
            throw AuthError.usernameAlreadyExists
        }
    }
    
    // MARK: - Friend Management
    
    func searchUsers(matching query: String) async throws -> [User] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        
        let lowered = trimmed.lowercased()
        async let usernameLowerSnapshot = db.collection("publicProfiles")
            .whereField("usernameLower", isGreaterThanOrEqualTo: lowered)
            .whereField("usernameLower", isLessThan: lowered + "\u{f8ff}")
            .limit(to: 20)
            .getDocuments()
        async let displayNameSnapshot = db.collection("publicProfiles")
            .whereField("displayName", isGreaterThanOrEqualTo: trimmed)
            .whereField("displayName", isLessThan: trimmed + "\u{f8ff}")
            .limit(to: 20)
            .getDocuments()
        
        let documents = try await usernameLowerSnapshot.documents
            + displayNameSnapshot.documents
        var seenIds = Set<String>()
        var users: [User] = []
        
        for document in documents {
            guard seenIds.insert(document.documentID).inserted else { continue }
            var user = try Firestore.Decoder().decode(User.self, from: document.data())
            user.id = document.documentID
            users.append(user)
        }
        
        return users
            .filter { $0.id != auth.currentUser?.uid }
            .sorted { $0.username.localizedCaseInsensitiveCompare($1.username) == .orderedAscending }
    }
    
    /// Returns the full profile when the viewer is allowed to read it, otherwise
    /// just the public card with empty lists and links.
    func fetchUserProfile(userId: String) async throws -> User {
        let snapshot: DocumentSnapshot
        do {
            snapshot = try await db.collection("users").document(userId).getDocument()
        } catch let error as NSError where error.domain == FirestoreErrorDomain
            && error.code == FirestoreErrorCode.permissionDenied.rawValue {
            snapshot = try await publicProfileDocument(for: userId).getDocument()
        }
        guard let data = snapshot.data() else {
            throw AuthError.userDataNotFound
        }
        var user = try Firestore.Decoder().decode(User.self, from: data)
        user.id = userId
        user.currentlyPlaying = await loadNowPlaying(for: user)
        return user
    }
    
    func fetchUserProfile(username: String) async throws -> User {
        let snapshot = try await db.collection("publicProfiles")
            .whereField("usernameLower", isEqualTo: username.lowercased())
            .limit(to: 1)
            .getDocuments()
        guard let document = snapshot.documents.first else {
            throw AuthError.userDataNotFound
        }
        return try await fetchUserProfile(userId: document.documentID)
    }
    
    /// Loads the people in a followers or following list, skipping deleted accounts.
    func fetchUserProfiles(userIds: [String]) async -> [User] {
        var users: [User] = []
        for userId in userIds {
            guard !Task.isCancelled else { break }
            if let user = try? await fetchUserProfile(userId: userId) {
                users.append(user)
            }
        }
        return users.sorted { $0.username.localizedCaseInsensitiveCompare($1.username) == .orderedAscending }
    }
    
    func hasSentFriendRequest(to userId: String) async throws -> Bool {
        guard let currentUserId = auth.currentUser?.uid else { return false }
        
        let requestRef = db.collection("friendRequests")
            .document(friendRequestDocumentId(from: currentUserId, to: userId))
        let document = try await requestRef.getDocument()
        
        guard document.exists,
              document.data()?["status"] as? String == "pending" else {
            return false
        }
        
        return true
    }
    
    func hasReceivedFriendRequest(from userId: String) async throws -> Bool {
        guard let currentUserId = auth.currentUser?.uid else { return false }
        
        let requestRef = db.collection("friendRequests")
            .document(friendRequestDocumentId(from: userId, to: currentUserId))
        let document = try await requestRef.getDocument()
        
        guard document.exists,
              document.data()?["status"] as? String == "pending" else {
            return false
        }
        
        return true
    }
    
    private func friendRequestDocumentId(from fromUserId: String, to toUserId: String) -> String {
        "\(fromUserId)_\(toUserId)"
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
        
        if friendIds.contains(userId) {
            return true
        }
        
        let iFollowThem = currentUser?.following.contains(userId) == true
        let theyFollowMe = user.following.contains(currentUserId)
        return iFollowThem && theyFollowMe
    }
    
    func refreshFriendIds() async {
        friendIds = Set((try? await fetchFriends())?.compactMap(\.id) ?? [])
    }
    
    func fetchIncomingFriendRequests() async throws -> [FriendRequest] {
        guard let currentUserId = auth.currentUser?.uid else { return [] }
        
        let snapshot = try await db.collection("friendRequests")
            .whereField("toUserId", isEqualTo: currentUserId)
            .whereField("status", isEqualTo: "pending")
            .getDocuments()
        
        var requests: [FriendRequest] = []
        var seenFromUserIds = Set<String>()
        
        for document in snapshot.documents {
            guard let fromUserId = document.data()["fromUserId"] as? String,
                  !seenFromUserIds.contains(fromUserId),
                  let fromUser = try? await fetchUserProfile(userId: fromUserId) else { continue }
            
            seenFromUserIds.insert(fromUserId)
            let timestamp = (document.data()["timestamp"] as? Timestamp)?.dateValue() ?? Date()
            requests.append(FriendRequest(id: document.documentID, fromUser: fromUser, timestamp: timestamp))
        }
        
        return requests.sorted { $0.timestamp > $1.timestamp }
    }
    
    func fetchFriends() async throws -> [User] {
        guard let currentUserId = currentUser?.id ?? auth.currentUser?.uid else { return [] }
        
        var acceptedIds = Set<String>()
        
        let sentAccepted = try await db.collection("friendRequests")
            .whereField("fromUserId", isEqualTo: currentUserId)
            .whereField("status", isEqualTo: "accepted")
            .getDocuments()
        for document in sentAccepted.documents {
            if let toUserId = document.data()["toUserId"] as? String {
                acceptedIds.insert(toUserId)
            }
        }
        
        let receivedAccepted = try await db.collection("friendRequests")
            .whereField("toUserId", isEqualTo: currentUserId)
            .whereField("status", isEqualTo: "accepted")
            .getDocuments()
        for document in receivedAccepted.documents {
            if let fromUserId = document.data()["fromUserId"] as? String {
                acceptedIds.insert(fromUserId)
            }
        }
        
        var candidateIds = Set(currentUser?.following ?? [])
        candidateIds.formUnion(acceptedIds)
        
        var friends: [User] = []
        for friendId in candidateIds {
            guard let friend = try? await fetchUserProfile(userId: friendId),
                  friend.id != currentUserId else { continue }
            
            let mutual = currentUser?.following.contains(friendId) == true
                && friend.following.contains(currentUserId)
            guard mutual || acceptedIds.contains(friendId) else { continue }
            friends.append(friend)
        }
        
        let ids = Set(friends.compactMap(\.id))
        if friendIds != ids {
            friendIds = ids
        }
        return friends.sorted { $0.username.localizedCaseInsensitiveCompare($1.username) == .orderedAscending }
    }
    
    func sendFriendRequest(to user: User) async throws {
        guard let currentUserId = auth.currentUser?.uid,
              let targetUserId = user.id else {
            throw AuthError.userDataNotFound
        }
        
        guard currentUserId != targetUserId else { return }
        
        if isFriend(user) {
            throw AuthError.friendRequestAlreadyExists
        }
        
        if try await hasSentFriendRequest(to: targetUserId) {
            throw AuthError.friendRequestAlreadyExists
        }
        
        if try await hasReceivedFriendRequest(from: targetUserId) {
            throw AuthError.incomingFriendRequestPending
        }
        
        let requestRef = db.collection("friendRequests")
            .document(friendRequestDocumentId(from: currentUserId, to: targetUserId))
        let existingRequest = try await requestRef.getDocument()
        
        if existingRequest.exists {
            let status = existingRequest.data()?["status"] as? String
            switch status {
            case "pending":
                throw AuthError.friendRequestAlreadyExists
            case "accepted":
                throw AuthError.friendRequestAlreadyExists
            case "rejected":
                try await requestRef.delete()
            default:
                break
            }
        }
        
        let legacyPending = try await db.collection("friendRequests")
            .whereField("fromUserId", isEqualTo: currentUserId)
            .whereField("toUserId", isEqualTo: targetUserId)
            .whereField("status", isEqualTo: "pending")
            .getDocuments()
        
        for document in legacyPending.documents where document.documentID != requestRef.documentID {
            try await document.reference.delete()
        }
        
        let requestData: [String: Any] = [
            "fromUserId": currentUserId,
            "toUserId": targetUserId,
            "status": "pending",
            "timestamp": Timestamp()
        ]
        
        try await requestRef.setData(requestData)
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
        
        guard !requestSnapshot.documents.isEmpty else {
            throw AuthError.unknown(message: "Friend request not found")
        }
        
        let currentProfile = try await fetchUserProfile(userId: currentUserId)
        
        let batch = db.batch()
        for requestDoc in requestSnapshot.documents {
            batch.updateData(["status": "accepted"], forDocument: requestDoc.reference)
        }
        
        if let update = friendGraphUpdate(adding: userId, to: currentProfile) {
            batch.updateData(update, forDocument: db.collection("users").document(currentUserId))
        }
        // Their lists aren't readable until the friendship exists.
        batch.updateData([
            "following": FieldValue.arrayUnion([currentUserId]),
            "followers": FieldValue.arrayUnion([currentUserId])
        ], forDocument: db.collection("users").document(userId))
        
        try await batch.commit()
        await adjustPublicCounts(for: userId, by: 1)
        try await fetchUserData(userId: currentUserId)
        await refreshFriendIds()
    }
    
    /// Updates the counts on a friend's public card. The rules reject this when the
    /// card has no counts or they'd be wrong; the friend's own app then fixes them.
    private func adjustPublicCounts(for userId: String, by amount: Int64) async {
        try? await publicProfileDocument(for: userId).updateData([
            "followersCount": FieldValue.increment(amount),
            "followingCount": FieldValue.increment(amount)
        ])
    }
    
    /// Ensures the current user's friendship links are mutual for all known friends.
    /// Also updates the friend's document where Firestore rules allow.
    func syncMutualFriendships() async {
        guard let currentUserId = currentUser?.id else { return }
        
        for friendId in friendIds {
            do {
                try await syncMutualFriendship(
                    currentUserId: currentUserId,
                    friendId: friendId
                )
            } catch {
                print("Failed to sync mutual friendship with \(friendId): \(error)")
            }
        }
        
        if let currentUserId = currentUser?.id {
            try? await fetchUserData(userId: currentUserId)
        }
    }
    
    private func syncMutualFriendship(currentUserId: String, friendId: String) async throws {
        let currentProfile = try await fetchUserProfile(userId: currentUserId)
        let friendProfile = try await fetchUserProfile(userId: friendId)
        let batch = db.batch()
        var hasWrites = false
        
        if let update = friendGraphUpdate(adding: friendId, to: currentProfile) {
            batch.updateData(update, forDocument: db.collection("users").document(currentUserId))
            hasWrites = true
        }
        if let update = friendGraphUpdate(adding: currentUserId, to: friendProfile) {
            batch.updateData(update, forDocument: db.collection("users").document(friendId))
            hasWrites = true
        }
        
        guard hasWrites else { return }
        try await batch.commit()
    }
    
    private func friendGraphUpdate(adding userId: String, to user: User) -> [String: Any]? {
        var update: [String: Any] = [:]
        if !user.following.contains(userId) {
            update["following"] = FieldValue.arrayUnion([userId])
        }
        if !user.followers.contains(userId) {
            update["followers"] = FieldValue.arrayUnion([userId])
        }
        return update.isEmpty ? nil : update
    }
    
    private func friendGraphUpdate(removing userId: String, from user: User) -> [String: Any]? {
        var update: [String: Any] = [:]
        if user.following.contains(userId) {
            update["following"] = FieldValue.arrayRemove([userId])
        }
        if user.followers.contains(userId) {
            update["followers"] = FieldValue.arrayRemove([userId])
        }
        return update.isEmpty ? nil : update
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
        
        guard !requestSnapshot.documents.isEmpty else {
            throw AuthError.unknown(message: "Friend request not found")
        }
        
        for requestDoc in requestSnapshot.documents {
            try await requestDoc.reference.updateData(["status": "rejected"])
        }
    }
    
    func removeFriend(_ userId: String) async throws {
        guard let currentUserId = auth.currentUser?.uid else {
            throw AuthError.userDataNotFound
        }
        
        let requestDocuments = try await friendRequestDocuments(between: currentUserId, and: userId)
        let currentProfile = try await fetchUserProfile(userId: currentUserId)
        
        let batch = db.batch()
        if let update = friendGraphUpdate(removing: userId, from: currentProfile) {
            batch.updateData(update, forDocument: db.collection("users").document(currentUserId))
        }
        batch.updateData([
            "following": FieldValue.arrayRemove([currentUserId]),
            "followers": FieldValue.arrayRemove([currentUserId])
        ], forDocument: db.collection("users").document(userId))
        
        for document in requestDocuments {
            batch.deleteDocument(document.reference)
        }
        
        try await batch.commit()
        await adjustPublicCounts(for: userId, by: -1)
        try await fetchUserData(userId: currentUserId)
        await refreshFriendIds()
    }
    
    private func friendRequestDocuments(between currentUserId: String, and userId: String) async throws -> [QueryDocumentSnapshot] {
        let sentSnapshot = try await db.collection("friendRequests")
            .whereField("fromUserId", isEqualTo: currentUserId)
            .whereField("toUserId", isEqualTo: userId)
            .getDocuments()
        
        let receivedSnapshot = try await db.collection("friendRequests")
            .whereField("fromUserId", isEqualTo: userId)
            .whereField("toUserId", isEqualTo: currentUserId)
            .getDocuments()
        
        var documentsById: [String: QueryDocumentSnapshot] = [:]
        for document in sentSnapshot.documents + receivedSnapshot.documents {
            documentsById[document.documentID] = document
        }
        return Array(documentsById.values)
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
        needsEmailVerification = Self.requiresEmailVerification(for: user)
    }
    
    // MARK: - Password Reset
    
    func sendPasswordReset(email: String) async throws {
        try await auth.sendPasswordReset(withEmail: email)
    }
    
    func prepareAppleSignIn() -> String {
        let nonce = randomNonceString()
        currentAppleNonce = nonce
        return sha256(nonce)
    }
    
    func signInWithApple(authorization: ASAuthorization) async throws {
        guard let appleIDCredential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let nonce = currentAppleNonce,
              let identityToken = appleIDCredential.identityToken,
              let idTokenString = String(data: identityToken, encoding: .utf8) else {
            throw AuthError.invalidCredential
        }
        
        let credential = OAuthProvider.appleCredential(
            withIDToken: idTokenString,
            rawNonce: nonce,
            fullName: appleIDCredential.fullName
        )
        let result = try await auth.signIn(with: credential)
        try await finishFederatedSignIn(
            userId: result.user.uid,
            email: result.user.email ?? appleIDCredential.email ?? "",
            displayName: PersonNameComponentsFormatter().string(from: appleIDCredential.fullName ?? PersonNameComponents())
        )
    }
    
    func signInWithGoogle() async throws {
        let rootViewController = try presentingViewController()
        let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: rootViewController)
        guard let idToken = result.user.idToken?.tokenString else {
            throw AuthError.invalidCredential
        }
        
        let credential = GoogleAuthProvider.credential(
            withIDToken: idToken,
            accessToken: result.user.accessToken.tokenString
        )
        let authResult = try await auth.signIn(with: credential)
        try await finishFederatedSignIn(
            userId: authResult.user.uid,
            email: authResult.user.email ?? result.user.profile?.email ?? "",
            displayName: result.user.profile?.name ?? ""
        )
    }
    
    func completeProfileSetup(username: String, displayName: String, profileImageUrl: String? = nil) async throws {
        guard let firebaseUser = auth.currentUser else {
            throw AuthError.userNotFound
        }
        guard firebaseUser.providerData.contains(where: {
            $0.providerID == "apple.com" || $0.providerID == "google.com"
        }) else {
            throw AuthError.unknown(message: "Please complete email signup on the Create Account form.")
        }
        
        let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDisplayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidUsername(trimmedUsername) else {
            throw AuthError.unknown(message: Self.usernameRequirementMessage)
        }
        guard !trimmedDisplayName.isEmpty else {
            throw AuthError.unknown(message: "Display name cannot be empty.")
        }
        
        try await ensureUsernameAvailable(trimmedUsername)
        var user = User(
            username: trimmedUsername,
            email: firebaseUser.email ?? "",
            displayName: trimmedDisplayName
        )
        user.profileImageUrl = profileImageUrl
        try await createUserProfile(user, userId: firebaseUser.uid, email: firebaseUser.email ?? "")
        try await fetchUserData(userId: firebaseUser.uid)
        needsProfileSetup = false
        needsEmailVerification = Self.requiresEmailVerification(for: firebaseUser)
        isAuthenticated = true
    }
    
    private func finishFederatedSignIn(userId: String, email: String, displayName: String) async throws {
        do {
            try await fetchUserData(userId: userId)
            if let firebaseUser = auth.currentUser {
                needsEmailVerification = Self.requiresEmailVerification(for: firebaseUser)
            }
            isAuthenticated = true
        } catch AuthError.userDataNotFound {
            needsProfileSetup = true
            needsEmailSignUpCompletion = false
            isAuthenticated = true
            currentUser = User(username: "", email: email, displayName: displayName)
            currentUser?.id = userId
        }
    }
    
    private func createUserProfile(_ user: User, userId: String, email: String) async throws {
        let usernameLower = user.username.lowercased()
        let userRef = db.collection("users").document(userId)
        let usernameRef = db.collection("usernames").document(usernameLower)
        let privateRef = userRef.collection("private").document("account")
        let cardRef = publicProfileDocument(for: userId)
        let card = Self.publicProfile(from: try Firestore.Encoder().encode(user))
        
        try await db.runTransaction { transaction, errorPointer in
            let usernameSnapshot: DocumentSnapshot
            do {
                usernameSnapshot = try transaction.getDocument(usernameRef)
            } catch let error as NSError {
                errorPointer?.pointee = error
                return nil
            }
            
            if usernameSnapshot.exists {
                errorPointer?.pointee = NSError(
                    domain: "AuthManager",
                    code: 409,
                    userInfo: [NSLocalizedDescriptionKey: AuthError.usernameAlreadyExists.localizedDescription]
                )
                return nil
            }
            
            do {
                try transaction.setData(from: user, forDocument: userRef)
            } catch let error as NSError {
                errorPointer?.pointee = error
                return nil
            }
            transaction.setData(card, forDocument: cardRef)
            transaction.setData([
                "uid": userId,
                "usernameLower": usernameLower
            ], forDocument: usernameRef)
            transaction.setData([
                "email": email
            ], forDocument: privateRef)
            return nil
        }
    }
    
    private func migratePrivateAccountData(userId: String, publicData: [String: Any]) async {
        let privateRef = db.collection("users").document(userId).collection("private").document("account")
        if let email = publicData["email"] as? String, !email.isEmpty {
            try? await privateRef.setData(["email": email], merge: true)
            try? await db.collection("users").document(userId).updateData([
                "email": FieldValue.delete()
            ])
        } else if let authEmail = auth.currentUser?.email {
            try? await privateRef.setData(["email": authEmail], merge: true)
        }
        
        if let username = publicData["username"] as? String {
            let usernameLower = (publicData["usernameLower"] as? String) ?? username.lowercased()
            try? await db.collection("usernames").document(usernameLower).setData([
                "uid": userId,
                "usernameLower": usernameLower
            ], merge: true)
            if publicData["usernameLower"] == nil {
                try? await db.collection("users").document(userId).updateData([
                    "usernameLower": usernameLower
                ])
            }
        }
        
        if let currentlyPlaying = publicData["currentlyPlaying"] as? [String: Any] {
            try? await nowPlayingDocument(for: userId).setData(currentlyPlaying, merge: true)
            try? await db.collection("users").document(userId).updateData([
                "currentlyPlaying": FieldValue.delete()
            ])
        }
    }
    
    private func nowPlayingDocument(for userId: String) -> DocumentReference {
        db.collection("users").document(userId).collection("nowPlaying").document("current")
    }
    
    private func loadNowPlaying(for user: User) async -> Song? {
        guard let userId = user.id else { return nil }
        do {
            let snapshot = try await nowPlayingDocument(for: userId).getDocument()
            guard let data = snapshot.data() else { return user.currentlyPlaying }
            return song(from: data)
        } catch {
            return nil
        }
    }
    
    private func song(from data: [String: Any]) -> Song? {
        guard let id = data["id"] as? String,
              let title = data["title"] as? String,
              let artist = data["artist"] as? String else {
            return nil
        }
        let playbackDate = (data["playbackDate"] as? Timestamp)?.dateValue() ?? Date()
        return Song(
            id: id,
            title: title,
            artist: artist,
            albumTitle: data["albumTitle"] as? String ?? "",
            artworkURL: ArtworkStore.restoreArtwork(songId: id, base64: data["artworkData"] as? String),
            playbackDate: playbackDate,
            duration: data["duration"] as? TimeInterval ?? 0
        )
    }
    
    private static func requiresEmailVerification(for user: FirebaseAuth.User) -> Bool {
        let federated = user.providerData.contains {
            $0.providerID == "apple.com" || $0.providerID == "google.com"
        }
        return !federated && !user.isEmailVerified
    }
    
    private func presentingViewController() throws -> UIViewController {
        guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let rootViewController = windowScene.windows.first(where: \.isKeyWindow)?.rootViewController
                ?? windowScene.windows.first?.rootViewController else {
            throw AuthError.unknown(message: "Unable to present sign-in.")
        }
        
        var presenter = rootViewController
        while let presented = presenter.presentedViewController {
            presenter = presented
        }
        return presenter
    }
    
    // MARK: - Account Management
    
    func deleteAccount(alreadyReauthenticated: Bool = false) async throws {
        print("🗑️ Starting account deletion process")
        
        guard let user = auth.currentUser else {
            print("❌ No authenticated user found")
            throw AuthError.userNotFound
        }
        
        // First, reauthenticate the user
        print("🔐 Reauthenticating user before deletion")
        do {
            // Try to reauthenticate with the current provider
            if !alreadyReauthenticated, let provider = user.providerData.first?.providerID {
                print("🔐 Using provider: \(provider)")
                switch provider {
                case "google.com":
                    // For Google, we need to get a fresh ID token
                    let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presentingViewController())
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
                    
                    let credential = OAuthProvider.appleCredential(
                        withIDToken: idTokenString,
                        rawNonce: nonce,
                        fullName: appleIDCredential.fullName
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
        } catch let error as AuthError {
            throw error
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
            do {
                try await storage.reference(forURL: profileImageUrl).delete()
                print("✅ Successfully deleted profile image")
            } catch {
                print("⚠️ Failed to delete profile image from URL, trying default path")
                try? await storageRef.child("profile_images").child(userId).delete()
            }
        }
        
        await deleteOwnedSocialData(userId: userId, username: currentUser.username)
        
        // 2. Remove user from other users' followers/following lists
        let batch = db.batch()
        let relatedUserIds = Set(currentUser.followers + currentUser.following)
        
        for relatedUserId in relatedUserIds {
            batch.updateData([
                "following": FieldValue.arrayRemove([userId]),
                "followers": FieldValue.arrayRemove([userId])
            ], forDocument: db.collection("users").document(relatedUserId))
        }
        
        // 3. Delete user document from Firestore
        let userRef = db.collection("users").document(userId)
        batch.deleteDocument(userRef)
        batch.deleteDocument(publicProfileDocument(for: userId))
        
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
        self.needsProfileSetup = false
        print("✅ Account deletion completed successfully")
    }
    
    private func deleteOwnedSocialData(userId: String, username: String) async {
        try? await db.collection("usernames").document(username.lowercased()).delete()
        try? await db.collection("userPermissions").document(userId).delete()
        await deleteCollection(db.collection("users").document(userId).collection("private"))
        try? await nowPlayingDocument(for: userId).delete()
        await deleteCollection(db.collection("users").document(userId).collection("playHistory"))
        await deleteCollection(db.collection("users").document(userId).collection("pinnedSongs"))
        await deleteCollection(db.collection("users").document(userId).collection("discoveryEvents"))
        if let shares = try? await db.collection("shareLinks").whereField("sharerUserId", isEqualTo: userId).getDocuments() {
            for document in shares.documents {
                try? await document.reference.delete()
            }
        }
        
        if let sent = try? await db.collection("friendRequests").whereField("fromUserId", isEqualTo: userId).getDocuments() {
            for document in sent.documents {
                try? await document.reference.delete()
            }
        }
        if let received = try? await db.collection("friendRequests").whereField("toUserId", isEqualTo: userId).getDocuments() {
            for document in received.documents {
                try? await document.reference.delete()
            }
        }
        await deleteCollection(db.collection("users").document(userId).collection("activity"))
        if let conversations = try? await db.collection("conversations").whereField("participantIds", arrayContains: userId).getDocuments() {
            for conversation in conversations.documents {
                if let messages = try? await conversation.reference.collection("messages").getDocuments() {
                    for message in messages.documents {
                        try? await message.reference.delete()
                    }
                }
                try? await conversation.reference.delete()
            }
        }
    }
    
    private func deleteCollection(_ collection: CollectionReference) async {
        guard let snapshot = try? await collection.getDocuments() else { return }
        for document in snapshot.documents {
            try? await document.reference.delete()
        }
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
            needsEmailVerification = Self.requiresEmailVerification(for: user)
            do {
                try await fetchUserData(userId: user.uid)
                await syncMutualFriendships()
            } catch AuthError.userDataNotFound {
                prepareMissingProfile(for: user)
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
    case friendRequestAlreadyExists
    case incomingFriendRequestPending
    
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
        case .friendRequestAlreadyExists:
            return "A friend request has already been sent to this user."
        case .incomingFriendRequestPending:
            return "This user already sent you a friend request. Check Activity to respond."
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
