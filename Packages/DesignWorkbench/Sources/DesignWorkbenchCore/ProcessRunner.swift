#if os(macOS)
import Foundation

/// Wraps a non-`Sendable` reference whose access is externally serialized.
public final class UncheckedBox<T>: @unchecked Sendable {
    public let value: T

    public init(_ value: T) {
        self.value = value
    }
}

public struct ProcessRunResult: Sendable, Equatable {
    public var exitCode: Int32
    public var stdout: String
    public var stderr: String
    public var timedOut: Bool
}

/// `spawnSync` equivalent: runs an executable with captured stdout/stderr and a timeout.
public enum ProcessRunner {
    /// Resolves bare command names through `PATH` (Node `spawn` parity).
    public static func resolveExecutable(_ bin: String) -> String? {
        if bin.contains("/") { return bin }
        let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        for dir in pathEnv.split(separator: ":") {
            let candidate = DWPath.join(String(dir), bin)
            if DWPath.isExecutableFile(candidate) { return candidate }
        }
        return nil
    }

    final class PipeReader: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        private let done = DispatchSemaphore(value: 0)

        init(_ handle: FileHandle) {
            DispatchQueue.global().async {
                let all = handle.readDataToEndOfFile()
                self.lock.lock()
                self.data = all
                self.lock.unlock()
                self.done.signal()
            }
        }

        func wait(timeout: DispatchTime) -> Data {
            _ = done.wait(timeout: timeout)
            lock.lock()
            defer { lock.unlock() }
            return data
        }
    }

    public static func run(
        _ bin: String, _ args: [String], timeout: TimeInterval, environment: [String: String]? = nil
    ) async throws -> ProcessRunResult {
        guard let executable = resolveExecutable(bin) else {
            throw DesignWorkbenchError("spawn \(bin) ENOENT")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        if let environment { process.environment = environment }
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outPipe
        process.standardError = errPipe

        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        try process.run()
        let outReader = PipeReader(outPipe.fileHandleForReading)
        let errReader = PipeReader(errPipe.fileHandleForReading)
        let proc = UncheckedBox(process)

        return await withCheckedContinuation { (cont: CheckedContinuation<ProcessRunResult, Never>) in
            DispatchQueue.global().async {
                var timedOut = false
                if exited.wait(timeout: .now() + timeout) == .timedOut {
                    timedOut = true
                    proc.value.terminate()
                    if exited.wait(timeout: .now() + 2) == .timedOut {
                        kill(proc.value.processIdentifier, SIGKILL)
                        _ = exited.wait(timeout: .now() + 2)
                    }
                }
                let out = outReader.wait(timeout: .now() + 2)
                let err = errReader.wait(timeout: .now() + 2)
                cont.resume(returning: ProcessRunResult(
                    exitCode: timedOut ? -1 : proc.value.terminationStatus,
                    stdout: String(decoding: out, as: UTF8.self),
                    stderr: String(decoding: err, as: UTF8.self),
                    timedOut: timedOut))
            }
        }
    }
}
#endif
