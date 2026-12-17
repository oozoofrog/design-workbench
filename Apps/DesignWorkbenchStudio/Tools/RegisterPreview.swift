#if os(macOS)
import Foundation
import SwiftalPreview

/// Run intentionally from a terminal with trusted local sources. Does not open or run the view.
@main struct RegisterPreview {
    static func main() {
        do { try register() } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }
    private static func register() throws {
        let args = CommandLine.arguments
        guard args.count == 5, let app = Bundle(path: args[1]), let host = app.executableURL else {
            throw PreviewCompiler.Failure("usage: register-preview Studio.app PreviewSDK Project Adapter")
        }
        let root = StudioPreviewService.path(args[3])
        let adapter = URL(fileURLWithPath: args[4], isDirectory: true).resolvingSymlinksInPath()
        let compiler = PreviewCompiler(host: host, modules: URL(fileURLWithPath: args[2]),
                                       output: URL.cachesDirectory.appendingPathComponent("DesignWorkbenchStudio/Previews"))
        let product = try compiler.compile(project: URL(fileURLWithPath: root), adapter: adapter)
        let registration = StudioPreviewService.Registration(project: root, adapter: adapter, product: product)
        let url = StudioPreviewService.file(root)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(registration).write(to: url, options: .atomic)
        print(product.bundle.path)
    }
}
#endif
