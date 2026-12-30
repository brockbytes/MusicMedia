import Foundation

struct NearbyListeningUpdate: Codable, Hashable {
    let userId: String?
    let username: String
    let profileImageUrl: String?
    /// Nil when nothing is playing.
    let song: Song?
}

/// Sent instead of a song when nothing is playing.
struct NearbyPresence: Codable {
    static let messageType = "presence"
    
    var type = NearbyPresence.messageType
    let userId: String?
    let username: String
    let profileImageUrl: String?
}

struct NearbySongBroadcast: Codable {
    let song: Song
    let userId: String?
    let username: String
    let profileImageUrl: String?
}
