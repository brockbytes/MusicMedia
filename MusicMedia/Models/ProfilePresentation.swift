import Foundation

struct ProfilePresentation: Identifiable {
    let username: String
    let currentlyPlaying: Song?
    
    var id: String { username }
}
