import DevBarCore
import SwiftUI

private final class PulseAnimationState: ObservableObject {
    @Published var isPulsed = false
}

struct RuntimeStatus: View {
    let state: RuntimeDisplayState
    var showTransitionLabel: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var pulseState = PulseAnimationState()

    init(state: RuntimeDisplayState, showTransitionLabel: Bool = false) {
        self.state = state
        self.showTransitionLabel = showTransitionLabel
    }

    init(isRunning: Bool) {
        self.state = isRunning ? .running : .stopped
        self.showTransitionLabel = false
    }

    var body: some View {
        HStack(spacing: 4) {
            Label(state.accessibilityLabel, systemImage: symbolName)
                .labelStyle(.iconOnly)
                .foregroundStyle(tintColor)
                .opacity(iconOpacity)
                .scaleEffect(iconScale)

            if showTransitionLabel, let transitionText = state.compactTransitionLabel {
                Text(transitionText)
                    .font(.caption)
                    .foregroundStyle(tintColor)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(state.compactTransitionLabel ?? state.accessibilityLabel)
        .help(state.compactTransitionLabel ?? state.accessibilityLabel)
        .task(id: state) {
            guard state.isTransitioning else {
                pulseState.isPulsed = false
                return
            }
            guard !reduceMotion else {
                pulseState.isPulsed = false
                return
            }
            var next = true
            while !Task.isCancelled && state.isTransitioning {
                withAnimation(.easeInOut(duration: 0.55)) {
                    pulseState.isPulsed = next
                }
                next.toggle()
                try? await Task.sleep(for: .milliseconds(550))
            }
            pulseState.isPulsed = false
        }
    }

    private var symbolName: String {
        switch state {
        case .running, .starting:
            return "play.circle.fill"
        case .stopped:
            return "stop.circle"
        case .stopping:
            return "stop.circle.fill"
        case .updating:
            return "arrow.clockwise.circle.fill"
        }
    }

    private var tintColor: Color {
        switch state {
        case .running:
            return .green
        case .stopped:
            return .secondary
        case .starting, .updating:
            return .accentColor
        case .stopping:
            return .orange
        }
    }

    private var iconOpacity: Double {
        guard state.isTransitioning else { return 1.0 }
        if reduceMotion { return 0.85 }
        return pulseState.isPulsed ? 0.35 : 1.0
    }

    private var iconScale: CGFloat {
        guard state.isTransitioning, !reduceMotion else { return 1.0 }
        return pulseState.isPulsed ? 0.92 : 1.0
    }
}
