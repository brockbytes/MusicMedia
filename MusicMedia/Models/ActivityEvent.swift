import Foundation
import FirebaseFirestore

enum ActivityEventType: String, Codable {
    case friendRequestAccepted
    case newFollower
}

struct ActivityEvent: Identifiable {
    let id: String
    let type: ActivityEventType
    let actorUser: User
    let timestamp: Date
    let isRead: Bool
    
    var summaryText: String {
        switch type {
        case .friendRequestAccepted:
            return "\(actorUser.username) accepted your friend request"
        case .newFollower:
            return "\(actorUser.username) started following you"
        }
    }
}
