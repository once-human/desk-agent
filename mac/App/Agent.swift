import SwiftUI

/// Everything goes through the desk-agent command, so the app follows the same
/// rules and checks as the command line. It sends nothing itself.
@MainActor final class Agent: ObservableObject {
    struct State: Decodable {
        struct Sample: Decodable {
            struct App: Decodable { var name, category: String }
            struct Site: Decodable { var name: String }
            struct Media: Decodable { var source, state: String; var title, artist: String? }
            var active: Bool; var idleS: Int?; var app: App?; var site: Site?; var repo: String?
            var claude: Bool?; var media: Media?; var call: Bool?
        }
        struct Send: Decodable { var result: String; var queued: Int; var lastOK: String }
        var running: Bool; var paused: Bool?; var `private`: Bool?; var sample: Sample?
        var send: Send?; var endpointHost: String?; var browsers: [String]?
    }
    struct Check: Decodable, Identifiable { var name, level, detail: String; var id: String { name } }
    struct Row: Decodable, Identifiable {
        var host, `class`: String?; var name, category, source: String; var hide: Bool?; var count: Int?
        var id: String { host ?? `class` ?? "" }
    }
    struct Library: Decodable { var rows: [Row]; var categories: [String] }
    struct Settings: Decodable {
        struct Values: Decodable { var `private`, battery: Bool; var push_mode: String; var active_window_s: Int; var hide_repos: [String]? }
        var values: Values
    }

    @Published var state: State?
    @Published var json = ""
    @Published var checks: [Check] = []
    @Published var settings: Settings.Values?
    @Published var library = Library(rows: [], categories: [])
    @Published var problem: String?

    nonisolated static let bin = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/bin/desk-agent").path
    nonisolated static let service = "in.onkaryaglewad.desk-agent"

    nonisolated static func exec(_ tool: String, _ args: [String], input: String? = nil) async -> (out: Data, err: String, ok: Bool) {
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                let p = Process(), out = Pipe(), err = Pipe(), inp = Pipe()
                p.executableURL = URL(filePath: tool); p.arguments = args
                p.standardOutput = out; p.standardError = err; p.standardInput = inp
                do { try p.run() } catch { return done.resume(returning: (Data(), "desk-agent isn't installed. Run install.sh in its folder.", false)) }
                if let input { try? inp.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
                try? inp.fileHandleForWriting.close()
                let o = out.fileHandleForReading.readDataToEndOfFile(), e = err.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                done.resume(returning: (o, String(decoding: e, as: UTF8.self), p.terminationStatus == 0))
            }
        }
    }
    private func read<T: Decodable>(_ type: T.Type, _ args: String...) async -> T? {
        try? JSONDecoder().decode(type, from: await Self.exec(Self.bin, args).out)
    }
    /// Runs a command that changes something and shows why if it was refused.
    func run(_ args: [String], input: String? = nil) async {
        let r = await Self.exec(Self.bin, args, input: input)
        problem = r.ok ? nil : r.err.replacingOccurrences(of: "desk-agent: ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        await refresh()
    }
    func refresh() async {
        let r = await Self.exec(Self.bin, ["status", "--json"])
        if !r.ok && r.out.isEmpty { problem = r.err }
        state = try? JSONDecoder().decode(State.self, from: r.out)
        if let o = try? JSONSerialization.jsonObject(with: r.out) as? [String: Any], let s = o["sample"] as? [String: Any],
           let d = try? JSONSerialization.data(withJSONObject: s, options: [.prettyPrinted, .sortedKeys]) { json = String(decoding: d, as: UTF8.self) } else { json = "" }
    }
    func loadSettings() async { settings = await read(Settings.self, "config", "show", "--json")?.values }
    func loadLibrary(_ kind: String) async { if let l = await read(Library.self, kind, "list", "--json") { library = l } }
    func loadChecks() async {
        struct R: Decodable { var checks: [Check] }
        checks = await read(R.self, "doctor", "--json")?.checks ?? []
    }
    func set(_ key: String, _ values: [String]) async { await run(["config", "set", key] + values); await loadSettings() }
    /// Saves the key and restarts the agent, which then sends right away
    /// instead of waiting out its retry delay.
    func saveKey(_ key: String) async {
        await run(["set-key"], input: key + "\n")
        guard problem == nil else { return }
        _ = await Self.exec("/bin/launchctl", ["kickstart", "-k", "gui/\(getuid())/\(Self.service)"])
        try? await Task.sleep(for: .seconds(2)); await refresh(); await loadChecks()
    }
    func setService(on: Bool) async {
        let domain = "gui/\(getuid())", plist = NSHomeDirectory() + "/Library/LaunchAgents/\(Self.service).plist"
        _ = await Self.exec("/bin/launchctl", on ? ["bootstrap", domain, plist] : ["bootout", "\(domain)/\(Self.service)"])
        try? await Task.sleep(for: .seconds(1)); await refresh()
    }
}
