import SwiftUI

/// What the user chose in the hold menu.
enum MessageMenuAction {
    case react(String)
    case moreEmojis
    case reply
    case forward
    case copy
    case deleteForYou
    case report
    case more
}

/// Instagram-style hold menu: emoji bar above the message, actions below.
/// Shown full screen over a blurred chat.
struct MessageLongPressOverlay: View {
    static let quickEmojis = ["❤️", "😂", "😮", "😢", "😡", "👍"]
    private static let spacing: CGFloat = 8
    
    let bubbleText: String
    let isFromCurrentUser: Bool
    let timestampLabel: String
    /// The bubble's frame in global coordinates.
    let bubbleFrame: CGRect
    let selectedEmoji: String?
    let canCopy: Bool
    let onDismiss: () -> Void
    let onSelect: (MessageMenuAction) -> Void
    
    @State private var emojiBarHeight: CGFloat = 56
    @State private var actionCardHeight: CGFloat = 330
    @State private var isShown = false
    
    var body: some View {
        GeometryReader { geometry in
            let origin = geometry.frame(in: .global).origin
            let chromeHeight = emojiBarHeight + actionCardHeight + Self.spacing * 2
            // A very long message is cut off so the menu always fits.
            let bubbleHeight = min(bubbleFrame.height, max(44, geometry.size.height - chromeHeight - 16))
            let idealTop = bubbleFrame.minY - origin.y - emojiBarHeight - Self.spacing
            let top = min(max(idealTop, 8), max(8, geometry.size.height - chromeHeight - bubbleHeight - 8))
            let leading = bubbleFrame.minX - origin.x
            let trailing = geometry.size.width - (bubbleFrame.maxX - origin.x)
            
            VStack(alignment: isFromCurrentUser ? .trailing : .leading, spacing: Self.spacing) {
                emojiBar
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { emojiBarHeight = $0 }
                highlightedBubble(height: bubbleHeight)
                    // Keep the bubble where it was; the bar and card use the margin.
                    .padding(isFromCurrentUser ? .trailing : .leading, max(0, (isFromCurrentUser ? trailing : leading) - 12))
                actionCard
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { actionCardHeight = $0 }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: isFromCurrentUser ? .trailing : .leading)
            .offset(y: top)
        }
        .background {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onDismiss)
                .accessibilityLabel("Close menu")
                .accessibilityAddTraits(.isButton)
        }
        .opacity(isShown ? 1 : 0)
        .onAppear {
            withAnimation(.easeOut(duration: 0.18)) { isShown = true }
        }
        .accessibilityAction(.escape, onDismiss)
    }
    
    /// The quick emojis, with the last one swapped for the user's own reaction
    /// when they picked it from the full list.
    private var barEmojis: [String] {
        guard let selectedEmoji, !Self.quickEmojis.contains(selectedEmoji) else { return Self.quickEmojis }
        return Self.quickEmojis.dropLast() + [selectedEmoji]
    }
    
    private var emojiBar: some View {
        HStack(spacing: 2) {
            ForEach(barEmojis, id: \.self) { emoji in
                Button {
                    onSelect(.react(emoji))
                } label: {
                    Text(emoji)
                        .font(.system(size: 28))
                        .frame(width: 44, height: 44)
                        .background(
                            emoji == selectedEmoji ? Color.primary.opacity(0.15) : .clear,
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
            }
            
            Button {
                onSelect(.moreEmojis)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 20))
                    .foregroundColor(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("More emojis")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color(.secondarySystemBackground), in: Capsule())
    }
    
    private func highlightedBubble(height: CGFloat) -> some View {
        Text(bubbleText)
            .font(.body)
            .foregroundColor(isFromCurrentUser ? .white : .primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(width: bubbleFrame.width, height: height, alignment: .topLeading)
            .background(isFromCurrentUser ? Color.accentColor : Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
    
    private var actionCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(timestampLabel)
                .font(.caption)
                .foregroundColor(.secondary)
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 4)
            
            actionRow("Reply", systemImage: "arrowshape.turn.up.left", action: .reply)
            actionRow("Forward", systemImage: "paperplane", action: .forward)
            if canCopy {
                actionRow("Copy", systemImage: "doc.on.doc", action: .copy)
            }
            actionRow("Delete for you", systemImage: "trash", action: .deleteForYou)
            actionRow("Report", systemImage: "exclamationmark.bubble", isDestructive: true, action: .report)
            actionRow("More", systemImage: "ellipsis", showsChevron: true, action: .more)
        }
        .padding(.bottom, 6)
        .frame(width: 220)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
    
    private func actionRow(
        _ title: String,
        systemImage: String,
        isDestructive: Bool = false,
        showsChevron: Bool = false,
        action: MessageMenuAction
    ) -> some View {
        Button {
            onSelect(action)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .frame(width: 24)
                Text(title)
                Spacer(minLength: 0)
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                }
            }
            .font(.body)
            .foregroundColor(isDestructive ? .red : .primary)
            .padding(.horizontal, 18)
            .frame(height: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Where each visible bubble is on screen. A plain class, so scrolling doesn't
/// redraw the chat.
final class MessageBubbleFrames {
    var frames: [String: CGRect] = [:]
}
