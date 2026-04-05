import SwiftUI
import AppKit

struct PopoverView: View {
    @ObservedObject var viewModel: UsageViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            if let err = viewModel.errorMessage {
                errorBanner(err)
            }

            Divider()

            UsageRow(
                title: "Current session",
                subtitle: "5-hour window",
                percent: viewModel.snapshot.sessionPercent,
                resetsAt: viewModel.snapshot.sessionResetAt
            )

            UsageRow(
                title: "Weekly",
                subtitle: "All models",
                percent: viewModel.snapshot.weeklyPercent,
                resetsAt: viewModel.snapshot.weeklyResetAt
            )

            if viewModel.snapshot.weeklyOpusPercent != nil {
                UsageRow(
                    title: "Weekly (Opus)",
                    subtitle: "7-day Opus limit",
                    percent: viewModel.snapshot.weeklyOpusPercent,
                    resetsAt: viewModel.snapshot.weeklyOpusResetAt
                )
            }

            if viewModel.snapshot.extraUsageEnabled,
               let limit = viewModel.snapshot.extraUsageMonthlyLimit {
                let used = viewModel.snapshot.extraUsageUsedCredits ?? 0
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Extra credits").font(.subheadline).fontWeight(.medium)
                            Text("Pay-as-you-go").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(Int(used.rounded())) / \(Int(limit.rounded()))")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    if let pct = viewModel.snapshot.extraUsagePercent {
                        ProgressView(value: min(max(pct / 100, 0), 1))
                            .tint(.blue)
                            .progressViewStyle(.linear)
                    }
                }
            }

            if !viewModel.snapshot.models.isEmpty {
                Divider()
                Text("By model").font(.caption).foregroundStyle(.secondary)
                ForEach(viewModel.snapshot.models) { m in
                    HStack {
                        Text(m.name)
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text("\(Int(m.percent.rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(color(for: m.percent))
                    }
                }
            }

            Divider()
            footer
        }
        .padding(14)
        .frame(width: 300)
    }

    // MARK: - Sub views

    private var header: some View {
        HStack {
            Image(nsImage: ClaudeIcon.menuBarIcon)
                .resizable()
                .frame(width: 20, height: 20)
            Text("Claude Usage")
                .font(.headline)
            Spacer()
            Button {
                viewModel.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .opacity(viewModel.isLoading ? 0.4 : 1.0)
            }
            .buttonStyle(.borderless)
            .disabled(viewModel.isLoading)
            .help("Refresh now")
        }
    }

    private func errorBanner(_ msg: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(msg)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.1)))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Self-measurement: battery / CPU impact of this app.
            // Value is computed once per 120 s tick (see UsageViewModel.refresh),
            // so the popover reads a cached string — no extra work while open.
            HStack(spacing: 4) {
                Image(systemName: viewModel.onBattery ? "battery.75" : "powerplug")
                    .font(.caption2)
                Text(viewModel.powerSummary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                if let last = viewModel.lastUpdated {
                    Text("Updated \(last, style: .relative) ago")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Never updated")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()

                Menu {
                    Button("Show debug log in Finder") {
                        let path = UsageAPI.lastResponseLogPath()
                        NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "")
                    }
                    Button("Copy debug log path") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(UsageAPI.lastResponseLogPath(), forType: .string)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Text("Quit")
                        .font(.caption)
                }
                .keyboardShortcut("q", modifiers: [.command])
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private func color(for p: Double?) -> Color {
        guard let p else { return .secondary }
        if p >= 85 { return .red }
        if p >= 60 { return .yellow }
        return .green
    }
}

struct UsageRow: View {
    let title: String
    let subtitle: String
    let percent: Double?
    let resetsAt: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline).fontWeight(.medium)
                    Text(subtitle).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Text(percent.map { "\(Int($0.rounded()))% used" } ?? "—")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(color(for: percent))
            }
            ProgressView(value: min(max((percent ?? 0) / 100, 0), 1))
                .progressViewStyle(.linear)
                .tint(color(for: percent))
            if let r = resetsAt {
                Text("Resets \(r, style: .relative)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func color(for p: Double?) -> Color {
        guard let p else { return .secondary }
        if p >= 85 { return .red }
        if p >= 60 { return .yellow }
        return .green
    }
}
