import AppKit
import DevBarCore
import SwiftUI

struct RuntimeNotice<TrailingAction: View>: View {
    let color: Color
    let systemImage: String
    let message: String
    var onDismiss: (() -> Void)? = nil
    @ViewBuilder var trailingAction: () -> TrailingAction

    init(
        color: Color,
        systemImage: String,
        message: String,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder trailingAction: @escaping () -> TrailingAction = { EmptyView() }
    ) {
        self.color = color
        self.systemImage = systemImage
        self.message = message
        self.onDismiss = onDismiss
        self.trailingAction = trailingAction
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color)

            Text(message)
                .font(.callout)
                .foregroundStyle(.primary)
                .lineLimit(2)

            Spacer(minLength: 4)

            trailingAction()

            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.primary.opacity(0.8))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Dismiss")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

struct RuntimeSectionHeader<Accessory: View>: View {
    let title: String
    var count: Int? = nil
    @ViewBuilder var accessory: () -> Accessory

    init(
        _ title: String,
        count: Int? = nil,
        @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() }
    ) {
        self.title = title
        self.count = count
        self.accessory = accessory
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fontWeight(.semibold)

            if let count {
                Text("\(count)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            accessory()
        }
    }
}

// MARK: - Wrapping layout

struct WrappingLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    private func fittedSize(of subview: LayoutSubview, within width: CGFloat) -> CGSize {
        let ideal = subview.sizeThatFits(.unspecified)
        guard width.isFinite, width > 0, ideal.width > width else { return ideal }
        return subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        if let proposedWidth = proposal.width, proposedWidth <= 0 {
            let minRowHeight = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
            return CGSize(width: 0, height: minRowHeight)
        }
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = fittedSize(of: subview, within: maxWidth)
            if currentX > 0 && currentX + size.width > maxWidth {
                totalWidth = max(totalWidth, currentX - horizontalSpacing)
                currentX = 0
                currentY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            currentX += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }

        if currentX > 0 {
            totalWidth = max(totalWidth, currentX - horizontalSpacing)
        }
        let finalHeight = currentY + rowHeight
        let resolvedWidth: CGFloat
        if let proposedWidth = proposal.width, proposedWidth.isFinite {
            resolvedWidth = proposedWidth
        } else {
            resolvedWidth = totalWidth
        }
        return CGSize(
            width: resolvedWidth,
            height: finalHeight
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty, bounds.width > 0 else { return }
        let maxWidth = bounds.width
        var rows: [[(subview: LayoutSubview, size: CGSize)]] = [[]]
        var rowWidths: [CGFloat] = [0]
        var rowHeights: [CGFloat] = [0]

        for subview in subviews {
            let size = fittedSize(of: subview, within: maxWidth)
            let lastIdx = rows.count - 1
            let nextWidth = rowWidths[lastIdx] == 0
                ? size.width
                : rowWidths[lastIdx] + horizontalSpacing + size.width
            if rowWidths[lastIdx] > 0 && nextWidth > maxWidth {
                rows.append([(subview, size)])
                rowWidths.append(size.width)
                rowHeights.append(size.height)
            } else {
                rows[lastIdx].append((subview, size))
                rowWidths[lastIdx] = nextWidth
                rowHeights[lastIdx] = max(rowHeights[lastIdx], size.height)
            }
        }

        var y = bounds.minY
        for (rowIdx, row) in rows.enumerated() {
            let rowHeight = rowHeights[rowIdx]
            var x = bounds.minX
            for (subview, size) in row {
                let itemY = y + (rowHeight - size.height) * 0.5
                subview.place(
                    at: CGPoint(x: x, y: itemY),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(size)
                )
                x += size.width + horizontalSpacing
            }
            y += rowHeight + verticalSpacing
        }
    }
}

// MARK: - Hover Cursor & Row Highlight Modifiers

@MainActor
final class HoverCursorCoordinator {
    static let shared = HoverCursorCoordinator()
    private var activeCount: Int = 0

    func pushPointingHand() {
        activeCount += 1
        NSCursor.pointingHand.set()
    }

    func popPointingHand() {
        activeCount = max(0, activeCount - 1)
        if activeCount == 0 {
            NSCursor.arrow.set()
        } else {
            NSCursor.pointingHand.set()
        }
    }
}

private final class HoverCursorState: ObservableObject {
    var isActivelyHovered = false
}

private struct PointingHandHoverModifier: ViewModifier {
    let enabled: Bool
    @StateObject private var hoverState = HoverCursorState()

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                updateHover(hovering && enabled)
            }
            .onChange(of: enabled) { _, newEnabled in
                if !newEnabled {
                    updateHover(false)
                }
            }
            .onDisappear {
                updateHover(false)
            }
    }

    private func updateHover(_ next: Bool) {
        guard next != hoverState.isActivelyHovered else { return }
        hoverState.isActivelyHovered = next
        if next {
            HoverCursorCoordinator.shared.pushPointingHand()
        } else {
            HoverCursorCoordinator.shared.popPointingHand()
        }
    }
}

private final class HoverHighlightState: ObservableObject {
    @Published var isHovered = false
}

private struct RuntimeHoverHighlightModifier: ViewModifier {
    let cornerRadius: CGFloat
    let isEnabled: Bool
    let isSelected: Bool

    @StateObject private var highlightState = HoverHighlightState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.primary.opacity(highlightState.isHovered && isEnabled && !isSelected ? 0.06 : 0))
            )
            .onHover { hovering in
                let next = hovering && isEnabled
                if reduceMotion {
                    highlightState.isHovered = next
                } else {
                    withAnimation(.easeInOut(duration: 0.12)) {
                        highlightState.isHovered = next
                    }
                }
            }
            .onChange(of: isEnabled) { _, newEnabled in
                if !newEnabled {
                    highlightState.isHovered = false
                }
            }
            .onDisappear {
                highlightState.isHovered = false
            }
    }
}

extension View {
    func pointingHandOnHover(_ enabled: Bool = true) -> some View {
        modifier(PointingHandHoverModifier(enabled: enabled))
    }

    func runtimeHoverHighlight(
        cornerRadius: CGFloat = 6,
        isEnabled: Bool = true,
        isSelected: Bool = false
    ) -> some View {
        modifier(
            RuntimeHoverHighlightModifier(
                cornerRadius: cornerRadius,
                isEnabled: isEnabled,
                isSelected: isSelected
            )
        )
    }
}

// MARK: - Animated Refresh Icon

private final class RefreshAnimationState: ObservableObject {
    @Published var angle: Double = 0
    @Published var pulseOpacity: Double = 1.0
}

struct AnimatedRefreshIcon: View {
    let isRefreshing: Bool
    var size: CGFloat = 12
    var weight: Font.Weight = .medium

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var animState = RefreshAnimationState()

    var body: some View {
        Image(systemName: "arrow.clockwise")
            .font(.system(size: size, weight: weight))
            .rotationEffect(.degrees(reduceMotion ? 0 : animState.angle))
            .opacity(reduceMotion ? animState.pulseOpacity : 1.0)
            .task(id: isRefreshing) {
                if !isRefreshing {
                    if animState.pulseOpacity != 1.0 {
                        withAnimation(.easeOut(duration: 0.15)) {
                            animState.pulseOpacity = 1.0
                        }
                    }
                    return
                }

                if reduceMotion {
                    var dim = true
                    while !Task.isCancelled && isRefreshing {
                        withAnimation(.easeInOut(duration: 0.55)) {
                            animState.pulseOpacity = dim ? 0.45 : 1.0
                        }
                        dim.toggle()
                        try? await Task.sleep(for: .milliseconds(550))
                    }
                    animState.pulseOpacity = 1.0
                } else {
                    while !Task.isCancelled && isRefreshing {
                        withAnimation(.linear(duration: 0.75)) {
                            animState.angle += 360
                        }
                        try? await Task.sleep(for: .milliseconds(750))
                    }
                }
            }
    }
}

// MARK: - Process & Database Icon View

struct ProcessIconView: View {
    let kind: ProcessIconKind
    var size: CGFloat = 16
    var isDimmed: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    init(kind: ProcessIconKind, size: CGFloat = 16, isDimmed: Bool = false) {
        self.kind = kind
        self.size = size
        self.isDimmed = isDimmed
    }

    init(
        command: String? = nil,
        processName: String? = nil,
        executablePath: String? = nil,
        composeServiceName: String? = nil,
        isDocker: Bool = false,
        size: CGFloat = 16,
        isDimmed: Bool = false
    ) {
        self.kind = ProcessIconResolver.resolve(
            command: command,
            processName: processName,
            executablePath: executablePath,
            composeServiceName: composeServiceName,
            isDocker: isDocker
        )
        self.size = size
        self.isDimmed = isDimmed
    }

    var body: some View {
        iconContent
            .frame(width: size, height: size)
            .opacity(isDimmed ? 0.65 : 1.0)
            .accessibilityLabel(kind.accessibilityLabel)
    }

    @ViewBuilder
    private var iconContent: some View {
        switch kind {
        case .node:
            hexagonBadge(text: "N", fill: Color(red: 0.22, green: 0.55, blue: 0.24), foreground: .white)
        case .bun:
            circleBadge(text: "Bn", fill: Color(red: 0.88, green: 0.72, blue: 0.50), foreground: Color(red: 0.14, green: 0.11, blue: 0.08))
        case .deno:
            circleBadge(text: "Dn", fill: Color.primary, foreground: Color(nsColor: .windowBackgroundColor))
        case .python:
            splitToneBadge(
                text: "Py",
                topFill: Color(red: 0.21, green: 0.45, blue: 0.68),
                bottomFill: Color(red: 0.92, green: 0.72, blue: 0.22),
                foreground: .white
            )
        case .go:
            roundedBadge(text: "Go", fill: Color(red: 0.00, green: 0.68, blue: 0.84), foreground: .white)
        case .java:
            symbolBadge(systemName: "cup.and.saucer.fill", fill: Color(red: 0.85, green: 0.36, blue: 0.14), foreground: .white)
        case .rust:
            symbolBadge(systemName: "gearshape.fill", fill: Color(red: 0.76, green: 0.31, blue: 0.12), foreground: .white)
        case .ruby:
            diamondBadge(text: "Rb", fill: Color(red: 0.78, green: 0.13, blue: 0.18), foreground: .white)
        case .php:
            roundedBadge(text: "php", fill: Color(red: 0.39, green: 0.42, blue: 0.71), foreground: .white)
        case .dotnet:
            roundedBadge(text: ".N", fill: Color(red: 0.38, green: 0.22, blue: 0.74), foreground: .white)
        case .elixir:
            symbolBadge(systemName: "drop.fill", fill: Color(red: 0.44, green: 0.22, blue: 0.58), foreground: .white)

        case .npm:
            roundedBadge(text: "np", fill: Color(red: 0.80, green: 0.18, blue: 0.18), foreground: .white)
        case .pnpm:
            roundedBadge(text: "pn", fill: Color(red: 0.92, green: 0.56, blue: 0.10), foreground: .white)
        case .yarn:
            circleBadge(text: "Yn", fill: Color(red: 0.18, green: 0.54, blue: 0.76), foreground: .white)

        case .vite:
            symbolBadge(systemName: "bolt.fill", fill: Color(red: 0.48, green: 0.26, blue: 0.88), foreground: Color(red: 1.0, green: 0.86, blue: 0.24))
        case .nextjs:
            circleBadge(text: "NX", fill: Color.primary, foreground: Color(nsColor: .windowBackgroundColor))
        case .webpack:
            symbolBadge(systemName: "cube.fill", fill: Color(red: 0.14, green: 0.52, blue: 0.84), foreground: .white)
        case .esbuild:
            symbolBadge(systemName: "bolt.circle.fill", fill: Color(red: 0.96, green: 0.76, blue: 0.16), foreground: Color(red: 0.14, green: 0.12, blue: 0.06))

        case .postgres:
            databaseBadge(text: "PG", fill: Color(red: 0.20, green: 0.42, blue: 0.64))
        case .mysql:
            databaseBadge(text: "My", fill: Color(red: 0.06, green: 0.48, blue: 0.56))
        case .mongodb:
            symbolBadge(systemName: "leaf.fill", fill: Color(red: 0.16, green: 0.58, blue: 0.28), foreground: .white)
        case .redis:
            databaseBadge(text: "Rd", fill: Color(red: 0.78, green: 0.18, blue: 0.16))
        case .clickhouse:
            symbolBadge(systemName: "chart.bar.fill", fill: Color(red: 0.94, green: 0.72, blue: 0.12), foreground: Color(red: 0.16, green: 0.12, blue: 0.04))
        case .minio:
            databaseBadge(text: "MO", fill: Color(red: 0.76, green: 0.16, blue: 0.34))

        case .docker:
            Image(systemName: "shippingbox.fill")
                .font(.system(size: size * 0.82, weight: .medium))
                .foregroundStyle(Color.teal)
        case .nginx:
            hexagonBadge(text: "Ng", fill: Color(red: 0.04, green: 0.58, blue: 0.28), foreground: .white)
        case .caddy:
            symbolBadge(systemName: "lock.shield.fill", fill: Color(red: 0.12, green: 0.58, blue: 0.44), foreground: .white)
        case .traefik:
            symbolBadge(systemName: "arrow.triangle.branch", fill: Color(red: 0.14, green: 0.58, blue: 0.68), foreground: .white)
        case .tunnel:
            symbolBadge(systemName: "point.3.connected.trianglepath.dotted", fill: Color(red: 0.36, green: 0.34, blue: 0.78), foreground: .white)
        case .kubernetes:
            symbolBadge(systemName: "circle.hexagongrid.fill", fill: Color(red: 0.20, green: 0.42, blue: 0.88), foreground: .white)

        case .app:
            Image(systemName: "macwindow")
                .font(.system(size: size * 0.82, weight: .medium))
                .foregroundStyle(Color.secondary)
        case .terminal:
            Image(systemName: "terminal.fill")
                .font(.system(size: size * 0.78, weight: .medium))
                .foregroundStyle(colorScheme == .dark ? Color.secondary : Color.primary.opacity(0.75))
        }
    }

    private func roundedBadge(text: String, fill: Color, foreground: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(fill)
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.6)
            monogramText(text, foreground: foreground)
        }
    }

    private func circleBadge(text: String, fill: Color, foreground: Color) -> some View {
        ZStack {
            Circle()
                .fill(fill)
            Circle()
                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.6)
            monogramText(text, foreground: foreground)
        }
    }

    private func hexagonBadge(text: String, fill: Color, foreground: Color) -> some View {
        ZStack {
            HexagonShape()
                .fill(fill)
            HexagonShape()
                .stroke(Color.primary.opacity(0.16), lineWidth: 0.6)
            monogramText(text, foreground: foreground)
        }
    }

    private func diamondBadge(text: String, fill: Color, foreground: Color) -> some View {
        ZStack {
            DiamondShape()
                .fill(fill)
            DiamondShape()
                .stroke(Color.primary.opacity(0.16), lineWidth: 0.6)
            monogramText(text, foreground: foreground)
        }
    }

    private func splitToneBadge(text: String, topFill: Color, bottomFill: Color, foreground: Color) -> some View {
        ZStack {
            VStack(spacing: 0) {
                topFill
                bottomFill
            }
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.6)
            monogramText(text, foreground: foreground)
                .shadow(color: Color.black.opacity(0.35), radius: 0.5, x: 0, y: 0.5)
        }
    }

    private func databaseBadge(text: String, fill: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .fill(fill)
            VStack(spacing: 0) {
                Capsule()
                    .fill(Color.white.opacity(0.28))
                    .frame(width: size * 0.62, height: max(1.5, size * 0.11))
                    .padding(.top, max(1.5, size * 0.1))
                Spacer(minLength: 0)
            }
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.6)
            monogramText(text, foreground: .white)
                .padding(.top, size * 0.12)
        }
    }

    private func symbolBadge(systemName: String, fill: Color, foreground: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(fill)
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.6)
            Image(systemName: systemName)
                .font(.system(size: size * 0.54, weight: .bold))
                .foregroundStyle(foreground)
        }
    }

    private func monogramText(_ text: String, foreground: Color) -> some View {
        Text(text)
            .font(.system(size: size * (text.count >= 3 ? 0.36 : 0.46), weight: .heavy, design: .rounded))
            .foregroundStyle(foreground)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }
}

private struct HexagonShape: Shape {
    func path(in rect: CGRect) -> Path {
        let cx = rect.midX
        let cy = rect.midY
        let rx = rect.width * 0.48
        let ry = rect.height * 0.48
        var path = Path()
        for i in 0..<6 {
            let angle = (CGFloat(i) * .pi / 3.0) - (.pi / 2.0)
            let pt = CGPoint(x: cx + cos(angle) * rx, y: cy + sin(angle) * ry)
            if i == 0 {
                path.move(to: pt)
            } else {
                path.addLine(to: pt)
            }
        }
        path.closeSubpath()
        return path
    }
}

private struct DiamondShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY + 0.5))
        path.addLine(to: CGPoint(x: rect.maxX - 0.5, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - 0.5))
        path.addLine(to: CGPoint(x: rect.minX + 0.5, y: rect.midY))
        path.closeSubpath()
        return path
    }
}
