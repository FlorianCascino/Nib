import SwiftUI

/// The animated mascot at 32×32 pt for the panel and windows.
struct MascotView: View {
    let controller: MascotController
    var pixelSize: CGFloat = 2

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        SpriteView(frame: controller.frame, pixelSize: pixelSize,
                   palette: contrast == .increased ? .highContrast : .nib)
            .accessibilityElement()
            .accessibilityLabel("Nib, \(controller.state.spokenDescription)")
    }
}

#if DEBUG
// #Preview blocks removed: the PreviewsMacros plugin is not available to `swift build`.
#endif
