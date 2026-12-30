import Foundation
import FirebaseFirestore

enum ActivityEventType: String, Codable {
    case friendRequestAccepted
    case newFollower
    case sharedSongSaved
}

struct ActivityEvent: Identifiable {
    let id: String
    let type: ActivityEventType
    let actorUser: User
    let timestamp: Date
    let isRead: Bool
    var songTitle: String? = nil
    var actorUnavailable: Bool = false
    
    var summaryText: String {
        switch type {
        case .friendRequestAccepted:
            return "\(actorUser.username) accepted your friend request"
        case .newFollower:
            return "\(actorUser.username) started following you"
        case .sharedSongSaved:
            if actorUnavailable {
                return "Someone saved a song you shared"
            }
            return "\(actorUser.username) saved a song you shared"
        }
    }
}
