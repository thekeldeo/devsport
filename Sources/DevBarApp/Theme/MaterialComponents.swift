import SwiftUI

// MARK: - M3 Button

enum M3ButtonVariant {
    case filled
    case tonal
    case outlined
    case text
    case destructiveTonal
    case icon
}

enum M3ButtonDensity {
    case mini
    case small
    case regular

    var horizontalPadding: CGFloat {
        switch self {
        case .mini: return 9
        case .small: return 12
        case .regular: return 16
        }
    }

    var verticalPadding: CGFloat {
        switch self {
        case .mini: return 4
        case .small: return 6
        case .regular: return 8
        }
    }

    var iconSide: CGFloat {
        switch self {
        case .mini: return 22
        case .small: return 26
        case .regular: return 32
        }
    }

    var font: Font {
        switch self {
        case .mini: return M3Typography.labelMedium
        case .small: return M3Typography.labelMedium
        case .regular: return M3Typography.labelLarge
        }
    }
}

struct M3ButtonStyle: ButtonStyle {
    let variant: M3ButtonVariant
    let density: M3ButtonDensity

    func makeBody(configuration: Configuration) -> some View {
        M3ButtonBody(
            configuration: configuration,
            variant: variant,
            density: density
        )
    }
}

private struct M3ButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let variant: M3ButtonVariant
    let density: M3ButtonDensity

    @Environment(\.isEnabled) private var isEnabled

    private var foregroundColor: Color {
        if !isEnabled {
            return M3Color.onSurface.opacity(0.38)
        }
        switch variant {
        case .filled:
            return M3Color.onPrimary
        case .tonal:
            return M3Color.onSecondaryContainer
        case .outlined:
            return M3Color.onSurface
        case .text:
            return M3Color.primary
        case .destructiveTonal:
            return M3Color.onErrorContainer
        case .icon:
            return M3Color.onSurfaceVariant
        }
    }

    private var backgroundColor: Color {
        if !isEnabled {
            switch variant {
            case .filled, .tonal, .destructiveTonal:
                return M3Color.onSurface.opacity(0.10)
            case .outlined, .text, .icon:
                return .clear
            }
        }
        switch variant {
        case .filled:
            return M3Color.primary
        case .tonal:
            return M3Color.secondaryContainer
        case .outlined:
            return M3Color.surfaceContainerLowest.opacity(0.5)
        case .text:
            return .clear
        case .destructiveTonal:
            return M3Color.errorContainer
        case .icon:
            return M3Color.surfaceContainerHigh.opacity(configuration.isPressed ? 1.0 : 0.0)
        }
    }

    private var borderColor: Color {
        guard variant == .outlined else { return .clear }
        return isEnabled ? M3Color.outlineVariant : M3Color.outlineVariant.opacity(0.4)
    }

    private var hoverOverlayOpacity: Double {
        guard isEnabled else { return 0 }
        if configuration.isPressed { return 0.14 }
        return 0
    }

    private var hoverOverlayColor: Color {
        switch variant {
        case .filled:
            return M3Color.onPrimary
        case .destructiveTonal:
            return M3Color.onErrorContainer
        case .tonal:
            return M3Color.onSecondaryContainer
        case .outlined, .text, .icon:
            return M3Color.onSurface
        }
    }

    var body: some View {
        Group {
            if variant == .icon {
                configuration.label
                    .font(density.font)
                    .foregroundStyle(foregroundColor)
                    .frame(width: density.iconSide, height: density.iconSide)
                    .background(backgroundColor)
                    .overlay(
                        Circle()
                            .fill(hoverOverlayColor.opacity(hoverOverlayOpacity))
                    )
                    .clipShape(Circle())
                    .contentShape(Circle())
            } else {
                configuration.label
                    .font(density.font)
                    .lineLimit(1)
                    .foregroundStyle(foregroundColor)
                    .padding(.horizontal, density.horizontalPadding)
                    .padding(.vertical, density.verticalPadding)
                    .background(backgroundColor)
                    .overlay(
                        Capsule()
                            .fill(hoverOverlayColor.opacity(hoverOverlayOpacity))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(borderColor, lineWidth: 1)
                    )
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .scaleEffect(configuration.isPressed && isEnabled ? 0.97 : 1.0)
        .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension View {
    func m3Button(_ variant: M3ButtonVariant, density: M3ButtonDensity = .small) -> some View {
        buttonStyle(M3ButtonStyle(variant: variant, density: density))
    }
}

// MARK: - M3 Menu Pill Label

struct M3MenuPillLabel: View {
    let title: String
    var systemImage: String? = nil
    var variant: M3ButtonVariant = .tonal
    var density: M3ButtonDensity = .mini

    private var foregroundColor: Color {
        switch variant {
        case .filled: return M3Color.onPrimary
        case .tonal: return M3Color.onSecondaryContainer
        case .outlined: return M3Color.onSurface
        case .text: return M3Color.primary
        case .destructiveTonal: return M3Color.onErrorContainer
        case .icon: return M3Color.onSurfaceVariant
        }
    }

    private var backgroundColor: Color {
        switch variant {
        case .filled: return M3Color.primary
        case .tonal: return M3Color.secondaryContainer
        case .outlined: return M3Color.surfaceContainerLowest.opacity(0.5)
        case .text, .icon: return .clear
        case .destructiveTonal: return M3Color.errorContainer
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: density == .mini ? 10 : 11, weight: .medium))
            }
            Text(title)
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .semibold))
                .opacity(0.75)
        }
        .font(density.font)
        .lineLimit(1)
        .foregroundStyle(foregroundColor)
        .padding(.horizontal, density.horizontalPadding)
        .padding(.vertical, density.verticalPadding)
        .background(backgroundColor)
        .overlay(
            Capsule()
                .strokeBorder(variant == .outlined ? M3Color.outlineVariant : Color.clear, lineWidth: 1)
        )
        .clipShape(Capsule())
        .fixedSize(horizontal: true, vertical: false)
    }
}

// MARK: - M3 Badge

struct M3Badge: View {
    let text: String
    var tone: M3Tone = .neutral
    var isMonospaced: Bool = false

    var body: some View {
        Text(text)
            .font(isMonospaced ? M3Typography.monoBadge : M3Typography.labelSmall)
            .lineLimit(1)
            .foregroundStyle(tone.onContainer)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tone.container)
            .clipShape(Capsule())
            .fixedSize(horizontal: true, vertical: false)
    }
}

// MARK: - M3 Filter Chip

struct M3FilterChip: View {
    let title: String
    var systemImage: String? = nil
    let isActive: Bool
    var badgeCount: Int? = nil
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if isActive {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 10, weight: .medium))
                }

                Text(title)
                    .font(M3Typography.labelMedium)

                if let badgeCount, badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(M3Typography.monoBadge)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            isActive
                                ? M3Color.onSecondaryContainer.opacity(0.14)
                                : M3Color.surfaceContainerHighest
                        )
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(
                !isEnabled
                    ? M3Color.onSurface.opacity(0.38)
                    : (isActive ? M3Color.onSecondaryContainer : M3Color.onSurfaceVariant)
            )
            .background(
                isActive ? M3Color.secondaryContainer : M3Color.surfaceContainerLow
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isActive ? Color.clear : M3Color.outlineVariant.opacity(isEnabled ? 0.8 : 0.35),
                        lineWidth: 1
                    )
            )
            .clipShape(Capsule())
            .contentShape(Capsule())
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.14), value: isActive)
    }
}

// MARK: - M3 Search Field

struct M3SearchField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(M3Color.onSurfaceVariant)
                .font(.system(size: 11, weight: .medium))

            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(M3Typography.bodySmall)
                .foregroundStyle(M3Color.onSurface)

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(M3Color.onSurfaceVariant)
                        .font(.system(size: 12))
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(M3Color.surfaceContainerHigh)
        .overlay(
            Capsule()
                .strokeBorder(M3Color.outlineVariant.opacity(0.6), lineWidth: 1)
        )
        .clipShape(Capsule())
    }
}

// MARK: - M3 Text Field

struct M3TextField: View {
    let placeholder: String
    @Binding var text: String
    var isMonospaced: Bool = false

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(isMonospaced ? M3Typography.monoBody : M3Typography.bodyMedium)
            .foregroundStyle(M3Color.onSurface)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(M3Color.surfaceContainerLowest)
            .overlay(
                RoundedRectangle(cornerRadius: M3Shape.small)
                    .strokeBorder(M3Color.outlineVariant, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: M3Shape.small))
    }
}

// MARK: - M3 Segmented Control

struct M3SegmentedControl<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isSelected = selection == option
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        selection = option
                    }
                } label: {
                    Text(title(option))
                        .font(M3Typography.labelMedium)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .padding(.horizontal, 8)
                        .foregroundStyle(isSelected ? M3Color.onSecondaryContainer : M3Color.onSurfaceVariant)
                        .background(isSelected ? M3Color.secondaryContainer : Color.clear)
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(M3Color.surfaceContainerHigh)
        .overlay(
            Capsule()
                .strokeBorder(M3Color.outlineVariant.opacity(0.5), lineWidth: 1)
        )
        .clipShape(Capsule())
    }
}

// MARK: - M3 Card

enum M3CardElevation {
    case low
    case standard
    case high

    var backgroundColor: Color {
        switch self {
        case .low: return M3Color.surfaceContainerLow
        case .standard: return M3Color.surfaceContainer
        case .high: return M3Color.surfaceContainerHigh
        }
    }
}

struct M3CardModifier: ViewModifier {
    let elevation: M3CardElevation
    let padding: CGFloat
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(elevation.backgroundColor)
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(M3Color.outlineVariant.opacity(0.45), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }
}

extension View {
    func m3Card(
        elevation: M3CardElevation = .standard,
        padding: CGFloat = M3Spacing.md,
        cornerRadius: CGFloat = M3Shape.medium
    ) -> some View {
        modifier(M3CardModifier(elevation: elevation, padding: padding, cornerRadius: cornerRadius))
    }
}

// MARK: - M3 Banner

struct M3Banner<TrailingAction: View>: View {
    let tone: M3Tone
    let systemImage: String
    let message: String
    var onDismiss: (() -> Void)? = nil
    @ViewBuilder var trailingAction: () -> TrailingAction

    init(
        tone: M3Tone,
        systemImage: String,
        message: String,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder trailingAction: @escaping () -> TrailingAction = { EmptyView() }
    ) {
        self.tone = tone
        self.systemImage = systemImage
        self.message = message
        self.onDismiss = onDismiss
        self.trailingAction = trailingAction
    }

    var body: some View {
        HStack(spacing: M3Spacing.sm) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tone.foreground)

            Text(message)
                .font(M3Typography.bodySmall)
                .foregroundStyle(tone.onContainer)
                .lineLimit(2)

            Spacer(minLength: 4)

            trailingAction()

            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(tone.onContainer.opacity(0.8))
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, M3Spacing.md)
        .padding(.vertical, M3Spacing.sm)
        .background(tone.container)
        .overlay(
            RoundedRectangle(cornerRadius: M3Shape.small)
                .strokeBorder(tone.foreground.opacity(0.25), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: M3Shape.small))
    }
}

// MARK: - M3 Divider

struct M3Divider: View {
    var body: some View {
        Rectangle()
            .fill(M3Color.outlineVariant.opacity(0.45))
            .frame(height: 1)
    }
}

// MARK: - M3 Status Dot

struct M3StatusDot: View {
    let isActive: Bool
    var activeColor: Color = M3Color.success

    var body: some View {
        ZStack {
            if isActive {
                Circle()
                    .fill(activeColor.opacity(0.22))
                    .frame(width: 11, height: 11)
            }
            Circle()
                .fill(isActive ? activeColor : M3Color.outline.opacity(0.5))
                .frame(width: 7, height: 7)
        }
        .frame(width: 11, height: 11)
    }
}

// MARK: - M3 Section Header

struct M3SectionHeader<Accessory: View>: View {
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
        HStack(spacing: M3Spacing.xs) {
            Text(title)
                .font(M3Typography.labelSmall)
                .foregroundStyle(M3Color.onSurfaceVariant)
                .textCase(.uppercase)

            if let count {
                M3Badge(text: "\(count)", tone: .neutral, isMonospaced: true)
            }

            Spacer(minLength: 4)

            accessory()
        }
    }
}

// MARK: - M3 Flow Layout

struct M3FlowLayout: Layout {
    var horizontalSpacing: CGFloat = M3Spacing.xs
    var verticalSpacing: CGFloat = M3Spacing.xs

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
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
        let finalHeight = subviews.isEmpty ? 0 : currentY + rowHeight
        return CGSize(
            width: proposal.width ?? totalWidth,
            height: finalHeight
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = bounds.width
        var rows: [[(subview: LayoutSubview, size: CGSize)]] = [[]]
        var rowWidths: [CGFloat] = [0]
        var rowHeights: [CGFloat] = [0]

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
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
