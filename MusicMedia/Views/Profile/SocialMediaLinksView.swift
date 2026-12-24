import SwiftUI

struct SocialMediaLinksView: View {
    @Binding var socialMediaLinks: [String: String]
    @State private var editingPlatform: String?
    @State private var editingUsername = ""
    @State private var showingEditSheet = false
    
    var body: some View {
        List {
            ForEach(SocialMediaLink.platforms, id: \.self) { platform in
                if let username = socialMediaLinks[platform], !username.isEmpty {
                    Button {
                        editingPlatform = platform
                        editingUsername = username
                        showingEditSheet = true
                    } label: {
                        HStack {
                            Image(systemName: SocialMediaLink.getIcon(for: platform))
                                .foregroundColor(.accentColor)
                            Text(platform)
                            Spacer()
                            Text(username)
                                .foregroundColor(.secondary)
                            Image(systemName: "chevron.right")
                                .foregroundColor(.secondary)
                                .font(.caption)
                        }
                    }
                    .foregroundColor(.primary)
                } else {
                    Button {
                        editingPlatform = platform
                        editingUsername = ""
                        showingEditSheet = true
                    } label: {
                        HStack {
                            Image(systemName: SocialMediaLink.getIcon(for: platform))
                                .foregroundColor(.accentColor)
                            Text(platform)
                            Spacer()
                            Text("Add")
                                .foregroundColor(.accentColor)
                        }
                    }
                    .foregroundColor(.primary)
                }
            }
        }
        .navigationTitle("Social Media Links")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingEditSheet) {
            if let platform = editingPlatform {
                NavigationStack {
                    AddSocialMediaView(
                        platform: platform,
                        username: editingUsername,
                        onSave: { newUsername in
                            let trimmed = newUsername.trimmingCharacters(in: .whitespacesAndNewlines)
                            if trimmed.isEmpty {
                                socialMediaLinks.removeValue(forKey: platform)
                            } else {
                                socialMediaLinks[platform] = trimmed
                            }
                            showingEditSheet = false
                        }
                    )
                }
            }
        }
    }
}

struct SocialMediaLinksView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationStack {
            SocialMediaLinksView(socialMediaLinks: .constant([:]))
        }
    }
}
