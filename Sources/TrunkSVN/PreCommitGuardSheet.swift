import SVNKit
import SwiftUI

/// 提交前防呆安检弹窗：拦住残留冲突标记、密钥/本地配置、超大文件与调试打印语句
struct PreCommitGuardSheet: View {
    let issues: [PreCommitIssue]
    let totalCheckedCount: Int
    /// 取消勾选命中的风险文件并返回列表
    let onUncheckRiskyAndReturn: ([String]) -> Void
    /// 跳过命中的风险文件，直接提交其余安全文件
    let onSkipRiskyAndCommit: ([String]) -> Void
    /// 忽略告警强制继续提交
    let onForceCommit: () -> Void
    /// 将某疑似私有配置文件直接移入 ignore-on-commit
    var onMoveToIgnoreOnCommit: ((String) -> Void)?

    @Environment(\.dismiss) private var dismiss

    private var riskyPaths: [String] {
        Array(Set(issues.map(\.path))).sorted()
    }

    private var remainingSafeCount: Int {
        max(0, totalCheckedCount - riskyPaths.count)
    }

    private var hasHighSeverity: Bool {
        issues.contains { $0.severity == .high }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill((hasHighSeverity ? Color.red : Color.orange).opacity(0.16))
                        .frame(width: 40, height: 40)
                    Image(systemName: hasHighSeverity ? "exclamationmark.shield.fill" : "shield.lefthalf.filled")
                        .font(.title2)
                        .foregroundStyle(hasHighSeverity ? .red : .orange)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("提交前防呆安检发现 \(issues.count) 处风险", "Pre-Commit Guard Found \(issues.count) Issue(s)"))
                        .font(.headline)
                    Text(L("涉及 \(riskyPaths.count) 个勾选文件，建议确认后再提交，避免把冲突标记、密钥或大文件误传仓库。",
                           "Affects \(riskyPaths.count) checked file(s). Review before committing to avoid pushing markers, secrets, or huge files."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Divider()

            List(issues) { issue in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: icon(for: issue))
                        .foregroundStyle(color(for: issue))
                        .font(.callout)
                        .frame(width: 18)
                        .padding(.top, 2)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(severityLabel(issue.severity))
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(color(for: issue).opacity(0.16), in: Capsule())
                                .foregroundStyle(color(for: issue))
                            Text(issue.relativePath)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Text(issue.message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if case .sensitiveFile = issue.kind, let onMoveToIgnoreOnCommit {
                        Button(L("移入提交时忽略", "Ignore on Commit")) {
                            onMoveToIgnoreOnCommit(issue.path)
                            dismiss()
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.vertical, 3)
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))

            HStack(spacing: 10) {
                Button(L("取消勾选风险项并返回", "Uncheck Risky & Return")) {
                    let ps = riskyPaths
                    dismiss()
                    onUncheckRiskyAndReturn(ps)
                }
                .controlSize(.regular)

                Spacer()

                Button(L("返回修改", "Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)

                if remainingSafeCount > 0 {
                    Button {
                        let ps = riskyPaths
                        dismiss()
                        onSkipRiskyAndCommit(ps)
                    } label: {
                        Text(L("跳过风险项，提交其余 \(remainingSafeCount) 项", "Commit Other \(remainingSafeCount) Safe Item(s)"))
                    }
                    .buttonStyle(.borderedProminent)
                }

                Button(L("忽略告警，仍然提交", "Commit Anyway"), role: hasHighSeverity ? .destructive : nil) {
                    dismiss()
                    onForceCommit()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(18)
        .frame(width: 680, height: 440)
    }

    private func icon(for issue: PreCommitIssue) -> String {
        switch issue.kind {
        case .conflictMarkers: return "exclamationmark.triangle.fill"
        case .sensitiveFile: return "key.fill"
        case .largeFile: return "externaldrive.fill.badge.exclamationmark"
        case .debugStatements: return "ladybug.fill"
        }
    }

    private func color(for issue: PreCommitIssue) -> Color {
        switch issue.severity {
        case .high: return .red
        case .medium: return .orange
        case .info: return .blue
        }
    }

    private func severityLabel(_ s: PreCommitIssue.Severity) -> String {
        switch s {
        case .high: return L("高危", "High")
        case .medium: return L("体积预警", "Size")
        case .info: return L("提醒", "Note")
        }
    }
}
