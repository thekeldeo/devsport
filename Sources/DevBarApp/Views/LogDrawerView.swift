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
                        Text("\(proc.state.rawValue.capitalized) • \(proc.logBuffer.count)/\(SupervisedProcess.defaultLogCapacity) lines")
                            .font(M3Typography.labelSmall)
                            .foregroundStyle(M3Color.onSurfaceVariant)
                    }
                }

                Spacer()

                if let proc = process {
                    Button {
                        store.copyPrepared { [buffer = proc.logBuffer] in buffer.lines.joined(separator: "\n") }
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
                    let buffer = process?.logBuffer ?? LogRingBuffer()
                    if buffer.count == 0 {
                        Text("Waiting for process output...")
                            .font(M3Typography.monoBody)
                            .foregroundStyle(M3Color.onSurfaceVariant)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(M3Spacing.sm)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(buffer.retainedIDs, id: \.self) { index in
                                let line = buffer[lineID: index]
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
                .onChange(of: process?.logBuffer.totalAppendedCount ?? 0, initial: true) { _, newCount in
                    if newCount > 0 {
                        proxy.scrollTo(newCount - 1, anchor: .bottom)
                    }
                }
            }
            .id(process?.startedAt)
            .frame(height: 300)
        }
    }
}
