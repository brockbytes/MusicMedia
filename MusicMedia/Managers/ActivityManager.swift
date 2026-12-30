import Foundation
import FirebaseFirestore

@MainActor
final class ActivityManager: ObservableObject {
    @Published private(set) var events: [ActivityEvent] = []
    @Published var errorMessage: String?
    
    private let db = Firestore.firestore()
    private var authManager: AuthManager?
    private var notificationManager: NotificationManager?
    private var activityListener: ListenerRegistration?
    private var knownEventIds: Set<String> = []
    private var backfilledUserIds: Set<String> = []
    private var listeningUserId: String?
    
    func configure(authManager: AuthManager, notificationManager: NotificationManager) {
        self.authManager = authManager
        self.notificationManager = notificationManager
    }
    
    func startListening(for userId: String) {
        guard listeningUserId != userId || activityListener == nil else { return }
        
        stopListening()
        listeningUserId = userId
        
        activityListener = db.collection("users")
            .document(userId)
            .collection("activity")
            .order(by: "timestamp", descending: true)
            .limit(to: 50)
            .addSnapshotListener { [weak self] snapshot, error in
                guard let self else { return }
                
                Task { @MainActor in
                    if let error {
                        self.errorMessage = error.localizedDescription
                        return
                    }
                    
                    guard let snapshot else { return }
                    await self.applySnapshot(snapshot)
                }
            }
    }
    
    func stopListening() {
        activityListener?.remove()
        activityListener = nil
        listeningUserId = nil
    }
    
    func prepareFeed(for userId: String) async {
        if !backfilledUserIds.contains(userId) {
            await backfillAcceptedFriendRequestEvents(for: userId)
            backfilledUserIds.insert(userId)
        }
        startListening(for: userId)
    }
    
    func recordFriendRequestAccepted(requesterId: String, acceptedById: String) async throws {
        let eventId = Self.friendAcceptedEventId(actorUserId: acceptedById)
        try await writeEvent(
            recipientId: requesterId,
            eventId: eventId,
            type: .friendRequestAccepted,
            actorUserId: acceptedById,
            read: false
        )
    }
    
    func recordNewFollower(followedUserId: String, followerId: String) async throws {
        try await recordEvent(
            recipientId: followedUserId,
            type: .newFollower,
            actorUserId: followerId
        )
    }
    
    func markEventAsRead(userId: String, eventId: String) async throws {
        try await db.collection("users")
            .document(userId)
            .collection("activity")
            .document(eventId)
            .updateData(["read": true])
        
        if let index = events.firstIndex(where: { $0.id == eventId }) {
            let existing = events[index]
            events[index] = ActivityEvent(
                id: existing.id,
                type: existing.type,
                actorUser: existing.actorUser,
                timestamp: existing.timestamp,
                isRead: true,
                songTitle: existing.songTitle,
                actorUnavailable: existing.actorUnavailable
            )
        }
    }
    
    private func recordEvent(
        recipientId: String,
        type: ActivityEventType,
        actorUserId: String
    ) async throws {
        let eventData: [String: Any] = [
            "type": type.rawValue,
            "actorUserId": actorUserId,
            "timestamp": Timestamp(),
            "read": false
        ]
        
        try await db.collection("users")
            .document(recipientId)
            .collection("activity")
            .addDocument(data: eventData)
    }
    
    private func writeEvent(
        recipientId: String,
        eventId: String,
        type: ActivityEventType,
        actorUserId: String,
        read: Bool
    ) async throws {
        let eventData: [String: Any] = [
            "type": type.rawValue,
            "actorUserId": actorUserId,
            "timestamp": Timestamp(),
            "read": read
        ]
        
        try await db.collection("users")
            .document(recipientId)
            .collection("activity")
            .document(eventId)
            .setData(eventData, merge: true)
    }
    
    private func applySnapshot(_ snapshot: QuerySnapshot) async {
        var loadedEvents: [ActivityEvent] = []
        
        for document in snapshot.documents {
            guard let event = await parseEvent(document) else { continue }
            loadedEvents.append(event)
            
            if !knownEventIds.contains(document.documentID),
               !(document.data()["read"] as? Bool ?? false) {
                deliverNotification(for: event, eventId: document.documentID)
            }
            
            knownEventIds.insert(document.documentID)
        }
        
        events = loadedEvents
        
        // Someone accepted a request, so unlock what friends can see right away.
        if let authManager, loadedEvents.contains(where: { event in
            event.type == .friendRequestAccepted
                && event.actorUser.id.map { !authManager.friendIds.contains($0) } ?? false
        }) {
            await authManager.refreshFriendIds()
        }
    }
    
    /// Creates activity events for friendships accepted before activity tracking existed.
    private func backfillAcceptedFriendRequestEvents(for userId: String) async {
        let acceptedSnapshot = try? await db.collection("friendRequests")
            .whereField("fromUserId", isEqualTo: userId)
            .whereField("status", isEqualTo: "accepted")
            .getDocuments()
        
        for document in acceptedSnapshot?.documents ?? [] {
            guard let acceptedById = document.data()["toUserId"] as? String else { continue }
            
            let eventId = Self.friendAcceptedEventId(actorUserId: acceptedById)
            let eventRef = db.collection("users")
                .document(userId)
                .collection("activity")
                .document(eventId)
            
            let existing = try? await eventRef.getDocument()
            guard existing?.exists != true else { continue }
            
            let timestamp = (document.data()["timestamp"] as? Timestamp) ?? Timestamp()
            
            try? await eventRef.setData([
                "type": ActivityEventType.friendRequestAccepted.rawValue,
                "actorUserId": acceptedById,
                "timestamp": timestamp,
                "read": true
            ])
        }
    }
    
    private static func friendAcceptedEventId(actorUserId: String) -> String {
        "friend_accepted_\(actorUserId)"
    }
    
    private func parseEvent(_ document: QueryDocumentSnapshot) async -> ActivityEvent? {
        let data = document.data()
        guard let typeRaw = data["type"] as? String,
              let type = ActivityEventType(rawValue: typeRaw),
              let actorUserId = data["actorUserId"] as? String,
              let timestamp = (data["timestamp"] as? Timestamp)?.dateValue(),
              let authManager else {
            return nil
        }
        
        let actorUser = try? await authManager.fetchUserProfile(userId: actorUserId)
        if actorUser == nil && type != .sharedSongSaved {
            return nil
        }
        
        return ActivityEvent(
            id: document.documentID,
            type: type,
            actorUser: actorUser ?? User(username: "Someone", email: "", displayName: "Someone"),
            timestamp: timestamp,
            isRead: data["read"] as? Bool ?? false,
            songTitle: data["songTitle"] as? String,
            actorUnavailable: actorUser == nil
        )
    }
    
    private func deliverNotification(for event: ActivityEvent, eventId: String) {
        notificationManager?.scheduleNotification(
            title: "New Activity",
            body: event.summaryText,
            identifier: eventId
        )
    }
}
