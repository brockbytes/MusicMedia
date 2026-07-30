import SwiftUI

struct ProfileAvatarView: View {
    let profileImageUrl: String?
    var size: CGFloat = 40
    
    @State private var loadedImage: UIImage?
    @State private var loadFailed = false
    
    var body: some View {
        Group {
            if let loadedImage {
                Image(uiImage: loadedImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else if profileImageUrl != nil && !loadFailed {
                ProgressView()
            } else {
                fallbackImage
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .task(id: profileImageUrl) {
            await loadImage()
        }
    }
    
    private var fallbackImage: some View {
        Image(systemName: "person.circle.fill")
            .resizable()
            .foregroundColor(.secondary)
    }
    
    private func loadImage() async {
        loadedImage = nil
        loadFailed = false
        
        guard let profileImageUrl,
              let url = Self.imageURL(from: profileImageUrl) else {
            loadFailed = profileImageUrl != nil
            return
        }
        
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode),
                  let image = UIImage(data: data) else {
                loadFailed = true
                return
            }
            loadedImage = image
        } catch {
            print("ProfileAvatarView failed to load \(profileImageUrl): \(error.localizedDescription)")
            loadFailed = true
        }
    }
    
    private static func imageURL(from string: String) -> URL? {
        if let url = URL(string: string) {
            return url
        }
        
        var allowed = CharacterSet.urlFragmentAllowed
        allowed.insert(charactersIn: ":/?&=%")
        guard let encoded = string.addingPercentEncoding(withAllowedCharacters: allowed) else {
            return nil
        }
        return URL(string: encoded)
    }
}
