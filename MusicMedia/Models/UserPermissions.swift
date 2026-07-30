import Foundation
import FirebaseFirestore

struct UserPermissions: Codable {
    let userId: String
    var musicAccess: Bool
    var locationAccess: Bool
    var notificationsAccess: Bool
    var lastUpdated: Date
    
    enum CodingKeys: String, CodingKey {
        case userId
        case musicAccess
        case locationAccess
        case notificationsAccess
        case lastUpdated
    }
    
    init(userId: String, musicAccess: Bool = false, locationAccess: Bool = false, notificationsAccess: Bool = false) {
        self.userId = userId
        self.musicAccess = musicAccess
        self.locationAccess = locationAccess
        self.notificationsAccess = notificationsAccess
        self.lastUpdated = Date()
    }
    
    func toDictionary() -> [String: Any] {
        return [
            "userId": userId,
            "musicAccess": musicAccess,
            "locationAccess": locationAccess,
            "notificationsAccess": notificationsAccess,
            "lastUpdated": Timestamp(date: lastUpdated)
        ]
    }
    
    static func fromDictionary(_ data: [String: Any]) -> UserPermissions? {
        guard let userId = data["userId"] as? String,
              let musicAccess = data["musicAccess"] as? Bool,
              let locationAccess = data["locationAccess"] as? Bool,
              let notificationsAccess = data["notificationsAccess"] as? Bool,
              let lastUpdated = (data["lastUpdated"] as? Timestamp)?.dateValue() else {
            return nil
        }
        
        return UserPermissions(
            userId: userId,
            musicAccess: musicAccess,
            locationAccess: locationAccess,
            notificationsAccess: notificationsAccess
        )
    }
} 