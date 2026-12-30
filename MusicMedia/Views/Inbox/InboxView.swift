import SwiftUI

private struct ActiveConversation: Identifiable, Hashable {
    let id: String
    let otherUser: User
    
    init(conversationId: String, otherUser: User) {
        self.id = conversationId
        self.otherUser = otherUser
    }
    
    static func == (lhs: ActiveConversation, rhs: ActiveConversation) -> Bool {
        lhs.id == rhs.id
    }
    
    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

struct InboxView: View {
    @EnvironmentObject var authManager: AuthManager
    @EnvironmentObject var messageManager: MessageManager
    
    @State private var showingCompose = false
    @State private var activeConversation: ActiveConversation?
    @State private var errorMessage: String?
    @State private var showError = false
    
    var body: some View {
        NavigationStack {
            List {
                if messageManager.isLoading && messageManager.conversations.isEmpty {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 240)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                } else if messageManager.conversations.isEmpty {
                    ContentUnavailableView(
                        "No Messages",
                        systemImage: "paperplane",
                        description: Text("Start a conversation with a friend.")
                    )
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(messageManager.conversations) { preview in
                        Button {
                            activeConversation = ActiveConversation(
                                conversationId: preview.id,
                                otherUser: preview.otherUser
                            )
                        } label: {
                            ConversationRowView(preview: preview)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .listStyle(.plain)
            .navigationDestination(item: $activeConversation) { conversation in
                ConversationView(
                    conversationId: conversation.id,
                    otherUser: conversation.otherUser
                )
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("Inbox")
                        .font(.title3)
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: { showingCompose = true }) {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel("Compose message")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showingCompose) {
                ComposeConversationView { conversationId, friend in
                    activeConversation = ActiveConversation(
                        conversationId: conversationId,
                        otherUser: friend
                    )
                }
            }
            .alert("Error", isPresented: $showError) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(errorMessage ?? messageManager.errorMessage ?? "Something went wrong.")
            }
            .onChange(of: messageManager.errorMessage) { _, newValue in
                guard let newValue else { return }
                errorMessage = newValue
                showError = true
            }
        }
    }
}
