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
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button(action: onClose) {
                    Label("Back", systemImage: "chevron.left")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        if let port = process?.port {
                            Text(":\(String(port))")
                                .font(.system(.subheadline, design: .monospaced, weight: .semibold))
                        }
                        Text(process?.command ?? "Supervised Process")
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                    }
                    if let proc = process {
                        Text("\(proc.state.rawValue.capitalized) • \(proc.logLines.count)/\(SupervisedProcess.defaultLogCapacity) lines")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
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
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Terminal") {
                        store.openInTerminal(workspacePath: proc.workspacePath, command: nil)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            Divider()

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    let lines = process?.logLines ?? []
                    if lines.isEmpty {
                        Text("Waiting for process output...")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                                Text(line.isEmpty ? " " : line)
                                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .id(index)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                    }
                }
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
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
