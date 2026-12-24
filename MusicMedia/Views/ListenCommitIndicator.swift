import SwiftUI

struct ListenCommitIndicator: View {
    let isCommitted: Bool
    
    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.caption)
            .foregroundStyle(.green.opacity(0.8))
            .opacity(isCommitted ? 1 : 0)
            .scaleEffect(isCommitted ? 1 : 0.7)
            .accessibilityHidden(!isCommitted)
            .accessibilityLabel("Saved to listening history")
            .animation(.easeOut(duration: 0.22), value: isCommitted)
    }
}

extension View {
    func listenCommitGlow(_ isCommitted: Bool) -> some View {
        modifier(ListenCommitGlowModifier(isCommitted: isCommitted))
    }
}

private struct ListenCommitGlowModifier: ViewModifier {
    let isCommitted: Bool
    @State private var isGlowing = false
    
    func body(content: Content) -> some View {
        content
            .shadow(color: Color.green.opacity(isGlowing ? 0.32 : 0), radius: isGlowing ? 7 : 0)
            .onChange(of: isCommitted) { _, committed in
                guard committed else {
                    isGlowing = false
                    return
                }
                withAnimation(.easeOut(duration: 0.18)) {
                    isGlowing = true
                }
                Task {
                    try? await Task.sleep(for: .milliseconds(700))
                    withAnimation(.easeOut(duration: 0.45)) {
                        isGlowing = false
                    }
                }
            }
    }
}
