#if os(macOS) && canImport(SwiftalPreview)
import AppKit
import SwiftalPreview

/// Only a local registration outside the project can select a compiled preview.
/// A project, session.json, paired device or downloaded source cannot self-register.
@MainActor enum StudioPreviewService {
    struct Registration: Codable, Sendable {
        var project: String
        var adapter: URL
        var product: PreviewCompiler.Product
    }

    nonisolated static func path(_ directory: String) -> String {
        URL(fileURLWithPath: directory).resolvingSymlinksInPath().standardizedFileURL.path
    }

    nonisolated static func file(_ directory: String) -> URL {
        URL.applicationSupportDirectory.appendingPathComponent("DesignWorkbenchStudio/Previews")
            .appendingPathComponent(PreviewModule.sha256(Data(path(directory).utf8)) + ".json")
    }

    nonisolated static func compiler(for app: Bundle = .main) throws -> PreviewCompiler {
        guard let host = app.executableURL, let resources = app.resourceURL else {
            throw PreviewCompiler.Failure("Studio 실행 파일을 찾을 수 없습니다.")
        }
        var sdk = resources.appendingPathComponent("PreviewSDK")
        if !FileManager.default.fileExists(atPath: sdk.path) {
            sdk = app.bundleURL.deletingLastPathComponent()
        }
        guard FileManager.default.fileExists(atPath: sdk.appendingPathComponent("Swiftal.swiftmodule").path) else {
            throw PreviewCompiler.Failure("설치된 Studio에 Swiftal 프리뷰 모듈이 없습니다.")
        }
        return PreviewCompiler(host: host, modules: sdk,
                               output: URL.cachesDirectory.appendingPathComponent("DesignWorkbenchStudio/Previews"))
    }

    nonisolated static func read(_ directory: String) throws -> Registration {
        let config = try JSONDecoder().decode(Registration.self, from: Data(contentsOf: file(directory)))
        guard config.project == path(directory) else { throw PreviewCompiler.Failure("프로젝트 경로가 다릅니다.") }
        return config
    }

    static func isConfigured(_ projectDirectory: String) -> Bool { (try? read(projectDirectory)) != nil }

    static func load(_ projectDirectory: String, refresh: Bool) async throws -> NSViewController {
        let initial = try read(projectDirectory)
        let compiler = try compiler()
        let config = try await background {
            var result = initial
            if refresh {
                result.product = try compiler.compile(project: URL(fileURLWithPath: initial.project), adapter: initial.adapter)
            } else {
                guard try result.product.hostSHA256 == compiler.hostDigest(),
                      FileManager.default.fileExists(atPath: result.product.bundle.path) else {
                    throw PreviewCompiler.Failure("Studio가 바뀌었거나 캐시가 없습니다. 프로젝트를 갱신해 주세요.")
                }
            }
            return result
        }
        try Task.checkCancellation()
        let controller = try PreviewLoader.load(bundle: config.product.bundle, sha256: config.product.sha256)
        if refresh { try JSONEncoder().encode(config).write(to: file(projectDirectory), options: .atomic) }
        return controller
    }

    /// Unregistered source never replaces the project's approved preview on disk.
    static func run(source: String) async throws -> NSViewController {
        let compiler = try compiler()
        let product = try await background { try compiler.compile(source: source) }
        try Task.checkCancellation()
        return try PreviewLoader.load(bundle: product.bundle, sha256: product.sha256)
    }

    private static func background<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        let task = Task.detached(priority: .userInitiated, operation: work)
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
}
#endif
