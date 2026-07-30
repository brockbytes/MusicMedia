import SwiftUI

struct UserSongListItem: View {
    let song: Song
    let username: String
    let profileImageUrl: String?
    let timestamp: Date
    var showsProfileActions: Bool = true
    var onViewProfile: (() -> Void)? = nil
    
    var body: some View {
        HStack(spacing: 12) {
            // Artwork
            if let artworkURL = song.artworkURL,
               let artworkData = try? Data(contentsOf: artworkURL),
               let artwork = UIImage(data: artworkData) {
                Image(uiImage: artwork)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 50, height: 50)
                    .cornerRadius(4)
            } else {
                Image(systemName: "music.note")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 25, height: 25)
                    .frame(width: 50, height: 50)
                    .background(Color.gray.opacity(0.2))
                    .cornerRadius(4)
            }
            
            VStack(alignment: .leading, spacing: 3) {
                Text(song.title)
                    .font(.body)
                    .fontWeight(.medium)
                    .lineLimit(1)
                
                Text(song.artist)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                
                HStack(spacing: 6) {
                    profileAvatar
                        .frame(width: 16, height: 16)
                        .clipShape(Circle())
                    
                    Text(username)
                        .font(.caption)
                        .foregroundColor(.secondary)
                    
                    Text("•")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    
                    Text(timestamp, style: .relative)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            
            // More button
            if showsProfileActions {
                Menu {
                    Button(action: { onViewProfile?() }) {
                        Label("View Profile", systemImage: "person")
                    }
                    
                    Button(action: {
                        // Add to playlist action
                    }) {
                        Label("Add to Playlist", systemImage: "plus")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.title3)
                        .foregroundColor(.secondary)
                        .frame(width: 44, height: 44)
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }
    
    @ViewBuilder
    private var profileAvatar: some View {
        if let profileImageUrl,
           let url = URL(string: profileImageUrl) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                default:
                    Image(systemName: "person.circle.fill")
                        .resizable()
                        .foregroundColor(.secondary)
                }
            }
        } else {
            Image(systemName: "person.circle.fill")
                .resizable()
                .foregroundColor(.secondary)
        }
    }
} 