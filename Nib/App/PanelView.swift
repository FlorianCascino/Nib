import SwiftUI

struct PanelView: View {
    var body: some View {
        VStack(spacing: 16) {
            Text("Hello")
                .font(.title2)
            Button("Quit Nib") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        .padding(24)
        .frame(width: 360, height: 480)
    }
}
