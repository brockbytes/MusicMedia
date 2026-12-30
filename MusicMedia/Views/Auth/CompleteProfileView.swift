import SwiftUI
import PhotosUI
import UIKit
import FirebaseAuth

struct CompleteProfileView: View {
    @EnvironmentObject var authManager: AuthManager
    @State private var username = ""
    @State private var displayName = ""
    @State private var selectedImage: PhotosPickerItem?
    @State private var profileImage: UIImage?
    @State private var imageToEdit: UIImage?
    @State private var showingCropView = false
    @State private var isLoadingPhoto = false
    @State private var uploadedImageUrl: String?
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var showingSaveError = false
    @FocusState private var focusedField: Field?
    private let storageManager = StorageManager()

    private enum Field: Hashable {
        case username
        case displayName
    }
    
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Spacer()
                        VStack(spacing: 8) {
                            if let profileImage {
                                Image(uiImage: profileImage)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                                    .frame(width: 100, height: 100)
                                    .clipShape(Circle())
                            } else {
                                ProfileAvatarView(profileImageUrl: nil, size: 100)
                            }

                            PhotosPicker(selection: $selectedImage,
                                         matching: .images,
                                         photoLibrary: .shared()) {
                                Text(profileImage == nil ? "Add Photo" : "Change Photo")
                                    .foregroundStyle(.tint)
                            }
                            .onChange(of: selectedImage) { _, newValue in
                                guard let newValue else { return }
                                isLoadingPhoto = true
                                errorMessage = nil
                                Task {
                                    defer { isLoadingPhoto = false }
                                    do {
                                        guard let data = try await newValue.loadTransferable(type: Data.self),
                                              let image = UIImage(data: data) else {
                                            throw AuthError.unknown(message: "Unable to open this photo. Please choose another.")
                                        }
                                        imageToEdit = image
                                        showingCropView = true
                                    } catch {
                                        errorMessage = error.localizedDescription
                                    }
                                }
                            }
                            if isLoadingPhoto {
                                ProgressView("Loading Photo...")
                            }
                        }
                        Spacer()
                    }
                } footer: {
                    Text("Your profile photo is optional. You can add or change it later.")
                }

                Section {
                    TextField("Username", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .username)
                    TextField("Display Name", text: $displayName)
                        .focused($focusedField, equals: .displayName)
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
                    
                    Button("Sign Out", role: .destructive) {
                        Task { try? await authManager.signOut() }
                    }
                }
            }
            .disabled(isSaving || isLoadingPhoto)
            .navigationTitle("Finish Your Profile")
            .alert("Unable to Continue", isPresented: $showingSaveError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "Please try again.")
            }
            .onAppear {
                if displayName.isEmpty {
                    displayName = authManager.currentUser?.displayName ?? ""
                }
            }
            .fullScreenCover(isPresented: $showingCropView) {
                if let imageToEdit {
                    ImageCropView(initialImage: imageToEdit) { cropped in
                        profileImage = cropped
                        uploadedImageUrl = nil
                    }
                }
            }
        }
    }
    
    private func saveProfile() {
        guard !isSaving, !isLoadingPhoto else { return }
        focusedField = nil
        let input: ProfileSetupInput
        do {
            input = try ProfileSetupInput(username: username, displayName: displayName)
        } catch {
            errorMessage = error.localizedDescription
            showingSaveError = true
            return
        }
        username = input.username
        displayName = input.displayName
        isSaving = true
        errorMessage = nil
        Task {
            defer { isSaving = false }
            do {
                let imageUrl = try await uploadProfileImageIfNeeded()
                try await authManager.completeProfileSetup(
                    username: input.username,
                    displayName: input.displayName,
                    profileImageUrl: imageUrl
                )
            } catch {
                errorMessage = error.localizedDescription
                showingSaveError = true
            }
        }
    }

    private func uploadProfileImageIfNeeded() async throws -> String? {
        guard let profileImage else { return nil }
        if let uploadedImageUrl { return uploadedImageUrl }
        guard let userId = Auth.auth().currentUser?.uid else {
            throw AuthError.userNotFound
        }
        guard let imageData = Self.jpegData(from: profileImage) else {
            throw AuthError.unknown(message: "Failed to process image")
        }
        guard let imageUrl = try await storageManager.uploadProfileImage(data: imageData, userId: userId) else {
            throw AuthError.unknown(message: "Failed to upload image")
        }
        // Keep the successful upload if username validation or profile saving
        // fails, so pressing Continue again does not upload the same photo.
        uploadedImageUrl = imageUrl
        return imageUrl
    }

    private static func jpegData(from image: UIImage) -> Data? {
        let maxDimension: CGFloat = 1024
        let longestSide = max(image.size.width, image.size.height)
        let scale = longestSide > maxDimension ? maxDimension / longestSide : 1
        let targetSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)

        let renderer = UIGraphicsImageRenderer(size: targetSize)
        let flattened = renderer.image { _ in
            UIColor.white.setFill()
            UIRectFill(CGRect(origin: .zero, size: targetSize))
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }

        return flattened.jpegData(compressionQuality: 0.8)
    }
}

@MainActor
struct ProfileSetupInput {
    let username: String
    let displayName: String

    init(username: String, displayName: String) throws {
        let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard AuthManager.isValidUsername(username) else {
            throw AuthError.unknown(message: AuthManager.usernameRequirementMessage)
        }
        guard !displayName.isEmpty else {
            throw AuthError.unknown(message: "Display name cannot be empty.")
        }
        self.username = username
        self.displayName = displayName
    }
}
