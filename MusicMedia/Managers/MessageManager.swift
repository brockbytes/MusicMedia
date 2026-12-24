import Foundation
import FirebaseFirestore

@MainActor
final class MessageManager: ObservableObject {
    @Published private(set) var conversations: [ConversationPreview] = []
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?
    
    private let db = Firestore.firestore()
    private var conversationsListener: ListenerRegistration?
    private var messagesListener: ListenerRegistration?
    private var authManager: AuthManager?
    private var userCache: [String: User] = [:]
    
    func configure(authManager: AuthManager) {
        self.authManager = authManager
    }
    
    func startListening(for userId: String) {
        stopListening()
        isLoading = true
        
        conversationsListener = db.collection("conversations")
            .whereField("participantIds", arrayContains: userId)
            .addSnapshotListener { [weak self] snapshot, error in
                guard let self else { return }
                
                Task { @MainActor in
                    if let error {
                        self.errorMessage = error.localizedDescription
                        self.isLoading = false
                        return
                    }
                    
                    guard let snapshot else {
                        self.conversations = []
                        self.isLoading = false
                        return
                    }
                    
                    await self.handleConversationSnapshot(snapshot, currentUserId: userId)
                    self.isLoading = false
                }
            }
    }
    
    func stopListening() {
        conversationsListener?.remove()
        conversationsListener = nil
        stopListeningToMessages()
    }
    
    func getOrCreateConversation(with friend: User, currentUserId: String) async throws -> String {
        guard let friendId = friend.id else {
            throw MessageError.invalidParticipant
        }
        
        guard friendId != currentUserId else {
            throw MessageError.invalidParticipant
        }
        
        let conversationId = Self.conversationId(between: currentUserId, and: friendId)
        let ref = db.collection("conversations").document(conversationId)
        let document = try await ref.getDocument()
        
        if document.exists {
            return conversationId
        }
        
        let now = Timestamp()
        try await ref.setData([
            "participantIds": [currentUserId, friendId].sorted(),
            "createdAt": now,
            "updatedAt": now,
            "unreadCounts": [
                currentUserId: 0,
                friendId: 0
            ],
            "lastReadAt": [
                currentUserId: now,
                friendId: now
            ]
        ])
        
        return conversationId
    }
    
    func sendTextMessage(
        conversationId: String,
        text: String,
        senderId: String,
        recipientId: String
    ) async throws {
        let trimmed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
        guard !trimmed.isEmpty else { return }
        
        let messageRef = db.collection("conversations")
            .document(conversationId)
            .collection("messages")
            .document()
        let conversationRef = db.collection("conversations").document(conversationId)
        let timestamp = Timestamp()
        
        let messageData: [String: Any] = [
            "senderId": senderId,
            "type": MessageContentType.text.rawValue,
            "text": trimmed,
            "timestamp": timestamp
        ]
        
        let lastMessage: [String: Any] = [
            "senderId": senderId,
            "type": MessageContentType.text.rawValue,
            "text": trimmed,
            "timestamp": timestamp
        ]
        
        let batch = db.batch()
        batch.setData(messageData, forDocument: messageRef)
        batch.updateData([
            "lastMessage": lastMessage,
            "updatedAt": timestamp,
            "unreadCounts.\(recipientId)": FieldValue.increment(Int64(1))
        ], forDocument: conversationRef)
        try await batch.commit()
    }
    
    func markConversationAsRead(conversationId: String, userId: String) async throws {
        try await db.collection("conversations").document(conversationId).updateData([
            "unreadCounts.\(userId)": 0,
            "lastReadAt.\(userId)": Timestamp()
        ])
    }
    
    func listenToMessages(
        conversationId: String,
        onUpdate: @escaping ([ChatMessage]) -> Void
    ) {
        stopListeningToMessages()
        
        messagesListener = db.collection("conversations")
            .document(conversationId)
            .collection("messages")
            .order(by: "timestamp", descending: false)
            .addSnapshotListener { snapshot, error in
                if let error {
                    print("Message listener error: \(error.localizedDescription)")
                    return
                }
                
                let messages = snapshot?.documents.compactMap { document in
                    ChatMessage(id: document.documentID, data: document.data())
                } ?? []
                
                onUpdate(messages)
            }
    }
    
    func stopListeningToMessages() {
        messagesListener?.remove()
        messagesListener = nil
    }
    
    static func conversationId(between userId1: String, and userId2: String) -> String {
        [userId1, userId2].sorted().joined(separator: "_")
    }
    
    private static func intValue(in rawMap: Any?, key: String) -> Int {
        guard let map = rawMap as? [String: Any] else { return 0 }
        if let value = map[key] as? Int { return value }
        if let value = map[key] as? Int64 { return Int(value) }
        if let value = map[key] as? NSNumber { return value.intValue }
        return 0
    }
    
    private func handleConversationSnapshot(_ snapshot: QuerySnapshot, currentUserId: String) async {
        var previews: [ConversationPreview] = []
        
        for document in snapshot.documents {
            guard let preview = await makePreview(
                from: document,
                currentUserId: currentUserId
            ) else { continue }
            previews.append(preview)
        }
        
        conversations = previews.sorted {
            ($0.lastMessage?.timestamp ?? .distantPast) > ($1.lastMessage?.timestamp ?? .distantPast)
        }
    }
    
    private func makePreview(
        from document: QueryDocumentSnapshot,
        currentUserId: String
    ) async -> ConversationPreview? {
        let data = document.data()
        guard let participantIds = data["participantIds"] as? [String],
              let otherUserId = participantIds.first(where: { $0 != currentUserId }) else {
            return nil
        }
        
        guard let otherUser = try? await cachedUser(id: otherUserId) else {
            return nil
        }
        
        let lastMessage = (data["lastMessage"] as? [String: Any]).flatMap(ConversationLastMessage.init(data:))
        let unreadCount = Self.intValue(in: data["unreadCounts"], key: currentUserId)
        
        let lastReadAtMap = data["lastReadAt"] as? [String: Timestamp] ?? [:]
        let recipientId = otherUserId
        let recipientLastRead = lastReadAtMap[recipientId]?.dateValue() ?? .distantPast
        
        let isLastMessageFromCurrentUser = lastMessage?.senderId == currentUserId
        let isReadByRecipient: Bool
        
        if isLastMessageFromCurrentUser, let lastMessage {
            isReadByRecipient = recipientLastRead >= lastMessage.timestamp
        } else {
            isReadByRecipient = false
        }
        
        return ConversationPreview(
            id: document.documentID,
            otherUser: otherUser,
            lastMessage: lastMessage,
            unreadCount: unreadCount,
            isLastMessageFromCurrentUser: isLastMessageFromCurrentUser,
            isReadByRecipient: isReadByRecipient
        )
    }
    
    private func cachedUser(id: String) async throws -> User {
        if let cached = userCache[id] {
            return cached
        }
        
        guard let authManager else {
            throw MessageError.managerNotConfigured
        }
        
        let user = try await authManager.fetchUserProfile(userId: id)
        userCache[id] = user
        return user
    }
}

enum MessageError: LocalizedError {
    case invalidParticipant
    case managerNotConfigured
    
    var errorDescription: String? {
        switch self {
        case .invalidParticipant:
            return "Unable to start a conversation with this user."
        case .managerNotConfigured:
            return "Messaging is not ready yet. Please try again."
        }
    }
}
