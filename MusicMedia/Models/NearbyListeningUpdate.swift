import Foundation

struct NearbyListeningUpdate: Codable, Hashable {
    let userId: String?
    let username: String
    let profileImageUrl: String?
    let song: Song
}

struct NearbySongBroadcast: Codable {
    let song: Song
    let userId: String?
    let username: String
    let profileImageUrl: String?
}
