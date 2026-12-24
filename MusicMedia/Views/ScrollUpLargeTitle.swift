import SwiftUI

struct ScrollUpLargeTitleModifier: ViewModifier {
    let title: String
    
    @State private var showsLargeTitle = false
    @State private var lastOffset: CGFloat = 0
    
    func body(content: Content) -> some View {
        content
            .navigationTitle(showsLargeTitle ? title : "")
            .navigationBarTitleDisplayMode(showsLargeTitle ? .large : .inline)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y
            } action: { _, newOffset in
                let scrollingUp = newOffset < lastOffset - 1
                let scrollingDown = newOffset > lastOffset + 1
                
                if newOffset <= 1 {
                    showsLargeTitle = false
                } else if scrollingUp {
                    showsLargeTitle = true
                } else if scrollingDown {
                    showsLargeTitle = false
                }
                
                lastOffset = newOffset
            }
    }
}

extension View {
    func scrollUpLargeTitle(_ title: String) -> some View {
        modifier(ScrollUpLargeTitleModifier(title: title))
    }
}
