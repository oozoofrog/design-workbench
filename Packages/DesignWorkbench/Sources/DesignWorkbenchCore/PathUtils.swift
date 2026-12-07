import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// POSIX path helpers mirroring Node's `path` module semantics on macOS.
public enum DWPath {
    /// `path.normalize` for absolute or relative POSIX paths (no filesystem access).
    public static func normalize(_ raw: String) -> String {
        let isAbsolute = raw.hasPrefix("/")
        var stack: [String] = []
        for seg in raw.split(separator: "/", omittingEmptySubsequences: true) {
            if seg == "." { continue }
            if seg == ".." {
                if let last = stack.last, last != ".." {
                    stack.removeLast()
                } else if !isAbsolute {
                    stack.append("..")
                }
                continue
            }
            stack.append(String(seg))
        }
        let joined = stack.joined(separator: "/")
        if isAbsolute { return "/" + joined }
        return joined.isEmpty ? "." : joined
    }

    /// `path.resolve(base, target)`.
    public static func resolve(_ base: String, _ target: String) -> String {
        if target.hasPrefix("/") { return normalize(target) }
        let absBase = base.hasPrefix("/") ? base : join(FileManager.default.currentDirectoryPath, base)
        return normalize(absBase + "/" + target)
    }

    /// `path.resolve(target)` relative to the current working directory.
    public static func resolve(_ target: String) -> String {
        resolve(FileManager.default.currentDirectoryPath, target)
    }

    public static func join(_ parts: String...) -> String {
        join(parts)
    }

    public static func join(_ parts: [String]) -> String {
        normalize(parts.filter { !$0.isEmpty }.joined(separator: "/"))
    }

    /// `path.relative(from, to)` for absolute paths.
    public static func relative(_ from: String, _ to: String) -> String {
        let fromParts = normalize(from).split(separator: "/").map(String.init)
        let toParts = normalize(to).split(separator: "/").map(String.init)
        var common = 0
        while common < fromParts.count, common < toParts.count, fromParts[common] == toParts[common] {
            common += 1
        }
        let ups = Array(repeating: "..", count: fromParts.count - common)
        return (ups + toParts[common...]).joined(separator: "/")
    }

    public static func basename(_ p: String) -> String {
        let trimmed = p.hasSuffix("/") && p.count > 1 ? String(p.dropLast()) : p
        if let idx = trimmed.lastIndex(of: "/") {
            return String(trimmed[trimmed.index(after: idx)...])
        }
        return trimmed
    }

    public static func dirname(_ p: String) -> String {
        let normalized = normalize(p)
        guard let idx = normalized.lastIndex(of: "/") else { return "." }
        if idx == normalized.startIndex { return "/" }
        return String(normalized[..<idx])
    }

    /// `path.extname`.
    public static func extname(_ p: String) -> String {
        let base = basename(p)
        guard let idx = base.lastIndex(of: "."), idx != base.startIndex else { return "" }
        return String(base[idx...])
    }

    /// `path.basename(p, ext)` stem.
    public static func stem(_ p: String) -> String {
        let base = basename(p)
        let ext = extname(base)
        return ext.isEmpty ? base : String(base.dropLast(ext.count))
    }

    /// `fs.realpathSync`; returns nil when the path does not exist.
    public static func realpath(_ p: String) -> String? {
        guard let resolved = Darwin.realpath(p, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Node-style containment check: `rel` is non-empty, not `..`-prefixed and not absolute.
    public static func isInsideDirectory(_ parent: String, _ target: String) -> Bool {
        let rel = relative(parent, target)
        return !rel.isEmpty && !rel.hasPrefix("..") && !rel.hasPrefix("/")
    }

    public static func exists(_ p: String) -> Bool {
        var st = stat()
        return stat(p, &st) == 0
    }

    public static func isDirectory(_ p: String) -> Bool {
        var st = stat()
        guard stat(p, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFDIR
    }

    public static func isRegularFile(_ p: String) -> Bool {
        var st = stat()
        guard stat(p, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFREG
    }

    public static func isExecutableFile(_ p: String) -> Bool {
        isRegularFile(p) && access(p, X_OK) == 0
    }

    /// Modification signature (`mtime` nanoseconds + size) or nil when missing.
    public static func modificationSignature(_ p: String) -> String? {
        var st = stat()
        guard stat(p, &st) == 0 else { return nil }
        return "\(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec):\(st.st_size):\(st.st_ino)"
    }

    public static func homeDirectory() -> String {
        if let home = ProcessInfo.processInfo.environment["HOME"], !home.isEmpty {
            return home
        }
        return NSHomeDirectory()
    }
}

/// File I/O helpers.
public enum DWFile {
    public static func readText(_ p: String) throws -> String {
        let data = try Data(contentsOf: URL(fileURLWithPath: p))
        return String(decoding: data, as: UTF8.self)
    }

    public static func writeText(_ p: String, _ content: String) throws {
        try FileManager.default.createDirectory(
            atPath: DWPath.dirname(p), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: URL(fileURLWithPath: p))
    }

    public static func mkdirp(_ p: String) throws {
        try FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true)
    }
}

/// JavaScript-compatible regular expression helper backed by ICU (`NSRegularExpression`).
public struct JSRegex: @unchecked Sendable {
    let regex: NSRegularExpression

    public init(_ pattern: String, caseInsensitive: Bool = false) {
        // Patterns are compile-time constants; a failure is a programming error.
        // swiftlint:disable:next force_try
        regex = try! NSRegularExpression(
            pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
    }

    /// `regex.test(text)`.
    public func test(_ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// Whole-string match (`/^...$/` without ICU's trailing-newline allowance).
    public func fullMatch(_ text: String) -> Bool {
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, options: [.anchored], range: NSRange(location: 0, length: ns.length))
        else { return false }
        return m.range.location == 0 && m.range.length == ns.length
    }

    /// `text.match(/.../g)` — all matched substrings.
    public func allMatches(_ text: String) -> [String] {
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range)
        }
    }

    /// `text.match(/.../)` — capture groups of the first match (index 0 is the whole match).
    public func firstMatchGroups(_ text: String) -> [String?]? {
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        return (0..<m.numberOfRanges).map { idx in
            let r = m.range(at: idx)
            return r.location == NSNotFound ? nil : ns.substring(with: r)
        }
    }
}
