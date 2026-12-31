import AppKit
import Observation
import SVNKit
import SwiftUI

/// 进度窗口里的一行输出（类似 TortoiseSVN 的操作进度对话框）
struct OutputLine: Identifiable {
    let id: Int
    let text: String
    let isError: Bool

    /// 按 svn 输出首字母着色：A 新增 U 更新 D 删除 C 冲突 G 合并
    var color: Color {
        if isError { return .red }
        let t = text
        if t.hasPrefix("C ") || t.contains("Tree conflict") || t.hasPrefix("   C ") { return .orange }
        if t.hasPrefix("A ") || t.hasPrefix("Adding") { return .blue }
        if t.hasPrefix("D ") || t.hasPrefix("Deleting") { return .red }
        if t.hasPrefix("U ") || t.hasPrefix("Sending") { return .primary }
        if t.hasPrefix("G ") { return .green }
        if t.hasPrefix("Committed") || t.hasPrefix("Updated to") || t.hasPrefix("At revision") || t.hasPrefix("Checked out") {
            return .green
        }
        return .secondary
    }
}

@MainActor @Observable
final class RunningOperation: Identifiable {
    let id = UUID()
    let title: String
    var lines: [OutputLine] = []
    var finished = false
    var failed = false
    var summary: String?
    let handle = ProcessHandle()

    init(title: String) { self.title = title }

    func append(_ text: String, isError: Bool) {
        lines.append(OutputLine(id: lines.count, text: text, isError: isError))
    }

    var conflictCount: Int { lines.filter { $0.color == .orange }.count }
}

/// 每个窗口一个：负责执行 svn 操作、显示进度弹窗与错误提示、处理证书信任重试
@MainActor @Observable
final class OperationController {
    var current: RunningOperation?
    var errorMessage: String?
    var busyCount = 0
    var isBusy: Bool { busyCount > 0 }

    private var model: AppModel { .shared }

    /// 长操作：弹出进度窗口并显示实时输出。返回是否成功
    @discardableResult
    func perform(_ title: String,
                 work: @escaping (SVNClient, ProcessHandle, @escaping SVNClient.LineHandler) async throws -> String?) async -> Bool {
        let op = RunningOperation(title: title)
        current = op
        let sink: SVNClient.LineHandler = { line, isErr in
            DispatchQueue.main.async { MainActor.assumeIsolated { op.append(line, isError: isErr) } }
        }
        var ok = false
        while true {
            do {
                let summary = try await work(model.client, op.handle, sink)
                op.summary = summary ?? L("完成", "Done")
                ok = true
            } catch is CancellationError {
                op.summary = L("已取消", "Cancelled")
                op.failed = true
            } catch SVNError.certificateFailed(let host, let msg) {
                if trustCertificate(host: host, message: msg) { continue }
                op.summary = L("证书校验失败", "Certificate verification failed")
                op.failed = true
            } catch {
                op.append(error.localizedDescription, isError: true)
                op.summary = L("失败", "Failed")
                op.failed = true
            }
            break
        }
        // 等待挂起的输出行落地
        await Task.yield()
        op.finished = true
        model.bumpRefresh()
        return ok
    }

    /// 短操作：不弹进度，只在失败时提示
    @discardableResult
    func quick(_ work: @escaping (SVNClient) async throws -> Void) async -> Bool {
        busyCount += 1
        defer { busyCount -= 1 }
        while true {
            do {
                try await work(model.client)
                return true
            } catch is CancellationError {
                return false
            } catch SVNError.certificateFailed(let host, let msg) {
                if trustCertificate(host: host, message: msg) { continue }
                return false
            } catch {
                errorMessage = error.localizedDescription
                return false
            }
        }
    }

    /// 查询类：返回结果，失败时提示
    func fetch<T>(_ work: @escaping (SVNClient) async throws -> T) async -> T? {
        var result: T?
        await quick { c in result = try await work(c) }
        return result
    }

    private func trustCertificate(host: String, message: String) -> Bool {
        guard AuthPrompter.confirm(
            L("服务器证书无法验证", "Server Certificate Unverified"),
            L("\(host)\n\(message)\n\n是否信任该证书并继续？（可在设置中关闭）",
              "\(host)\n\(message)\n\nTrust this certificate and continue? (Can be changed in Settings)"),
            ok: L("信任并继续", "Trust & Continue")
        ) else { return false }
        model.trustServerCert = true
        return true
    }
}

/// 挂在每个窗口根视图上：进度弹窗 + 错误提示
struct OperationChrome: ViewModifier {
    @Bindable var ops: OperationController

    func body(content: Content) -> some View {
        content
            .environment(ops)
            .sheet(item: $ops.current) { op in
                ProgressSheet(op: op) { ops.current = nil }
            }
            .alert(L("操作失败", "Operation Failed"), isPresented: Binding(get: { ops.errorMessage != nil }, set: { if !$0 { ops.errorMessage = nil } })) {
                Button(L("好", "OK")) { ops.errorMessage = nil }
                Button(L("复制错误信息", "Copy Error")) { Shell.copy(ops.errorMessage ?? ""); ops.errorMessage = nil }
            } message: {
                Text(ops.errorMessage ?? "")
            }
    }
}

extension View {
    func operationChrome(_ ops: OperationController) -> some View { modifier(OperationChrome(ops: ops)) }
}

struct ProgressSheet: View {
    let op: RunningOperation
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if !op.finished { ProgressView().controlSize(.small) }
                else {
                    Image(systemName: op.failed ? "xmark.octagon.fill" : (op.conflictCount > 0 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"))
                        .foregroundStyle(op.failed ? .red : (op.conflictCount > 0 ? .orange : .green))
                }
                Text(op.title).font(.headline)
                Spacer()
                if let s = op.summary, op.finished { Text(s).foregroundStyle(.secondary) }
            }
            if op.finished && op.conflictCount > 0 {
                Text(L("有 \(op.conflictCount) 处冲突，请在「变更」列表中右键冲突文件进行解决。",
                       "\(op.conflictCount) conflict(s) detected. Right-click conflicted files in Changes to resolve."))
                    .font(.callout).foregroundStyle(.orange)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(op.lines) { line in
                            Text(line.text)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(line.color)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(line.id)
                        }
                    }
                    .padding(8)
                }
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
                .onChange(of: op.lines.count) { _, n in
                    if n > 0 { proxy.scrollTo(n - 1, anchor: .bottom) }
                }
            }
            HStack {
                Text(L("\(op.lines.count) 行输出", "\(op.lines.count) lines")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L("复制输出", "Copy Output")) { Shell.copy(op.lines.map(\.text).joined(separator: "\n")) }
                if op.finished {
                    Button(L("关闭", "Close"), action: close).keyboardShortcut(.defaultAction)
                } else {
                    Button(L("取消", "Cancel")) { op.handle.cancel() }.keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(16)
        .frame(minWidth: 620, minHeight: 380)
    }
}
