import SwiftUI
import PhotosUI
import UIKit

struct EditProfileView: View {
    @EnvironmentObject var authManager: AuthManager
    @Environment(\.dismiss) private var dismiss
    @State private var selectedImage: PhotosPickerItem?
    @State private var displayName: String = ""
    @State private var username: String = ""
    @State private var bio: String = ""
    @State private var socialMediaLinks: [String: String] = [:]
    @State private var isLoading = false
    @State private var showingCropView = false
    @State private var imageToEdit: UIImage?
    @State private var profileImage: UIImage?
    @State private var errorMessage: String?
    @State private var showError = false
    private let storageManager = StorageManager()
    
    var body: some View {
        List {
                Section {
                    HStack {
                        Spacer()
                        VStack {
                            if let profileImage = profileImage {
                                Image(uiImage: profileImage)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                                    .frame(width: 100, height: 100)
                                    .clipShape(Circle())
                            } else {
                                ProfileAvatarView(
                                    profileImageUrl: authManager.currentUser?.profileImageUrl,
                                    size: 100
                                )
                            }
                            
                            if isLoading {
                                ProgressView()
                                    .padding(.top, 8)
                            } else {
                                PhotosPicker(selection: $selectedImage,
                                           matching: .images,
                                           photoLibrary: .shared()) {
                                    Text("Edit picture")
                                        .foregroundStyle(.tint)
                                }
                                .onChange(of: selectedImage) { _, newValue in
                                    guard let newValue else { return }
                                    
                                    Task {
                                        if let data = try? await newValue.loadTransferable(type: Data.self),
                                           let image = UIImage(data: data) {
                                            await MainActor.run {
                                                imageToEdit = image
                                                showingCropView = true
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        Spacer()
                    }
                }
                
                Section {
                    TextField("Display Name", text: $displayName)
                    TextField("Username", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Bio", text: $bio, axis: .vertical)
                        .lineLimit(3...6)
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(AuthManager.usernameRequirementMessage)
                        if usernameChanged && !AuthManager.isValidUsername(username.trimmingCharacters(in: .whitespacesAndNewlines)) {
                            Text("Choose a valid username before saving.")
                                .foregroundStyle(.red)
                        }
                    }
                }
                
                Section {
                    NavigationLink {
                        SocialMediaLinksView(socialMediaLinks: $socialMediaLinks)
                    } label: {
                        Label("Social Media Links", systemImage: "link")
                    }
                }
            }
            .navigationTitle("Edit Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { saveChanges() }
                        .disabled(isLoading || displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (usernameChanged && !AuthManager.isValidUsername(username.trimmingCharacters(in: .whitespacesAndNewlines))))
                }
            }
            .disabled(isLoading)
            .onAppear {
                loadCurrentProfile()
            }
            .fullScreenCover(isPresented: $showingCropView, onDismiss: {
                selectedImage = nil
                imageToEdit = nil
            }) {
                if let image = imageToEdit {
                    ImageCropView(
                        initialImage: image,
                        onCrop: { croppedImage in
                            Task {
                                await updateProfileImage(with: croppedImage)
                            }
                        }
                    )
                }
            }
            .alert("Error", isPresented: $showError) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(errorMessage ?? "An unknown error occurred")
            }
    }
    
    private var usernameChanged: Bool {
        let current = authManager.currentUser?.username ?? ""
        return username.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(current) != .orderedSame
    }
    
    private func loadCurrentProfile() {
        if let user = authManager.currentUser {
            displayName = user.displayName
            username = user.username
            bio = user.bio ?? ""
            socialMediaLinks = user.socialMediaLinks
        }
    }
    
    private func saveChanges() {
        Task {
            isLoading = true
            do {
                try await authManager.saveProfile(
                    displayName: displayName,
                    username: username,
                    bio: bio,
                    socialMediaLinks: socialMediaLinks
                )
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
            isLoading = false
        }
    }
    
    private func updateProfileImage(with image: UIImage) async {
        guard let userId = authManager.currentUser?.id else {
            errorMessage = "Unable to update profile image: Please try signing out and back in"
            showError = true
            return
        }
        
        isLoading = true
        profileImage = image
        
        do {
            guard let imageData = Self.jpegData(from: image) else {
                throw AuthError.unknown(message: "Failed to process image")
            }
            guard let imageUrl = try await storageManager.uploadProfileImage(data: imageData, userId: userId) else {
                throw AuthError.unknown(message: "Failed to upload image")
            }
            try await authManager.updateUserProfile(fields: ["profileImageUrl": imageUrl])
        } catch {
            errorMessage = error.localizedDescription
            showError = true
        }
        
        isLoading = false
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

#Preview {
    NavigationStack {
        EditProfileView()
            .environmentObject(AuthManager())
    }
}
