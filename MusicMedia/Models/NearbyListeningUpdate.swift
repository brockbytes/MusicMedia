import Foundation

struct NearbyListeningUpdate: Codable, Hashable {
    let username: String
    let profileImageUrl: String?
    let song: Song
}

struct NearbySongBroadcast: Codable {
    let song: Song
    let username: String
    let profileImageUrl: String?
}
