import SwiftUI

/// A vertical scroll view. Debug pictures made with `--shot` cannot draw one, so there the content
/// stands unscrolled, cut off at the bottom as the window would cut it.
struct PageScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        #if DEBUG
        if LaunchOptions.value("--shot") != nil {
            Color.clear.overlay(alignment: .top) { content }.clipped()
        } else {
            ScrollView { content }
        }
        #else
        ScrollView { content }
        #endif
    }
}
