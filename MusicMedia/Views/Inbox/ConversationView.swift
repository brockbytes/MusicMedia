import SwiftUI
import UIKit

struct ConversationView: View {
    @EnvironmentObject var authManager: AuthManager
    @EnvironmentObject var messageManager: MessageManager
    
    let conversationId: String
    let otherUser: User
    
    @State private var messages: [ChatMessage] = []
    @State private var draftText = ""
    @State private var isSending = false
    @State private var actionMenuMessage: ChatMessage?
    @State private var bubbleFrames = MessageBubbleFrames()
    @State private var pendingMenuAction: (action: MessageMenuAction, message: ChatMessage)?
    @State private var emojiPickerMessage: ChatMessage?
    @State private var quotedMessage: ChatMessage?
    @State private var scrollTargetId: String?
    @State private var highlightedMessageId: String?
    @State private var isSelecting = false
    @State private var selectedMessageIds: Set<String> = []
    @State private var showDeleteConfirmation = false
    @FocusState private var isComposerFocused: Bool
    @State private var isNearBottom = true
    /// How far the chat is slid left to show message times.
    @State private var timeReveal: CGFloat = 0
    @State private var showProfile = false
    @State private var forwardShareItems: [Any]?
    @State private var noticeTitle = ""
    @State private var noticeMessage = ""
    @State private var showsNotice = false
    @State private var errorMessage: String?
    @State private var showError = false
    
    var body: some View {
        let visibleMessages = visibleMessages
        
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(visibleMessages.enumerated()), id: \.element.id) { index, message in
                            messageRow(for: message, at: index, in: visibleMessages)
                                .id(message.id)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollDisabled(timeReveal > 0)
                .simultaneousGesture(timeRevealGesture)
                .onScrollGeometryChange(for: ChatViewport.self) { geometry in
                    ChatViewport(
                        height: geometry.containerSize.height,
                        isNearBottom: geometry.visibleRect.maxY >= geometry.contentSize.height - 120
                    )
                } action: { old, new in
                    isNearBottom = new.isNearBottom
                    // Keep the latest message visible when the keyboard opens.
                    if new.height < old.height, old.isNearBottom {
                        scrollToLatest(with: proxy, animated: false)
                    }
                }
                .onChange(of: messages.count) { oldCount, _ in
                    if oldCount == 0 {
                        scrollToLatest(with: proxy, animated: false)
                    } else if isNearBottom || messages.last.map(isOwn) == true {
                        scrollToLatest(with: proxy)
                    }
                }
                .onChange(of: scrollTargetId) { _, targetId in
                    guard let targetId else { return }
                    withAnimation { proxy.scrollTo(targetId, anchor: .center) }
                    scrollTargetId = nil
                    highlight(targetId)
                }
                .onChange(of: visibleMessages.last?.reactions) { _, _ in
                    if isNearBottom {
                        scrollToLatest(with: proxy)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !isNearBottom {
                        Button {
                            scrollToLatest(with: proxy)
                        } label: {
                            Image(systemName: "arrow.down")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundColor(Color(.systemBackground))
                                .frame(width: 40, height: 40)
                                .background(Color.primary, in: Circle())
                        }
                        .padding(12)
                        .accessibilityLabel("Jump to latest message")
                    }
                }
            }
            
            if isSelecting {
                deleteBar
            } else {
                composerBar
            }
        }
        // Full screen, so the blur also covers the header.
        .fullScreenCover(item: $actionMenuMessage, onDismiss: performPendingMenuAction) { message in
            MessageLongPressOverlay(
                bubbleText: displayText(for: message),
                isFromCurrentUser: isOwn(message),
                timestampLabel: Self.messageMenuTimestamp(for: message.timestamp),
                bubbleFrame: bubbleFrames.frames[message.id] ?? .zero,
                selectedEmoji: ownReaction(to: message),
                canCopy: copyableText(for: message) != nil,
                onDismiss: { setActionMenu(nil) },
                onSelect: { action in
                    pendingMenuAction = (action, message)
                    setActionMenu(nil)
                }
            )
            .presentationBackground(.ultraThinMaterial)
        }
        .sheet(item: $emojiPickerMessage) { message in
            EmojiPickerView(selectedEmoji: ownReaction(to: message)) { emoji in
                react(with: emoji, to: message)
            }
        }
        .alert("Delete messages?", isPresented: $showDeleteConfirmation) {
            Button("Delete for you (\(selectedMessageIds.count))", role: .destructive, action: deleteSelected)
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Messages will be deleted from all your devices but others can still see them.")
        }
        .navigationTitle("")
        .navigationBarBackButtonHidden(isSelecting)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { headerItem }
        .toolbar(.hidden, for: .tabBar)
        .navigationDestination(isPresented: $showProfile) {
            UserProfileView(user: otherUser)
        }
        .onAppear {
            messageManager.isChatOpen = true
        }
        .task {
            await markAsRead()
            startListening()
        }
        .onDisappear {
            messageManager.isChatOpen = false
            messageManager.stopListeningToMessages()
        }
        .alert("Error", isPresented: $showError) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(errorMessage ?? "Something went wrong.")
        }
        .alert(noticeTitle, isPresented: $showsNotice) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(noticeMessage)
        }
        .sheet(isPresented: Binding(
            get: { forwardShareItems != nil },
            set: { isPresented in
                if !isPresented { forwardShareItems = nil }
            }
        )) {
            if let forwardShareItems {
                ActivityShareSheet(items: forwardShareItems)
            }
        }
    }
    
    /// The chat without messages this user deleted.
    private var visibleMessages: [ChatMessage] {
        guard let hidden = messageManager.hiddenMessages[conversationId]?.messageIds, !hidden.isEmpty else {
            return messages
        }
        return messages.filter { !hidden.contains($0.id) }
    }
    
    /// Opens or closes the hold menu without the full-screen slide animation.
    private func setActionMenu(_ message: ChatMessage?) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            actionMenuMessage = message
        }
    }
    
    /// Runs once the menu has closed, because some actions open a sheet or alert.
    private func performPendingMenuAction() {
        guard let (action, message) = pendingMenuAction else { return }
        pendingMenuAction = nil
        
        switch action {
        case .react(let emoji):
            react(with: emoji, to: message)
        case .moreEmojis:
            emojiPickerMessage = message
        case .reply:
            quotedMessage = message
            isComposerFocused = true
        case .forward:
            forwardShareItems = [displayText(for: message)]
        case .copy:
            UIPasteboard.general.string = copyableText(for: message)
        case .deleteForYou:
            isComposerFocused = false
            withAnimation {
                isSelecting = true
                selectedMessageIds = [message.id]
            }
        case .report:
            showNotice(
                title: "Report",
                message: "Reporting is not available yet. No report has been submitted for @\(otherUser.username)."
            )
        case .more:
            showNotice(title: "More Options", message: "More options are not available yet.")
        }
    }
    
    /// The other person's photo and name. Tapping it opens their profile.
    @ToolbarContentBuilder
    private var headerItem: some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: stopSelecting) {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel("Cancel")
            }
        }
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .topBarLeading) { headerButton }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarLeading) { headerButton }
        }
    }
    
    private var headerButton: some View {
        let showsDisplayName = authManager.canViewListening(of: otherUser) && !otherUser.displayName.isEmpty
        return Button {
            showProfile = true
        } label: {
            HStack(spacing: 10) {
                ProfileAvatarView(profileImageUrl: otherUser.profileImageUrl, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(showsDisplayName ? String(otherUser.displayName.prefix(24)) : otherUser.username)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundColor(.primary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                    if showsDisplayName {
                        Text(otherUser.username)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .lineLimit(1)
                // The toolbar otherwise squeezes the name down to "...".
                .fixedSize()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!isSelecting)
        .accessibilityLabel("View \(otherUser.username)'s profile")
    }
    
    private func scrollToLatest(with proxy: ScrollViewProxy, animated: Bool = true) {
        guard let lastMessage = visibleMessages.last else { return }
        withAnimation(animated ? .default : nil) {
            proxy.scrollTo(lastMessage.id, anchor: .bottom)
        }
    }
    
    private func isOwn(_ message: ChatMessage) -> Bool {
        message.senderId == authManager.currentUser?.id
    }
    
    /// True when a date label belongs above this message: at the start of the
    /// chat and after an hour or more of silence.
    private func startsNewSession(at index: Int, in messages: [ChatMessage]) -> Bool {
        guard index > 0 else { return true }
        return messages[index].timestamp.timeIntervalSince(messages[index - 1].timestamp) >= 3600
    }
    
    /// True when the message continues the previous sender's run.
    private func continuesRun(at index: Int, in messages: [ChatMessage]) -> Bool {
        index > 0
            && !startsNewSession(at: index, in: messages)
            && messages[index].senderId == messages[index - 1].senderId
    }
    
    /// "Seen" shows only under the newest message, when it's yours.
    private func isSeen(_ message: ChatMessage, in messages: [ChatMessage]) -> Bool {
        guard isOwn(message), message.id == messages.last?.id,
              let preview = messageManager.conversations.first(where: { $0.id == conversationId }) else {
            return false
        }
        return preview.recipientLastReadAt >= message.timestamp
    }
    
    static func sessionLabel(for date: Date) -> String {
        let calendar = Calendar.current
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(date) { return "Today at \(time)" }
        if calendar.isDateInYesterday(date) { return "Yesterday at \(time)" }
        let isThisYear = calendar.isDate(date, equalTo: Date(), toGranularity: .year)
        let day = isThisYear
            ? date.formatted(.dateTime.month(.abbreviated).day())
            : date.formatted(.dateTime.month(.abbreviated).day().year())
        return "\(day) at \(time)"
    }
    
    private static func messageMenuTimestamp(for date: Date) -> String {
        sessionLabel(for: date).uppercased()
    }
    
    private func messageRow(for message: ChatMessage, at index: Int, in messages: [ChatMessage]) -> some View {
        let isLastInRun = index == messages.count - 1 || !continuesRun(at: index + 1, in: messages)
        let isTight = continuesRun(at: index, in: messages) && message.replyToMessageId == nil
        
        return VStack(spacing: 0) {
            if startsNewSession(at: index, in: messages) {
                Text(Self.sessionLabel(for: message.timestamp))
                    .font(.caption2)
                    .fontWeight(.medium)
                    .textCase(.uppercase)
                    .foregroundColor(.secondary)
                    .padding(.top, 20)
                    .padding(.bottom, 12)
            } else {
                Color.clear.frame(height: isTight ? 3 : 12)
            }
            
            // Own bubbles sit on the right, so they slide left to clear a column
            // for their times. Received bubbles already sit on the left, so they
            // stay put and their times fade in on the open right side.
            ZStack(alignment: .trailing) {
                HStack(alignment: .bottom, spacing: 8) {
                    if isSelecting {
                        let isSelected = selectedMessageIds.contains(message.id)
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 24))
                            .foregroundColor(isSelected ? .primary : .secondary)
                            .padding(.bottom, 6)
                            .accessibilityHidden(true)
                    }
                    if isOwn(message) {
                        Spacer(minLength: isSelecting ? 24 : 64)
                        messageContent(for: message)
                    } else {
                        Group {
                            if isLastInRun {
                                ProfileAvatarView(profileImageUrl: otherUser.profileImageUrl, size: 28)
                            } else {
                                Color.clear
                            }
                        }
                        .frame(width: 28, height: 28)
                        .accessibilityHidden(true)
                        
                        messageContent(for: message)
                        // Room for the time beside a long received message.
                        Spacer(minLength: isSelecting ? 24 : Self.timeRevealWidth)
                    }
                }
                .offset(x: isOwn(message) ? -timeReveal : 0)
                
                if !isSelecting {
                    Text(message.timestamp, format: .dateTime.hour().minute())
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                        .padding(.bottom, 10)
                        .frame(width: Self.timeRevealWidth, alignment: .trailing)
                        .opacity(Double(timeReveal / Self.timeRevealWidth))
                        .offset(x: Self.timeRevealWidth - timeReveal)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            // Room for the badge that hangs below the bubble.
            .padding(.bottom, message.reactions.isEmpty ? 0 : 18)
            .overlay {
                // While selecting, the whole row toggles and nothing else responds.
                if isSelecting {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { toggleSelection(of: message) }
                        .accessibilityElement()
                        .accessibilityLabel(displayText(for: message))
                        .accessibilityAddTraits(
                            selectedMessageIds.contains(message.id) ? [.isButton, .isSelected] : .isButton
                        )
                        .accessibilityAction { toggleSelection(of: message) }
                }
            }
            
            if isSeen(message, in: messages) {
                Text("Seen")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.top, 4)
                    .padding(.trailing, 8)
                    .offset(x: -timeReveal)
            }
        }
    }
    
    /// The bubble, with the message it replies to above it.
    @ViewBuilder
    private func messageContent(for message: ChatMessage) -> some View {
        if let replyToMessageId = message.replyToMessageId {
            let original = visibleMessages.first { $0.id == replyToMessageId }
            VStack(alignment: isOwn(message) ? .trailing : .leading, spacing: 4) {
                Label(replyLabel(for: message, original: original), systemImage: "arrowshape.turn.up.left.fill")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Button {
                    scrollTargetId = original?.id
                } label: {
                    Text(original.map(displayText) ?? "Message unavailable")
                        .font(.subheadline)
                        .italic(original == nil)
                        .foregroundColor(.secondary)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(Color.secondary.opacity(0.35))
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(original == nil)
                .accessibilityHint("Shows the original message")
                messageBubble(for: message)
            }
        } else {
            messageBubble(for: message)
        }
    }
    
    private func replyLabel(for message: ChatMessage, original: ChatMessage?) -> String {
        let sender = isOwn(message) ? "You" : otherUser.username
        guard let original else { return "\(sender) replied" }
        if original.senderId == message.senderId {
            return isOwn(message) ? "You replied to yourself" : "\(sender) replied to themself"
        }
        return isOwn(message) ? "You replied to \(otherUser.username)" : "\(sender) replied to you"
    }
    
    /// Briefly enlarges the original after tapping a quote.
    private func highlight(_ messageId: String) {
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation(.spring(duration: 0.25)) { highlightedMessageId = messageId }
            try? await Task.sleep(for: .milliseconds(500))
            withAnimation(.spring(duration: 0.25)) { highlightedMessageId = nil }
        }
    }
    
    private func toggleSelection(of message: ChatMessage) {
        if selectedMessageIds.remove(message.id) == nil {
            selectedMessageIds.insert(message.id)
        }
    }
    
    private func stopSelecting() {
        withAnimation {
            isSelecting = false
            selectedMessageIds = []
        }
    }
    
    private static let timeRevealWidth: CGFloat = 68
    
    /// Leftward drags slide the messages so their times show on the right.
    /// Mostly vertical drags are left to the scroll view. Releasing snaps back.
    private var timeRevealGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard !isSelecting else { return }
                let sideways = -value.translation.width
                guard sideways > abs(value.translation.height) else { return }
                timeReveal = min(sideways, Self.timeRevealWidth)
            }
            .onEnded { _ in
                guard timeReveal > 0 else { return }
                withAnimation(.spring(duration: 0.28)) { timeReveal = 0 }
            }
    }
    
    private var deleteBar: some View {
        Button("Delete for you (\(selectedMessageIds.count))") {
            showDeleteConfirmation = true
        }
        .fontWeight(.semibold)
        .foregroundColor(selectedMessageIds.isEmpty ? .secondary : .red)
        .disabled(selectedMessageIds.isEmpty)
        .frame(maxWidth: .infinity, minHeight: 60)
    }
    
    private func messageBubble(for message: ChatMessage) -> some View {
        let isFromCurrentUser = isOwn(message)
        
        return Text(displayText(for: message))
            .font(.body)
            .foregroundColor(isFromCurrentUser ? .white : .primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(isFromCurrentUser ? Color.accentColor : Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                bubbleFrames.frames[message.id] = frame
            }
            .scaleEffect(
                highlightedMessageId == message.id ? 1.08 : 1,
                anchor: isFromCurrentUser ? .trailing : .leading
            )
            .onTapGesture(count: 2) {
                react(with: MessageLongPressOverlay.quickEmojis[0], to: message)
            }
            .onLongPressGesture(minimumDuration: 0.35) {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                setActionMenu(message)
            }
            .accessibilityValue(Text(message.timestamp, format: .dateTime.hour().minute()))
            .accessibilityAction(named: "Message options") {
                setActionMenu(message)
            }
            .overlay(alignment: isFromCurrentUser ? .bottomTrailing : .bottomLeading) {
                if !message.reactions.isEmpty {
                    reactionBadge(for: message)
                        .offset(x: isFromCurrentUser ? -8 : 8, y: 18)
                }
            }
    }
    
    /// Tapping the badge removes your own reaction.
    private func reactionBadge(for message: ChatMessage) -> some View {
        let emojis = Set(message.reactions.values).sorted()
        let ownEmoji = ownReaction(to: message)
        return Button {
            if let ownEmoji {
                react(with: ownEmoji, to: message)
            }
        } label: {
            HStack(spacing: 2) {
                Text(emojis.joined())
                if message.reactions.count > emojis.count {
                    Text("\(message.reactions.count)")
                        .foregroundColor(.secondary)
                }
            }
            .font(.caption)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color(.secondarySystemBackground), in: Capsule())
            .overlay(Capsule().stroke(Color(.systemBackground), lineWidth: 2))
        }
        .buttonStyle(.plain)
        .disabled(ownEmoji == nil)
        .accessibilityLabel("Reactions: \(emojis.joined(separator: ", "))")
        .accessibilityHint(ownEmoji == nil ? "" : "Removes your reaction")
    }
    
    private func ownReaction(to message: ChatMessage) -> String? {
        authManager.currentUser?.id.flatMap { message.reactions[$0] }
    }
    
    private func copyableText(for message: ChatMessage) -> String? {
        guard message.contentType == .text else { return nil }
        let text = message.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }
    
    private func deleteSelected() {
        guard let userId = authManager.currentUser?.id else { return }
        let messageIds = selectedMessageIds
        if let quotedMessage, messageIds.contains(quotedMessage.id) {
            self.quotedMessage = nil
        }
        stopSelecting()
        
        Task {
            do {
                try await messageManager.deleteForCurrentUser(
                    messageIds,
                    from: messages,
                    conversationId: conversationId,
                    userId: userId
                )
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }
    
    private func showNotice(title: String, message: String) {
        noticeTitle = title
        noticeMessage = message
        showsNotice = true
    }
    
    /// Choosing the emoji you already used removes it.
    private func react(with emoji: String, to message: ChatMessage) {
        guard let currentUserId = authManager.currentUser?.id,
              let recipientId = otherUser.id else { return }
        let newEmoji = ownReaction(to: message) == emoji ? nil : emoji
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        
        Task {
            do {
                try await messageManager.setReaction(
                    newEmoji,
                    on: message,
                    latestMessage: messages.last,
                    conversationId: conversationId,
                    userId: currentUserId,
                    recipientId: recipientId
                )
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }
    
    private var canSend: Bool {
        !isSending && !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    
    private var composerBar: some View {
        VStack(spacing: 8) {
            if let quotedMessage {
                HStack(spacing: 10) {
                    Rectangle()
                        .fill(Color.accentColor)
                        .frame(width: 3)
                        .cornerRadius(1.5)
                    
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Replying to \(quotedSenderLabel(for: quotedMessage))")
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundColor(.accentColor)
                        Text(displayText(for: quotedMessage))
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }
                    
                    Spacer(minLength: 0)
                    
                    Button {
                        self.quotedMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                            .padding(8)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cancel reply")
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 12)
            }
            
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Message...", text: $draftText, axis: .vertical)
                    .focused($isComposerFocused)
                    .lineLimit(1...5)
                    .padding(.vertical, 11)
                
                if canSend {
                    Button(action: sendMessage) {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 44, height: 32)
                            .background(Color.accentColor, in: Capsule())
                    }
                    .padding(.bottom, 6)
                    .accessibilityLabel("Send")
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 6)
            .background(
                Color(.secondarySystemBackground),
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )
            .padding(.horizontal, 12)
        }
        .padding(.vertical, 8)
    }
    
    private func quotedSenderLabel(for message: ChatMessage) -> String {
        isOwn(message) ? "yourself" : otherUser.username
    }
    
    private func displayText(for message: ChatMessage) -> String {
        switch message.contentType {
        case .text:
            return message.text ?? ""
        case .song:
            return "Sent a song by \(message.songArtist ?? "Unknown Artist")"
        case .playlist:
            return "Sent a playlist: \(message.playlistName ?? "Unknown Playlist")"
        case .reaction:
            return "Reacted \(message.reactionEmoji ?? "") to your message"
        }
    }
    
    private func startListening() {
        messageManager.listenToMessages(conversationId: conversationId) { updatedMessages in
            messages = updatedMessages
            // Also covers new reactions, which don't change the message count.
            Task { await markAsRead() }
        }
    }
    
    private func markAsRead() async {
        guard let currentUserId = authManager.currentUser?.id else { return }
        try? await messageManager.markConversationAsRead(
            conversationId: conversationId,
            userId: currentUserId
        )
    }
    
    private func sendMessage() {
        guard let currentUserId = authManager.currentUser?.id,
              let recipientId = otherUser.id else { return }
        
        let text = draftText
        let repliedMessage = quotedMessage
        draftText = ""
        quotedMessage = nil
        isSending = true
        
        Task {
            do {
                try await messageManager.sendTextMessage(
                    conversationId: conversationId,
                    text: text,
                    senderId: currentUserId,
                    recipientId: recipientId,
                    replyToMessageId: repliedMessage?.id
                )
            } catch {
                draftText = text
                quotedMessage = repliedMessage
                errorMessage = error.localizedDescription
                showError = true
            }
            isSending = false
        }
    }
}

private struct ChatViewport: Equatable {
    let height: CGFloat
    let isNearBottom: Bool
}
