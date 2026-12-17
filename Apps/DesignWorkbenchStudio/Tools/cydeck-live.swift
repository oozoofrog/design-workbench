import Foundation
import Darwin

/// Send a public meeting link through the paired owner's RemoteSudo inbox.
/// Live view control requires an independent approval of the phone's session key.
let root = URL.applicationSupportDirectory.appendingPathComponent("design-workbench/cydeck-relay")
func file(_ name: String) -> URL { root.appendingPathComponent(name) }
func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data((reason + "\n").utf8))
    exit(1)
}
func atomic(_ name: String, _ text: String) throws {
    let temp = file(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temp) }
    guard FileManager.default.createFile(atPath: temp.path, contents: Data(text.utf8),
                                         attributes: [.posixPermissions: 0o600]),
          rename(temp.path, file(name).path) == 0 else { throw CocoaError(.fileWriteUnknown) }
}
func signal(_ text: String) throws {
    try atomic("cydeck-request", text)
    DistributedNotificationCenter.default().postNotificationName(
        .init("dev.oozoofrog.cydeck.live-request"), object: nil, userInfo: nil, deliverImmediately: true)
}
func wait(_ test: () -> Bool) -> Bool {
    for _ in 0..<120 {
        if test() { return true }
        Thread.sleep(forTimeInterval: 0.1)
    }
    return false
}
func stop() throws {
    try signal("stop")
    try atomic("request", "stop")
}
func local() -> String { (try? String(contentsOf: file("cydeck-status"), encoding: .utf8)) ?? "idle" }
struct State: Decodable { let pid: Int32; let state: String }
struct Invite: Decodable { let ticket, host: String; let port: Int; let expiresAt: Date }
func status() -> State? { try? JSONDecoder().decode(State.self, from: Data(contentsOf: file("status.json"))) }
func invite() -> Invite? {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try? decoder.decode(Invite.self, from: Data(contentsOf: file("invite.json")))
}

var info = stat()
guard lstat(root.path, &info) == 0, info.st_uid == geteuid(), info.st_mode & S_IFMT == S_IFDIR,
      info.st_mode & 0o777 == 0o700 else { fail("Start the relay build of Design Studio first.") }
switch CommandLine.arguments.dropFirst().first {
case "status":
    print("Studio \(status()?.state ?? "unavailable") · Cydeck \(local())")
case "stop":
    try stop()
case "arm", "send":
    guard let previous = status(), kill(previous.pid, 0) == 0 else { fail("Design Studio is offline.") }
    guard !["connected","waiting"].contains(previous.state) else { fail("A request is already active. Use stop before replacing it.") }
    try? FileManager.default.removeItem(at: file("cydeck-status"))
    try atomic("request", "start")
    guard wait({ status()?.state == "waiting" && invite() != nil }),
          let offer = invite(), offer.port == 4751, offer.expiresAt.timeIntervalSinceNow > 240,
          offer.ticket.utf8.count == 64, offer.ticket.allSatisfy({ $0.isHexDigit }),
          offer.host.split(separator: ".").count == 4, offer.host.hasPrefix("100."),
          offer.host.utf8.allSatisfy({ $0 == 46 || (48...57).contains($0) }) else {
        try? stop()
        fail("No private endpoint. Check Design Studio’s Swiftail node.")
    }
    try signal(offer.ticket)
    guard wait({ ["ready", "open-one-view", "failed"].contains(local()) }), local() == "ready" else {
        let reason = local()
        try? stop()
        fail("Cydeck could not arm a single visible view (\(reason)).")
    }
    if CommandLine.arguments[1] == "send" {
        let broker = Process()
        broker.executableURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/remote-sudo")
        broker.arguments = ["auth", "invite", "--provider", "cydeck", "--json"]
        broker.standardOutput = FileHandle.nullDevice
        do { try broker.run() } catch { try? stop(); throw error }
        broker.waitUntilExit()
        guard broker.terminationStatus == 0 else {
            try? stop()
            fail("RemoteSudo did not confirm receipt of the invitation.")
        }
    }
    print("Waiting for one connection until \(offer.expiresAt.formatted()).")
default: fail("Usage: swift cydeck-live.swift arm|send|status|stop")
}
