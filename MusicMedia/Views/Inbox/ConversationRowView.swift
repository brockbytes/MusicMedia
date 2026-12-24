import SwiftUI

struct ConversationRowView: View {
    let preview: ConversationPreview
    
    private var isUnreadIncoming: Bool {
        !preview.isLastMessageFromCurrentUser && preview.unreadCount > 0
    }
    
    private var rowFontWeight: Font.Weight {
        isUnreadIncoming ? .bold : .regular
    }
    
    var body: some View {
        HStack(spacing: 12) {
            ProfileAvatarView(profileImageUrl: preview.otherUser.profileImageUrl, size: 52)
            
            VStack(alignment: .leading, spacing: 4) {
                Text(preview.otherUser.username)
                    .font(.body)
                    .fontWeight(rowFontWeight)
                    .foregroundColor(.primary)
                    .lineLimit(1)
                
                Text(MessageSummaryFormatter.summaryText(for: preview))
                    .font(.subheadline)
                    .fontWeight(rowFontWeight)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            
            Spacer(minLength: 8)
            
            if isUnreadIncoming {
                UnreadBadgeView(count: preview.unreadCount)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

private struct UnreadBadgeView: View {
    let count: Int
    
    var body: some View {
        Text(MessageSummaryFormatter.unreadBadgeText(for: count))
            .font(.caption2)
            .fontWeight(.semibold)
            .foregroundColor(.white)
            .padding(.horizontal, count > 9 ? 6 : 7)
            .padding(.vertical, 4)
            .background(Color.accentColor)
            .clipShape(Capsule())
            .accessibilityLabel("\(count) unread messages")
    }
}
