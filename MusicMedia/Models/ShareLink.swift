import Foundation
import FirebaseFirestore

struct SongShareLink: Identifiable, Equatable {
    let id: String
    // The creator owns the link under the existing Firestore rules.
    let sharerUserId: String
    let discoverySourceUserId: String?
    let songId: String
    let title: String
    let artist: String
    let albumTitle: String
    let createdAt: Date
    let isActive: Bool
    
    init?(id: String, data: [String: Any]) {
        guard let sharerUserId = data["sharerUserId"] as? String,
              let songId = data["songId"] as? String,
              let title = data["title"] as? String,
              let artist = data["artist"] as? String else {
            return nil
        }
        
        self.id = id
        self.sharerUserId = sharerUserId
        self.discoverySourceUserId = (data["discoverySourceUserId"] as? String).flatMap {
            $0.isEmpty ? nil : $0
        }
        self.songId = songId
        self.title = title
        self.artist = artist
        self.albumTitle = data["albumTitle"] as? String ?? ""
        self.createdAt = (data["createdAt"] as? Timestamp)?.dateValue() ?? Date()
        self.isActive = data["isActive"] as? Bool ?? true
    }
    
    var firestorePayload: [String: Any] {
        var payload: [String: Any] = [
            "shareId": id,
            "sharerUserId": sharerUserId,
            "songId": songId,
            "title": title,
            "artist": artist,
            "albumTitle": albumTitle,
            "createdAt": Timestamp(date: createdAt),
            "isActive": isActive
        ]
        if let discoverySourceUserId {
            payload["discoverySourceUserId"] = discoverySourceUserId
        }
        return payload
    }

    var creditedUserId: String {
        discoverySourceUserId ?? sharerUserId
    }
    
    var url: URL {
        URL(string: "musicmedia://s/\(id)")!
    }
}

struct SharedSongPresentation: Identifiable, Equatable {
    let sharerUserId: String
    let sharerUsername: String
    let songId: String
    let title: String
    let artist: String
    let albumTitle: String
    let artworkURL: URL?
    let source: String
    let shareId: String
    
    var id: String {
        "\(source)_\(sharerUserId)_\(songId)_\(shareId)"
    }
    
    init(share: SongShareLink, sharerUsername: String) {
        self.sharerUserId = share.creditedUserId
        self.sharerUsername = sharerUsername
        self.songId = share.songId
        self.title = share.title
        self.artist = share.artist
        self.albumTitle = share.albumTitle
        self.artworkURL = nil
        self.source = "shareLinkSave"
        self.shareId = share.id
    }
    
    init(
        sharerUserId: String,
        sharerUsername: String,
        song: Song,
        source: String
    ) {
        self.sharerUserId = sharerUserId
        self.sharerUsername = sharerUsername
        self.songId = song.id
        self.title = song.title
        self.artist = song.artist
        self.albumTitle = song.albumTitle
        self.artworkURL = song.artworkURL
        self.source = source
        self.shareId = ""
    }
}
