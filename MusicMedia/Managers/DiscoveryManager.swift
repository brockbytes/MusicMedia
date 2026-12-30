import Foundation
import FirebaseAuth
import FirebaseFirestore
import MusicKit

@MainActor
final class DiscoveryManager: ObservableObject {
    @Published var pendingShare: SharedSongPresentation?
    @Published var errorMessage: String?
    
    private let db = Firestore.firestore()
    private var pendingShareId: String?
    private var creditedShareRequests: [String: Task<URL, Error>] = [:]
    
    func handleIncomingURL(_ url: URL) {
        guard let shareId = Self.shareId(from: url) else { return }
        pendingShareId = shareId
        Task {
            await openPendingShareIfPossible()
        }
    }
    
    func openPendingShareIfPossible() async {
        guard let shareId = pendingShareId else { return }
        guard Auth.auth().currentUser != nil else { return }
        
        do {
            pendingShare = try await loadShare(shareId: shareId)
            pendingShareId = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    func createShareLink(
        songId: String,
        title: String,
        artist: String,
        albumTitle: String,
        discoverySourceUserId: String? = nil
    ) async throws -> SongShareLink {
        guard let sharerUserId = Auth.auth().currentUser?.uid else {
            throw DiscoveryError.notSignedIn
        }
        if let discoverySourceUserId, discoverySourceUserId.isEmpty {
            throw DiscoveryError.invalidShare
        }
        
        let shareId = UUID().uuidString
        var data: [String: Any] = [
            "sharerUserId": sharerUserId,
            "songId": songId,
            "title": title,
            "artist": artist,
            "albumTitle": albumTitle,
            "createdAt": Timestamp(date: Date()),
            "isActive": true
        ]
        if let discoverySourceUserId {
            data["discoverySourceUserId"] = discoverySourceUserId
        }
        let share = SongShareLink(
            id: shareId,
            data: data
        )
        guard let share else {
            throw DiscoveryError.invalidShare
        }
        
        try await db.collection("shareLinks").document(shareId).setData(share.firestorePayload)
        return share
    }
    
    /// A link that credits the person the song came from. Share and Copy Link
    /// join the same request and reuse its URL.
    func creditedShareURL(for song: Song, sourceUserId: String) async throws -> URL {
        guard let viewerId = Auth.auth().currentUser?.uid else {
            throw DiscoveryError.notSignedIn
        }
        let key = "\(viewerId)_\(sourceUserId)_\(song.id)"
        if let request = creditedShareRequests[key] {
            return try await request.value
        }
        let request = Task { @MainActor in
            try await createShareLink(
                songId: song.id,
                title: song.title,
                artist: song.artist,
                albumTitle: song.albumTitle,
                discoverySourceUserId: sourceUserId
            ).url
        }
        creditedShareRequests[key] = request
        do {
            return try await request.value
        } catch {
            creditedShareRequests[key] = nil
            throw error
        }
    }
    
    func saveSharedSongToLibrary(_ presentation: SharedSongPresentation) async throws -> DiscoverySaveResult {
        guard let recipientUserId = Auth.auth().currentUser?.uid else {
            throw DiscoveryError.notSignedIn
        }
        
        let status = await MusicAuthorization.request()
        guard status == .authorized else {
            throw DiscoveryError.musicAuthorizationRequired
        }
        
        let catalogSong = try await resolveCatalogSong(
            songId: presentation.songId,
            title: presentation.title,
            artist: presentation.artist
        )
        if try await isSongAlreadyInLibrary(catalogSong) {
            return recipientUserId == presentation.sharerUserId ? .selfSave : .alreadyInLibrary
        }
        
        try await MusicLibrary.shared.add(catalogSong)
        
        if recipientUserId == presentation.sharerUserId {
            return .selfSave
        }
        
        let credited = try await recordQualifyingSave(
            share: presentation,
            recipientUserId: recipientUserId
        )
        return credited ? .credited : .alreadyCredited
    }
    
    private func loadShare(shareId: String) async throws -> SharedSongPresentation {
        let snapshot = try await db.collection("shareLinks").document(shareId).getDocument()
        guard let data = snapshot.data(),
              let share = SongShareLink(id: snapshot.documentID, data: data),
              share.isActive else {
            throw DiscoveryError.shareUnavailable
        }
        
        let sharerSnapshot = try await db.collection("publicProfiles").document(share.creditedUserId).getDocument()
        let username = sharerSnapshot.data()?["username"] as? String ?? "someone"
        return SharedSongPresentation(share: share, sharerUsername: username)
    }
    
    private func resolveCatalogSong(songId: String, title: String, artist: String) async throws -> MusicKit.Song {
        if let song = try? await catalogSong(id: songId) {
            return song
        }
        
        var search = MusicCatalogSearchRequest(
            term: "\(title) \(artist)",
            types: [MusicKit.Song.self]
        )
        search.limit = 5
        let response = try await search.response()
        if let match = response.songs.first(where: {
            $0.title.compare(title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
            && $0.artistName.compare(artist, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }) ?? response.songs.first {
            return match
        }
        
        throw DiscoveryError.songNotFound
    }
    
    private func catalogSong(id: String) async throws -> MusicKit.Song? {
        let request = MusicCatalogResourceRequest<MusicKit.Song>(
            matching: \.id,
            equalTo: MusicItemID(id)
        )
        return try await request.response().items.first
    }
    
    private func isSongAlreadyInLibrary(_ song: MusicKit.Song) async throws -> Bool {
        var request = MusicLibraryRequest<MusicKit.Song>()
        request.filter(matching: \.title, equalTo: song.title)
        let response = try await request.response()
        return response.items.contains {
            $0.artistName.compare(song.artistName, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
    }
    
    private func recordQualifyingSave(
        share presentation: SharedSongPresentation,
        recipientUserId: String
    ) async throws -> Bool {
        let eventId = Self.discoveryEventId(recipientUserId: recipientUserId, songId: presentation.songId)
        let eventRef = db.collection("users")
            .document(presentation.sharerUserId)
            .collection("discoveryEvents")
            .document(eventId)
        let sharerRef = db.collection("users").document(presentation.sharerUserId)
        let activityRef = db.collection("users")
            .document(presentation.sharerUserId)
            .collection("activity")
            .document("sharedSongSaved_\(eventId)")
        
        return try await db.runTransaction { transaction, errorPointer in
            let existing: DocumentSnapshot
            do {
                existing = try transaction.getDocument(eventRef)
            } catch let error as NSError {
                errorPointer?.pointee = error
                return false
            }
            
            if existing.exists {
                return false
            }
            
            transaction.setData([
                "eventId": eventId,
                "shareId": presentation.shareId,
                "sharerUserId": presentation.sharerUserId,
                "recipientUserId": recipientUserId,
                "songId": presentation.songId,
                "title": presentation.title,
                "artist": presentation.artist,
                "savedAt": Timestamp(date: Date()),
                "source": presentation.source
            ], forDocument: eventRef)
            transaction.updateData([
                "discoveryCount": FieldValue.increment(Int64(1))
            ], forDocument: sharerRef)
            transaction.setData([
                "type": ActivityEventType.sharedSongSaved.rawValue,
                "actorUserId": recipientUserId,
                "timestamp": Timestamp(date: Date()),
                "read": false,
                "songId": presentation.songId,
                "songTitle": presentation.title,
                "songArtist": presentation.artist,
                "shareId": presentation.shareId,
                "discoveryEventId": eventId
            ], forDocument: activityRef)
            return true
        } as? Bool ?? false
    }
    
    static func shareId(from url: URL) -> String? {
        guard url.scheme == "musicmedia" else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        if url.host == "s", let shareId = parts.first, !shareId.isEmpty {
            return shareId
        }
        if parts.first == "s", parts.count >= 2 {
            return parts[1]
        }
        return nil
    }
    
    static func discoveryEventId(recipientUserId: String, songId: String) -> String {
        let sanitizedSongId = songId.replacingOccurrences(of: "/", with: "_")
        return "\(recipientUserId)_\(sanitizedSongId)"
    }
}

enum DiscoverySaveResult {
    case credited
    case alreadyCredited
    case alreadyInLibrary
    case selfSave
}

enum DiscoveryError: LocalizedError {
    case notSignedIn
    case invalidShare
    case shareUnavailable
    case musicAuthorizationRequired
    case songNotFound
    
    var errorDescription: String? {
        switch self {
        case .notSignedIn:
            return "Sign in to save this song."
        case .invalidShare, .shareUnavailable:
            return "This shared song is no longer available."
        case .musicAuthorizationRequired:
            return "Apple Music access is required to save this song."
        case .songNotFound:
            return "MusicMedia could not find this song in the Apple Music catalog."
        }
    }
}
