import Foundation
import FirebaseFirestore

struct PlayHistoryEntry: Identifiable, Hashable {
    let id: String
    let songId: String
    let title: String
    let artist: String
    let albumTitle: String
    let timestamp: Date
    let duration: TimeInterval
    let artworkURL: URL?
    
    init(
        id: String,
        songId: String,
        title: String,
        artist: String,
        albumTitle: String,
        timestamp: Date,
        duration: TimeInterval,
        artworkURL: URL? = nil
    ) {
        self.id = id
        self.songId = songId
        self.title = title
        self.artist = artist
        self.albumTitle = albumTitle
        self.timestamp = timestamp
        self.duration = duration
        self.artworkURL = artworkURL
    }
    
    init?(id: String, data: [String: Any]) {
        guard let songId = data["songId"] as? String,
              let title = data["title"] as? String,
              let artist = data["artist"] as? String else {
            return nil
        }
        
        self.id = id
        self.songId = songId
        self.title = title
        self.artist = artist
        self.albumTitle = data["albumTitle"] as? String ?? ""
        self.timestamp = (data["timestamp"] as? Timestamp)?.dateValue() ?? Date()
        self.duration = data["duration"] as? TimeInterval ?? 0
        self.artworkURL = ArtworkStore.restoreArtwork(
            songId: songId,
            base64: data["artworkData"] as? String
        )
    }
    
    var firestorePayload: [String: Any] {
        var payload: [String: Any] = [
            "songId": songId,
            "title": title,
            "artist": artist,
            "albumTitle": albumTitle,
            "timestamp": Timestamp(date: timestamp),
            "duration": duration
        ]
        if let artworkData = ArtworkStore.jpegData(for: songId, sourceURL: artworkURL) {
            payload["artworkData"] = artworkData.base64EncodedString()
        }
        return payload
    }
}

struct PinnedSong: Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String
    let albumTitle: String
    let duration: TimeInterval
    let pinnedAt: Date
    let artworkURL: URL?
    
    init(song: Song, pinnedAt: Date = Date()) {
        self.id = song.id
        self.title = song.title
        self.artist = song.artist
        self.albumTitle = song.albumTitle
        self.duration = song.duration
        self.pinnedAt = pinnedAt
        self.artworkURL = ArtworkStore.saveArtwork(songId: song.id, from: song.artworkURL) ?? song.artworkURL
    }
    
    init?(id: String, data: [String: Any]) {
        guard let title = data["title"] as? String,
              let artist = data["artist"] as? String else {
            return nil
        }
        
        self.id = data["songId"] as? String ?? id
        self.title = title
        self.artist = artist
        self.albumTitle = data["albumTitle"] as? String ?? ""
        self.duration = data["duration"] as? TimeInterval ?? 0
        self.pinnedAt = (data["pinnedAt"] as? Timestamp)?.dateValue() ?? Date()
        self.artworkURL = ArtworkStore.restoreArtwork(
            songId: self.id,
            base64: data["artworkData"] as? String
        )
    }
    
    var firestorePayload: [String: Any] {
        var payload: [String: Any] = [
            "songId": id,
            "title": title,
            "artist": artist,
            "albumTitle": albumTitle,
            "duration": duration,
            "pinnedAt": Timestamp(date: pinnedAt)
        ]
        if let artworkData = ArtworkStore.jpegData(for: id, sourceURL: artworkURL) {
            payload["artworkData"] = artworkData.base64EncodedString()
        }
        return payload
    }
}
