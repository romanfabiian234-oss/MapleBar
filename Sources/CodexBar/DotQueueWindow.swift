import AppKit
import CodexBarCore
import SwiftUI

private enum DotQueueReader {
    enum ReadError: Error { case missingCLI }

    static func fetch(_ source: DotQueueSource) async throws -> DotQueueSnapshot {
        let locations = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/opt/local/bin/gh"]
        guard let path = locations.first(where: FileManager.default.isExecutableFile(atPath:))
        else { throw ReadError.missingCLI }
        var env = ProcessInfo.processInfo.environment
        for key in [
            "GH_HOST",
            "GH_TOKEN",
            "GITHUB_TOKEN",
            "GH_ENTERPRISE_TOKEN",
            "GITHUB_ENTERPRISE_TOKEN",
            "GH_DEBUG",
        ] {
            env.removeValue(forKey: key)
        }
        env["GH_PROMPT_DISABLED"] = "1"
        env["GH_NO_UPDATE_NOTIFIER"] = "1"
        env["NO_COLOR"] = "1"
        let result = try await SubprocessRunner.run(
            binary: path, arguments: [
                "api",
                "--hostname",
                "github.com",
                "--method",
                "GET",
                "-H",
                "Accept: application/vnd.github.raw+json",
                source.endpoint,
            ],
            environment: env, timeout: 8, maxOutputBytes: 262_144, label: "dot-queue-read")
        return try DotQueueSnapshot.decode(Data(result.stdout.utf8))
    }
}

@MainActor
final class DotQueuePresenter: NSObject, NSWindowDelegate {
    static let shared = DotQueuePresenter()
    private var window: NSWindow?

    func present() {
        let window = self.window ?? NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 530),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        if self.window == nil {
            window.title = dotQueueText("dot_queue_title")
            window.identifier = NSUserInterfaceItemIdentifier("com.romanfabiian.maplebar.dot-queue")
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.minSize = NSSize(width: 475, height: 435)
            window.contentViewController = NSHostingController(rootView: DotQueueView().codexBarLocalized())
            window.delegate = self
            window.center()
            self.window = window
        }
        NSApp.activate()
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        self.window?.contentViewController = nil
        self.window = nil
    }
}

private struct DotQueueView: View {
    private struct Poll: Equatable {
        let source: String
        let generation: Int
    }

    @AppStorage("mapleDotQueueSourceV1") private var storedSource = ""
    @State private var repository = ""
    @State private var branch = "dot/v53-queue-state"
    @State private var path = "queue/v53.json"
    @State private var minute = ""
    @State private var schedule = ""
    @State private var snapshot: DotQueueSnapshot?
    @State private var fetchedAt: Date?
    @State private var failure: String?
    @State private var now = Date()
    @State private var generation = 0
    @State private var isLoading = false
    @State private var showingConfiguration = false
    @State private var invalidInput = false

    private var source: DotQueueSource? {
        guard let value = try? JSONDecoder().decode(DotQueueSource.self, from: Data(self.storedSource.utf8))
        else { return nil }
        return DotQueueSource(
            repository: value.repository,
            branch: value.branch,
            path: value.path,
            hourlyMinute: value.hourlyMinute,
            scheduleLink: value.scheduleLink)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label(dotQueueText("dot_queue_title"), systemImage: "point.3.connected.trianglepath.dotted")
                        .font(.title2.bold())
                    Spacer()
                    if self.source != nil {
                        Button(dotQueueText("dot_queue_refresh")) { self.generation += 1 }
                            .disabled(self.isLoading)
                    }
                }
                if let source {
                    self.panel(source)
                }
                DisclosureGroup(dotQueueText("dot_queue_source"), isExpanded: self.$showingConfiguration) {
                    self.form
                }
            }
            .padding(21)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            self.showingConfiguration = self.source == nil
            self.loadForm()
        }
        .task(id: Poll(source: self.storedSource, generation: self.generation)) {
            await self.poll()
        }
    }

    @ViewBuilder
    private func panel(_ source: DotQueueSource) -> some View {
        if let failure {
            Label(failure, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
        if let snapshot, let fetchedAt {
            let status = snapshot.status(now: self.now, fetchedAt: fetchedAt, lastRequestFailed: self.failure != nil)
            VStack(alignment: .leading, spacing: 7) {
                Label(Self.statusLabel(status), systemImage: Self.statusIcon(status))
                    .font(.headline)
                if status == .reserved, let active = snapshot.lease {
                    Text(verbatim: active.id).textSelection(.enabled)
                    Text(dotQueueText("dot_queue_reservation_note"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                self.dateLine("dot_queue_source_updated", snapshot.updatedAt)
                self.dateLine("dot_queue_fetched", fetchedAt)
                if !snapshot.paused, let next = source.nextScheduledEstimate(after: self.now) {
                    self.dateLine("dot_queue_next_estimate", next)
                } else if !snapshot.paused {
                    Text(dotQueueText("dot_queue_schedule_unknown")).font(.caption).foregroundStyle(.secondary)
                }
            }
            if !snapshot.unfinished.isEmpty {
                Divider()
                Text(dotQueueText("dot_queue_plan")).font(.headline)
                ForEach(snapshot.unfinished) { task in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(verbatim: task.id).fontWeight(.medium)
                            Spacer()
                            Text(dotQueueText(snapshot.lease?.id == task.id && status == .reserved
                                    ? "dot_queue_reserved" : Self.taskStatus(task, snapshot: snapshot)))
                                .foregroundStyle(.secondary)
                        }
                        .font(.subheadline)
                        if let scope = task.scope, !scope.isEmpty {
                            Text(verbatim: String(scope.prefix(700)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            if let last = snapshot.last {
                Divider()
                Text(dotQueueText("dot_queue_latest")).font(.headline)
                Text(verbatim: "\(last.id): \(last.result.prefix(480))").textSelection(.enabled)
                self.dateLine("dot_queue_completed_at", last.at)
            }
        } else if self.isLoading {
            ProgressView(dotQueueText("dot_queue_loading"))
        }
        HStack {
            if let url = source.queueURL { Link(dotQueueText("dot_queue_github"), destination: url) }
            if let url = source.commitURL(self.snapshot?.checkpoint) {
                Link(dotQueueText("dot_queue_checkpoint"), destination: url)
            }
            if let url = source.scheduleURL() { Link(dotQueueText("dot_queue_schedule"), destination: url) }
        }
        .font(.subheadline)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(dotQueueText("dot_queue_privacy")).font(.caption).foregroundStyle(.secondary)
            TextField(dotQueueText("dot_queue_repository"), text: self.$repository)
            TextField(dotQueueText("dot_queue_branch"), text: self.$branch)
            TextField(dotQueueText("dot_queue_file"), text: self.$path)
            TextField(dotQueueText("dot_queue_minute"), text: self.$minute)
            TextField(dotQueueText("dot_queue_schedule_url"), text: self.$schedule)
            if self.invalidInput {
                Text(dotQueueText("dot_queue_input_error")).foregroundStyle(.red).font(.caption)
            }
            HStack {
                Button(dotQueueText("dot_queue_connect")) { self.connect() }.buttonStyle(.borderedProminent)
                if self.source != nil {
                    Button(dotQueueText("dot_queue_disconnect")) {
                        self.storedSource = ""
                        self.clearSnapshot()
                    }
                }
            }
        }
        .padding(.top, 8)
    }

    private func dateLine(_ key: String, _ date: Date) -> some View {
        HStack(spacing: 7) {
            Text(dotQueueText(key))
            Text(date, format: .dateTime.month(.abbreviated).day().hour().minute().second())
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private static func statusLabel(_ status: DotQueueSnapshot.Status) -> String {
        switch status {
        case .reserved: dotQueueText("dot_queue_reserved")
        case .ready: dotQueueText("dot_queue_ready")
        case .waiting: dotQueueText("dot_queue_waiting")
        case .idle: dotQueueText("dot_queue_idle")
        case .paused: dotQueueText("dot_queue_paused")
        case .stale: dotQueueText("dot_queue_stale")
        case .reconcile: dotQueueText("dot_queue_reconcile")
        }
    }

    private static func statusIcon(_ status: DotQueueSnapshot.Status) -> String {
        switch status {
        case .reserved: "arrow.triangle.2.circlepath"
        case .stale, .reconcile: "exclamationmark.triangle"
        case .paused: "pause.circle"
        case .ready, .waiting: "clock"
        case .idle: "checkmark.circle"
        }
    }

    private static func taskStatus(_ task: DotQueueSnapshot.QueueTask, snapshot: DotQueueSnapshot) -> String {
        if task.state == "blocked" { return "dot_queue_blocked" }
        if !snapshot.isReady(task) { return "dot_queue_dependencies" }
        if task.route == "mac" { return "dot_queue_mac_required" }
        return task.execution == "dot_direct" ? "dot_queue_cloud_ready" : "dot_queue_quota_required"
    }

    private func loadForm() {
        guard let source else { return }
        self.repository = source.repository
        self.branch = source.branch
        self.path = source.path
        self.minute = source.hourlyMinute.map(String.init) ?? ""
        self.schedule = source.scheduleLink ?? ""
    }

    private func clearSnapshot() {
        self.snapshot = nil
        self.fetchedAt = nil
        self.failure = nil
        self.isLoading = false
    }

    private func connect() {
        let minute = self.minute.trimmingCharacters(in: .whitespacesAndNewlines)
        let schedule = self.schedule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard minute.isEmpty || Int(minute) != nil,
              let config = DotQueueSource(
                  repository: self.repository,
                  branch: self.branch,
                  path: self.path,
                  hourlyMinute: Int(minute),
                  scheduleLink: schedule.isEmpty ? nil : schedule),
              let data = try? JSONEncoder().encode(config), let value = String(data: data, encoding: .utf8)
        else {
            self.invalidInput = true
            return
        }
        self.invalidInput = false
        self.clearSnapshot()
        self.storedSource = value
        self.generation += 1
        self.showingConfiguration = false
    }

    private func poll() async {
        guard let source = self.source else { return }
        while !Task.isCancelled {
            self.isLoading = true
            do {
                let value = try await DotQueueReader.fetch(source)
                guard !Task.isCancelled else { return }
                self.snapshot = value
                self.fetchedAt = Date()
                self.failure = nil
            } catch {
                guard !Task.isCancelled else { return }
                self.failure = switch error {
                case DotQueueReader.ReadError.missingCLI: dotQueueText("dot_queue_cli_missing")
                case is DotQueueSnapshot.SnapshotError, is DecodingError: dotQueueText("dot_queue_invalid_snapshot")
                default: dotQueueText("dot_queue_unreachable")
                }
            }
            self.isLoading = false
            self.now = Date()
            do {
                try await Task.sleep(for: .seconds(self.failure == nil ? 30 : 90))
            } catch { return }
        }
    }
}

extension StatusItemController {
    @objc func openDotQueue(_: Any?) {
        DotQueuePresenter.shared.present()
    }
}

func dotQueueText(_ key: String) -> String {
    let resources = codexBarLocalizationResourceBundle()
    let language = codexBarLocalizedResourceLocale().language.languageCode?.identifier ?? "en"
    for candidate in [language, "en"] {
        if let path = resources.path(forResource: candidate, ofType: "lproj"),
           let bundle = Bundle(path: path)
        {
            let output = bundle.localizedString(forKey: key, value: nil, table: "DotQueue")
            if output != key { return output }
        }
    }
    return key
}
