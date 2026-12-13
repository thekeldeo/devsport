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
