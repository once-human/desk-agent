import Foundation

enum Bridge {
    private struct Report: Encodable { let b = "safari", h: String, yt: Bool }

    /// Leaves the latest report where the agent looks for it. The sandbox lets
    /// this program write to that one folder and nothing else of yours.
    static func send(host: String, youtube: Bool) {
        guard let data = try? JSONEncoder().encode(Report(h: host, yt: youtube)), let me = getpwuid(getuid()) else { return }
        // Sandboxed programs get a home folder of their own; the agent's is the real one.
        let dir = URL(filePath: String(cString: me.pointee.pw_dir)).appending(path: ".local/state/desk-agent/run/safari")
        let new = dir.appending(path: "report.new"), file = dir.appending(path: "report.json")
        guard (try? data.write(to: new)) != nil else { return }   // no folder: the agent was never set up
        rename(new.path, file.path)
    }
}
