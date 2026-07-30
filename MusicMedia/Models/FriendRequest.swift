import Foundation
import FirebaseFirestore

struct FriendRequest: Identifiable {
    let id: String
    let fromUser: User
    let timestamp: Date
}
