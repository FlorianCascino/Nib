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

/// The status item: monochrome mascot plus any module accessory (e.g. timer mm:ss).
struct MenuBarLabel: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 4) {
            Image(nsImage: MenuBarSpriteRenderer.image(for: model.mascot.menuBarFrame))
            ForEach(model.registry.enabledModules, id: \.id) { module in
                if let accessory = module.menuBarAccessory {
                    accessory
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Nib")
    }
}

#if DEBUG
#Preview("All states") {
    let states = MascotState.allCases
    return VStack(alignment: .leading, spacing: 12) {
        ForEach(states, id: \.self) { state in
            HStack(spacing: 12) {
                ForEach(Array(MascotArt.sprite(for: state).frames.enumerated()), id: \.offset) { _, frame in
                    SpriteView(frame: frame, pixelSize: 3)
                }
                Image(nsImage: MenuBarSpriteRenderer.image(for: MascotArt.stillFrame(for: state)))
                Text(state.rawValue).font(.caption)
            }
        }
    }
    .padding()
}
#endif
