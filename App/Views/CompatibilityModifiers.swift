import SwiftUI

/// Compatibility modifiers so the app targets iOS 15.0 while still taking advantage
/// of iOS 16+ presentation and scroll background APIs when running on newer OS versions.
struct HideScrollBackgroundIfAvailable: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.0, *) {
            content.scrollContentBackground(.hidden)
        } else {
            content
        }
    }
}

struct MediumLargeSheetDetentsIfAvailable: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.0, *) {
            content.presentationDetents([.medium, .large])
        } else {
            content
        }
    }
}
