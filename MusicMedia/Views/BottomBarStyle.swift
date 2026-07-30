import SwiftUI

enum BottomBarMetrics {
    static let horizontalInset: CGFloat = 16
    static let barSpacing: CGFloat = 8
    static let tabBarContentHeight: CGFloat = 49
}

struct LiquidGlassCapsuleStyle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular, in: .capsule)
        } else {
            content
                .background {
                    Capsule(style: .continuous)
                        .fill(.ultraThinMaterial)
                }
        }
    }
}

extension View {
    func liquidGlassCapsuleStyle() -> some View {
        modifier(LiquidGlassCapsuleStyle())
    }
}
