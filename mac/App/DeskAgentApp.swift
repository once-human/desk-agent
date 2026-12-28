import SafariServices
import SwiftUI

@main struct DeskAgentApp: App {
    @StateObject private var agent = Agent()
    var body: some Scene {
        Window("Desk Agent", id: "main") { Root().environmentObject(agent).frame(minWidth: 680, minHeight: 460) }
            .defaultSize(width: 780, height: 560)
    }
}

enum Page: String, CaseIterable, Identifiable {
    case live = "Live", privacy = "Privacy", library = "Library", health = "Health"
    var id: Self { self }
    var icon: String { ["Live": "dot.radiowaves.left.and.right", "Privacy": "hand.raised", "Library": "square.grid.2x2", "Health": "stethoscope"][rawValue]! }
}

struct Root: View {
    @EnvironmentObject var agent: Agent
    @Environment(\.scenePhase) private var phase
    @State private var page: Page? = .live
    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: $page) { Label($0.rawValue, systemImage: $0.icon) }
                .navigationSplitViewColumnWidth(160)
        } detail: {
            VStack(spacing: 0) {
                if let p = agent.problem {
                    HStack { Label(p, systemImage: "exclamationmark.triangle").lineLimit(3); Spacer(); Button("Dismiss") { agent.problem = nil } }
                        .padding(10).background(.orange.opacity(0.15))
                }
                switch page ?? .live {
                case .live: Live()
                case .privacy: Privacy()
                case .library: LibraryPage()
                case .health: Health()
                }
            }
            .navigationTitle((page ?? .live).rawValue)
        }
        // Only looks while the window is in use.
        .task(id: phase) { while phase == .active && !Task.isCancelled { await agent.refresh(); try? await Task.sleep(for: .seconds(3)) } }
    }
}

struct Live: View {
    @EnvironmentObject var agent: Agent
    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(headline).font(.title2.weight(.semibold))
                    Text(delivery).foregroundStyle(.secondary)
                }.padding(.vertical, 4)
                if agent.state?.running == true {
                    Toggle("Pause", isOn: Binding(get: { agent.state?.paused ?? false }, set: { on in Task { await agent.run([on ? "pause" : "resume"]) } }))
                } else { Button("Start") { Task { await agent.setService(on: true) } } }
            }
            if let s = agent.state?.sample {
                Section("What your site is told") {
                    LabeledContent("At the keyboard", value: s.active ? "Yes" : "No")
                    if let a = s.app { LabeledContent("App", value: a.name) }
                    if let w = s.site { LabeledContent("Site", value: w.name) }
                    if let r = s.repo { LabeledContent("Repo", value: r) }
                    if let c = s.claude { LabeledContent("Claude Code", value: c ? "Working" : "Idle") }
                    if let m = s.media { LabeledContent("Playing", value: playing(m)) }
                    if s.call == true { LabeledContent("On a call", value: "Yes") }
                }
                Section { DisclosureGroup("Exactly what is sent") { Text(agent.json).font(.callout.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) } }
            }
        }.formStyle(.grouped)
    }
    private var headline: String {
        guard let s = agent.state, s.running else { return "Not running" }
        if s.paused == true { return "Paused. Nothing is sent." }
        if s.private == true { return "Private. Only whether you're here is sent." }
        return s.sample?.active == true ? "You're here" : "You're away"
    }
    private var delivery: String {
        guard let s = agent.state, s.running, let d = s.send else { return "Your site shows this Mac as offline." }
        let waiting = d.queued == 0 ? "" : d.queued == 1 ? " 1 update is waiting." : " \(d.queued) updates are waiting."
        switch d.result {
        case "ok": return "Connected to \(s.endpointHost ?? "your site")." + waiting
        case "nokey": return "Add your site key in Health to start sending." + waiting
        case "unauthorized": return "Your site refused the key. Add it again in Health." + waiting
        case "": return "Nothing sent yet." + waiting
        default: return "Can't reach your site right now." + waiting
        }
    }
    private func playing(_ m: Agent.State.Sample.Media) -> String {
        if m.source == "youtube" { return "YouTube" }
        return [m.title, m.artist].compactMap { $0 }.joined(separator: ", ") + (m.state == "paused" ? " (paused)" : "")
    }
}

struct Privacy: View {
    @EnvironmentObject var agent: Agent
    @State private var repo = ""
    private let modes = [("default", "Big changes now, the rest every 15 minutes"), ("15min", "Every 15 minutes"), ("30min", "Every 30 minutes"), ("realtime", "Right away, for 2 hours")]
    var body: some View {
        Form {
            if let s = agent.settings {
                Section {
                    Toggle(isOn: Binding(get: { s.private }, set: { v in Task { await agent.set("private", ["\(v)"]) } })) {
                        Text("Private mode"); Text("Sends only whether you're here.")
                    }
                    Toggle("Send battery level", isOn: Binding(get: { s.battery }, set: { v in Task { await agent.set("battery", ["\(v)"]) } }))
                    Picker("Send updates", selection: Binding(get: { s.push_mode }, set: { v in Task { await agent.set("push_mode", [v]) } })) {
                        ForEach(modes, id: \.0) { Text($0.1).tag($0.0) }
                    }
                }
                Section {
                    ForEach(s.hide_repos ?? [], id: \.self) { r in
                        HStack { Text(r); Spacer(); Button("Show again") { Task { await agent.set("hide_repos", (s.hide_repos ?? []).filter { $0 != r }) } } }
                    }
                    HStack {
                        TextField("Repo name", text: $repo).onSubmit(hide)
                        Button("Hide", action: hide).disabled(repo.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } header: { Text("Hidden repos") } footer: { Text("These names are never sent.") }
                Section("Never sent") { Text("Window titles, web addresses, file names, prompts, keystrokes, audio, and anything in a private window.").foregroundStyle(.secondary) }
            }
        }.formStyle(.grouped).task { await agent.loadSettings() }
    }
    private func hide() {
        let r = repo.trimmingCharacters(in: .whitespaces), have = agent.settings?.hide_repos ?? []
        guard !r.isEmpty, !have.contains(r) else { return }
        repo = ""; Task { await agent.set("hide_repos", have + [r]) }
    }
}

struct LibraryPage: View {
    @EnvironmentObject var agent: Agent
    @State private var kind = "apps"
    @State private var search = ""
    private var rows: [Agent.Row] {
        agent.library.rows.filter { search.isEmpty ? $0.source != "seed" || ($0.count ?? 0) > 0 : ($0.name + $0.id).localizedCaseInsensitiveContains(search) }
            .sorted { ($0.count ?? 0, $1.name) > ($1.count ?? 0, $0.name) }
    }
    var body: some View {
        List {
            if rows.isEmpty { Text(search.isEmpty ? "Nothing here yet. Search to change a built-in name." : "No match.").foregroundStyle(.secondary) }
            ForEach(rows) { LibraryRow(kind: kind, row: $0) }
        }
        .searchable(text: $search)
        .toolbar { Picker("Show", selection: $kind) { Text("Apps").tag("apps"); Text("Sites").tag("sites") }.pickerStyle(.segmented) }
        .task(id: kind) { await agent.loadLibrary(kind) }
    }
}

struct LibraryRow: View {
    @EnvironmentObject var agent: Agent
    let kind: String, row: Agent.Row
    @State private var name = ""
    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                TextField("Name", text: $name).textFieldStyle(.plain).onSubmit { if name != row.name { set("--name", name) } }
                Text(row.id).font(.caption).foregroundStyle(.secondary)
            }
            Picker("Category", selection: Binding(get: { row.category }, set: { set("--category", $0) })) { ForEach(agent.library.categories, id: \.self) { Text($0.capitalized).tag($0) } }
                .labelsHidden().frame(width: 130)
            if kind == "sites" { Toggle("Hide", isOn: Binding(get: { row.hide ?? false }, set: { set($0 ? "--hide" : "--show") })) }
        }.onAppear { name = row.name }
    }
    private func set(_ args: String...) { Task { await agent.run([kind, "set", row.id] + args); await agent.loadLibrary(kind) } }
}

struct Health: View {
    @EnvironmentObject var agent: Agent
    @State private var key = ""
    var body: some View {
        Form {
            Section {
                HStack {
                    SecureField("Site key", text: $key, prompt: Text("Your site's ADMIN_SECRET"))
                    Button("Save") { let k = key; key = ""; Task { await agent.saveKey(k) } }.disabled(key.isEmpty)
                }
                LabeledContent("Safari extension") {
                    Button("Open Safari Settings") { SFSafariApplication.showPreferencesForExtension(withIdentifier: "in.onkaryaglewad.DeskAgent.Safari") { _ in } }
                }
                LabeledContent("Background agent") {
                    let on = agent.state?.running == true
                    Button(on ? "Stop" : "Start") { Task { await agent.setService(on: !on); await agent.loadChecks() } }
                }
            }
            Section("Checks") {
                if agent.checks.isEmpty { ProgressView().controlSize(.small) }
                ForEach(agent.checks) { c in
                    LabeledContent { Text(c.detail).textSelection(.enabled) } label: {
                        Label(c.name.prefix(1).uppercased() + c.name.dropFirst(), systemImage: ["ok": "checkmark.circle.fill", "fail": "xmark.octagon.fill", "warn": "exclamationmark.triangle.fill"][c.level] ?? "minus.circle")
                            .foregroundStyle(["ok": .green, "fail": .red, "warn": .orange][c.level] ?? Color.secondary)
                    }
                }
                Button("Check again") { Task { agent.checks = []; await agent.loadChecks() } }
            }
        }.formStyle(.grouped).task { await agent.loadChecks() }
    }
}
