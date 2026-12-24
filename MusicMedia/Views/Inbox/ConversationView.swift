import SwiftUI

struct ConversationView: View {
    @EnvironmentObject var authManager: AuthManager
    @EnvironmentObject var messageManager: MessageManager
    
    let conversationId: String
    let otherUser: User
    
    @State private var messages: [ChatMessage] = []
    @State private var draftText = ""
    @State private var isSending = false
    @State private var errorMessage: String?
    @State private var showError = false
    
    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(messages) { message in
                            messageBubble(for: message)
                                .id(message.id)
                        }
                    }
                    .padding()
                }
                .onChange(of: messages.count) { _, _ in
                    if let lastMessage = messages.last {
                        withAnimation {
                            proxy.scrollTo(lastMessage.id, anchor: .bottom)
                        }
                    }
                    Task { await markAsRead() }
                }
            }
            
            composerBar
        }
        .navigationTitle(otherUser.username)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await markAsRead()
            startListening()
        }
        .onDisappear {
            messageManager.stopListeningToMessages()
        }
        .alert("Error", isPresented: $showError) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(errorMessage ?? "Something went wrong.")
        }
    }
    
    @ViewBuilder
    private func messageBubble(for message: ChatMessage) -> some View {
        let isFromCurrentUser = message.senderId == authManager.currentUser?.id
        
        HStack {
            if isFromCurrentUser {
                Spacer(minLength: 48)
            }
            
            Text(displayText(for: message))
                .font(.body)
                .foregroundColor(isFromCurrentUser ? .white : .primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(isFromCurrentUser ? Color.accentColor : Color.secondary.opacity(0.15))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            
            if !isFromCurrentUser {
                Spacer(minLength: 48)
            }
        }
    }
    
    private var composerBar: some View {
        HStack(spacing: 12) {
            TextField("Message", text: $draftText, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
            
            Button(action: sendMessage) {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 44, height: 44)
            }
            .disabled(isSending || draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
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
        draftText = ""
        isSending = true
        
        Task {
            do {
                try await messageManager.sendTextMessage(
                    conversationId: conversationId,
                    text: text,
                    senderId: currentUserId,
                    recipientId: recipientId
                )
            } catch {
                draftText = text
                errorMessage = error.localizedDescription
                showError = true
            }
            isSending = false
        }
    }
}
