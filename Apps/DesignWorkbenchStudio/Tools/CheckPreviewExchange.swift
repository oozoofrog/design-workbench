import Foundation
import SwiftalPreview

/// Runs in a throwaway app containing the same embedded XPC service as Studio.
@main enum CheckPreviewExchange {
    @MainActor static func main() async {
        do {
            let name = "dev.oozoofrog.DesignWorkbenchStudio.PreviewExchange"
            let process = try await PreviewXPC.servicePID(serviceName: name)
            guard process > 0, process != getpid() else { throw CheckFailure.sameProcess }
            let source = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
            let key = try await PreviewXPC.share(source: source, serviceName: name)
            try await Task.sleep(for: .milliseconds(450))
            let restored = try await PreviewXPC.receive(key: key, serviceName: name)
            guard restored == source else { throw CheckFailure.sourceChanged }
            do {
                _ = try await PreviewXPC.receive(key: key, serviceName: name)
                throw CheckFailure.duplicate
            } catch PreviewXPC.Failure.noMatch {}
            print("Host \(getpid()), XPC \(process), \(restored.utf8.count) bytes restored once")
        } catch {
            print(error)
            exit(1)
        }
    }
    enum CheckFailure: Error { case sameProcess, sourceChanged, duplicate }
}
