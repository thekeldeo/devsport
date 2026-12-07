import AppKit
import DevBarCore
import SwiftUI

struct LogDrawerView: View {
    let store: RuntimeStore
    let processID: String
    let onClose: () -> Void

    private var process: SupervisedProcess? {
        store.supervisedProcesses.first { $0.id == processID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: M3Spacing.sm) {
            HStack(spacing: M3Spacing.sm) {
                Button(action: onClose) {
                    Label("Back", systemImage: "chevron.left")
                        .labelStyle(.titleAndIcon)
                }
                .m3Button(.tonal, density: .small)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: M3Spacing.xs) {
                        if let port = process?.port {
                            M3Badge(text: ":\(port)", tone: .primary, isMonospaced: true)
                        }
                        Text(process?.command ?? "Supervised Process")
                            .font(M3Typography.titleSmall)
                            .foregroundStyle(M3Color.onSurface)
                            .lineLimit(1)
                    }
                    if let proc = process {
                        Text("\(proc.state.rawValue.capitalized) • \(proc.logLines.count)/\(SupervisedProcess.defaultLogCapacity) lines")
                            .font(M3Typography.labelSmall)
                            .foregroundStyle(M3Color.onSurfaceVariant)
                    }
                }

                Spacer()

                if let proc = process {
                    Button {
                        copyLogsToClipboard(proc.logLines)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .help("Copy buffered logs")
                    .m3Button(.outlined, density: .small)

                    Button("Terminal") {
                        store.openInTerminal(workspacePath: proc.workspacePath, command: nil)
                    }
                    .m3Button(.outlined, density: .small)
                }
            }

            M3Divider()

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    let lines = process?.logLines ?? []
                    if lines.isEmpty {
                        Text("Waiting for process output...")
                            .font(M3Typography.monoBody)
                            .foregroundStyle(M3Color.onSurfaceVariant)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(M3Spacing.sm)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                                Text(line.isEmpty ? " " : line)
                                    .font(M3Typography.monoBody)
                                    .foregroundStyle(M3Color.onSurface)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .id(index)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(M3Spacing.sm)
                    }
                }
                .background(M3Color.surfaceContainerLowest)
                .clipShape(RoundedRectangle(cornerRadius: M3Shape.medium))
                .overlay(
                    RoundedRectangle(cornerRadius: M3Shape.medium)
                        .strokeBorder(M3Color.outlineVariant.opacity(0.5), lineWidth: 1)
                )
                .onChange(of: process?.logLines.count ?? 0) { _, newCount in
                    if newCount > 0 {
                        proxy.scrollTo(newCount - 1, anchor: .bottom)
                    }
                }
            }
            .frame(height: 300)
        }
    }

    private func copyLogsToClipboard(_ lines: [String]) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(lines.joined(separator: "\n"), forType: .string)
    }
}
