import SwiftUI

struct RuntimeStatus: View {
    let isRunning: Bool

    var body: some View {
        Label(
            isRunning ? "Running" : "Stopped",
            systemImage: isRunning ? "play.circle.fill" : "stop.circle"
        )
        .labelStyle(.iconOnly)
        .foregroundStyle(isRunning ? Color.green : .secondary)
        .accessibilityLabel(isRunning ? "Running" : "Stopped")
        .help(isRunning ? "Running" : "Stopped")
    }
}
