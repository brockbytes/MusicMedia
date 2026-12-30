import Foundation
import FirebaseFirestore

enum MessageContentType: String, Codable {
    case text
    case song
    case playlist
    case reaction
}

struct ConversationLastMessage: Equatable {
    let senderId: String
    let contentType: MessageContentType
    let text: String?
    let songArtist: String?
    let playlistName: String?
    let reactionEmoji: String?
    /// The message a reaction belongs to. Nil for other types.
    let reactedMessageId: String?
    let timestamp: Date
    
    init?(
        senderId: String?,
        contentType: MessageContentType?,
        text: String?,
        songArtist: String?,
        playlistName: String?,
        reactionEmoji: String?,
        reactedMessageId: String?,
        timestamp: Date?
    ) {
        guard let senderId,
              let contentType,
              let timestamp else { return nil }
        
        self.senderId = senderId
        self.contentType = contentType
        self.text = text
        self.songArtist = songArtist
        self.playlistName = playlistName
        self.reactionEmoji = reactionEmoji
        self.reactedMessageId = reactedMessageId
        self.timestamp = timestamp
    }
    
    init?(data: [String: Any]) {
        let senderId = data["senderId"] as? String
        let typeRaw = data["type"] as? String
        let contentType = typeRaw.flatMap(MessageContentType.init(rawValue:))
        let timestamp = (data["timestamp"] as? Timestamp)?.dateValue()
        
        self.init(
            senderId: senderId,
            contentType: contentType,
            text: data["text"] as? String,
            songArtist: data["songArtist"] as? String,
            playlistName: data["playlistName"] as? String,
            reactionEmoji: data["reactionEmoji"] as? String,
            reactedMessageId: data["messageId"] as? String,
            timestamp: timestamp
        )
    }
}

/// What the current user removed from one chat with "Delete for you". Stored in
/// their private data, so it applies on all their devices and nobody else's.
struct HiddenMessages {
    let messageIds: Set<String>
    /// Set when the newest message was deleted, so the Inbox row skips it.
    let previewHiddenThrough: Date?
    /// The newest message left, shown on the Inbox row instead.
    let visibleLastMessage: ConversationLastMessage?
    
    init(data: [String: Any]) {
        messageIds = Set(data["messageIds"] as? [String] ?? [])
        previewHiddenThrough = (data["previewHiddenThrough"] as? Timestamp)?.dateValue()
        visibleLastMessage = (data["visibleLastMessage"] as? [String: Any]).flatMap(ConversationLastMessage.init(data:))
    }
    
    func previewMessage(for lastMessage: ConversationLastMessage?) -> ConversationLastMessage? {
        // Allows for rounding when a timestamp is saved a second time.
        guard let lastMessage, let previewHiddenThrough,
              lastMessage.timestamp <= previewHiddenThrough.addingTimeInterval(0.001) else {
            return lastMessage
        }
        return visibleLastMessage
    }
}

struct ConversationPreview: Identifiable {
    let id: String
    let otherUser: User
    let lastMessage: ConversationLastMessage?
    let unreadCount: Int
    let isLastMessageFromCurrentUser: Bool
    let isReadByRecipient: Bool
    let recipientLastReadAt: Date
}

struct ChatMessage: Identifiable {
    let id: String
    let senderId: String
    let contentType: MessageContentType
    let text: String?
    let songArtist: String?
    let songTitle: String?
    let playlistName: String?
    let reactionEmoji: String?
    /// Emoji by the user ID of the person who reacted.
    let reactions: [String: String]
    /// The message this one replies to.
    let replyToMessageId: String?
    let timestamp: Date
    
    init?(id: String, data: [String: Any]) {
        guard let senderId = data["senderId"] as? String,
              let typeRaw = data["type"] as? String,
              let contentType = MessageContentType(rawValue: typeRaw),
              let timestamp = (data["timestamp"] as? Timestamp)?.dateValue() else {
            return nil
        }
        
        self.id = id
        self.senderId = senderId
        self.contentType = contentType
        self.text = data["text"] as? String
        self.songArtist = data["songArtist"] as? String
        self.songTitle = data["songTitle"] as? String
        self.playlistName = data["playlistName"] as? String
        self.reactionEmoji = data["reactionEmoji"] as? String
        self.reactions = data["reactions"] as? [String: String] ?? [:]
        self.replyToMessageId = data["replyToMessageId"] as? String
        self.timestamp = timestamp
    }
    
    /// This message as the conversation's `lastMessage` field.
    var lastMessagePayload: [String: Any] {
        var payload: [String: Any] = [
            "senderId": senderId,
            "type": contentType.rawValue,
            "timestamp": Timestamp(date: timestamp)
        ]
        payload["text"] = text
        payload["songArtist"] = songArtist
        payload["playlistName"] = playlistName
        payload["reactionEmoji"] = reactionEmoji
        return payload
    }
}

enum MessageSummaryFormatter {
    static func summaryText(for preview: ConversationPreview) -> String {
        if preview.isLastMessageFromCurrentUser {
            return preview.isReadByRecipient ? "Read" : "Sent"
        }
        
        guard let lastMessage = preview.lastMessage else {
            return "Start a conversation"
        }
        
        switch lastMessage.contentType {
        case .text:
            return truncate(lastMessage.text ?? "", limit: 80)
        case .song:
            return "Sent a song by \(lastMessage.songArtist ?? "Unknown Artist")"
        case .playlist:
            return "Sent a playlist: \(lastMessage.playlistName ?? "Unknown Playlist")"
        case .reaction:
            return "Reacted \(lastMessage.reactionEmoji ?? "") to your message"
        }
    }
    
    static func unreadBadgeText(for count: Int) -> String {
        if count > 9 {
            return "9+"
        }
        return "\(count)"
    }
    
    private static func truncate(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines) + "..."
    }
}
