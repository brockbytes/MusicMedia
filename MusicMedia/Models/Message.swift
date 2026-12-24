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
    let timestamp: Date
    
    init?(
        senderId: String?,
        contentType: MessageContentType?,
        text: String?,
        songArtist: String?,
        playlistName: String?,
        reactionEmoji: String?,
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
            timestamp: timestamp
        )
    }
}

struct ConversationPreview: Identifiable {
    let id: String
    let otherUser: User
    let lastMessage: ConversationLastMessage?
    let unreadCount: Int
    let isLastMessageFromCurrentUser: Bool
    let isReadByRecipient: Bool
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
        self.timestamp = timestamp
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
