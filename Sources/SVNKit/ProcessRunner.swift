import Foundation

/// 一次命令执行的结果
public struct ProcessResult: Sendable {
    public var exitCode: Int32
    public var stdout: Data
    public var stderr: Data
    public var stdoutString: String { String(decoding: stdout, as: UTF8.self) }
    public var stderrString: String { String(decoding: stderr, as: UTF8.self) }
}

/// 可取消的句柄：持有正在运行的 Process
public final class ProcessHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    public init() {}

    func attach(_ p: Process) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if cancelled { return false }
        process = p
        return true
    }

    public var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        let p = process
        lock.unlock()
        if let p, p.isRunning {
            // 先发 SIGINT 让 svn 优雅退出（会释放工作副本锁），再兜底 terminate
            p.interrupt()
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
                if p.isRunning { p.terminate() }
            }
        }
    }
}

/// 在后台线程运行外部命令，支持逐行回调、stdin 输入与 Task 级自动取消
public enum ProcessRunner {
    public static func run(
        executable: String,
        arguments: [String],
        environment: [String: String]? = nil,
        currentDirectory: String? = nil,
        stdin: Data? = nil,
        handle: ProcessHandle? = nil,
        onLine: (@Sendable (String, Bool) -> Void)? = nil   // (行内容, 是否 stderr)
    ) async throws -> ProcessResult {
        try Task.checkCancellation()
        let effectiveHandle = handle ?? ProcessHandle()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<ProcessResult, Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    if effectiveHandle.isCancelled || Task.isCancelled {
                        cont.resume(throwing: CancellationError())
                        return
                    }
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: executable)
                    p.arguments = arguments
                    if let environment { p.environment = environment }
                    if let currentDirectory { p.currentDirectoryURL = URL(fileURLWithPath: currentDirectory) }

                    let outPipe = Pipe(), errPipe = Pipe()
                    p.standardOutput = outPipe
                    p.standardError = errPipe
                    let inPipe: Pipe? = stdin != nil ? Pipe() : nil
                    p.standardInput = inPipe ?? FileHandle.nullDevice

                    if !effectiveHandle.attach(p) {
                        cont.resume(throwing: CancellationError())
                        return
                    }
                    do {
                        try p.run()
                    } catch {
                        cont.resume(throwing: SVNError.launchFailed("\(executable): \(error.localizedDescription)"))
                        return
                    }
                    if let inPipe, let stdin {
                        let fh = inPipe.fileHandleForWriting
                        try? fh.write(contentsOf: stdin)
                        try? fh.close()
                    }

                    let group = DispatchGroup()
                    let outBuf = Buffer(), errBuf = Buffer()
                    for (pipe, buf, isErr) in [(outPipe, outBuf, false), (errPipe, errBuf, true)] {
                        group.enter()
                        DispatchQueue.global(qos: .userInitiated).async {
                            let fh = pipe.fileHandleForReading
                            var pending = Data()
                            while true {
                                let chunk = fh.availableData
                                if chunk.isEmpty { break }
                                buf.append(chunk)
                                if let onLine {
                                    pending.append(chunk)
                                    while let nl = pending.firstIndex(of: 0x0A) {
                                        let lineData = pending[pending.startIndex..<nl]
                                        pending.removeSubrange(pending.startIndex...nl)
                                        var s = String(decoding: lineData, as: UTF8.self)
                                        if s.hasSuffix("\r") { s.removeLast() }
                                        onLine(s, isErr)
                                    }
                                }
                            }
                            if let onLine, !pending.isEmpty {
                                onLine(String(decoding: pending, as: UTF8.self), isErr)
                            }
                            group.leave()
                        }
                    }
                    group.wait()
                    p.waitUntilExit()

                    if effectiveHandle.isCancelled {
                        cont.resume(throwing: CancellationError())
                        return
                    }
                    cont.resume(returning: ProcessResult(exitCode: p.terminationStatus, stdout: outBuf.data, stderr: errBuf.data))
                }
            }
        } onCancel: {
            effectiveHandle.cancel()
        }
    }

    private final class Buffer: @unchecked Sendable {
        private let lock = NSLock()
        private var storage = Data()
        func append(_ d: Data) { lock.lock(); storage.append(d); lock.unlock() }
        var data: Data { lock.lock(); defer { lock.unlock() }; return storage }
    }
}
