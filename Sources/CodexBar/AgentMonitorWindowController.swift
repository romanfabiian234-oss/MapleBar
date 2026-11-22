import AppKit
import CodexBarCore
import Observation
import SwiftUI

struct AgentMonitorUsageRevision: Equatable {
    let configuration: CodexWorkspacesInspectorModel.Configuration
    let tokenPublicationRevision: UInt64
}

/// The monitor is opt-in and observes a Git worktree without changing any files.
@MainActor
@Observable
final class AgentMonitorModel {
    let sessions: AgentSessionsStore
    let activity: AgentMonitorActivityModel
    let history: AgentSessionHistoryModel
    var directory: String?
    var snapshot: GitWorktreeSnapshot?
    var selectedFile: String?
    var diffText = ""
    var diffLineLimit = 1200
    var errorMessage: String?
    var isLoading = false
    var isExpanded = false

    @ObservationIgnored private var monitoringTask: Task<Void, Never>?
    @ObservationIgnored private var diffGeneration = 0
    @ObservationIgnored private var diffRequestKey: String?
    @ObservationIgnored private var diffRefreshRequested = false
    @ObservationIgnored private var diffTask: Task<Void, Never>?
    @ObservationIgnored private var eventWatcher: AgentWorktreeEventWatcher?
    @ObservationIgnored private var refreshRequested = false
    @ObservationIgnored private var observationVersion = 0
    @ObservationIgnored private let usageRevision: @MainActor () -> AgentMonitorUsageRevision?
    @ObservationIgnored private var lastUsageRevision: AgentMonitorUsageRevision?
    @ObservationIgnored private var usageObserverGeneration = 0
    @ObservationIgnored private var indexObserver: NSObjectProtocol?

    init(
        sessions: AgentSessionsStore,
        cachedUsageLoader: @escaping AgentMonitorActivityModel.CachedUsageLoader,
        usageRevision: @escaping @MainActor () -> AgentMonitorUsageRevision?)
    {
        self.sessions = sessions
        self.history = AgentSessionHistoryModel { cursor, query in
            guard await sessions.sessionHistoryEnabled else {
                return AgentSessionHistoryPage(error: "Отображение сессий отключено в настройках")
            }
            let home = await MainActor.run {
                usageRevision()?.configuration.codexHomePath ??
                    ProcessInfo.processInfo.environment["CODEX_HOME"] ?? NSHomeDirectory() + "/.codex"
            }
            return await Task.detached(priority: .utility) {
                CodexSessionCatalog(codexHomeDirectory: URL(fileURLWithPath: home))
                    .page(after: cursor, search: query)
            }.value
        }
        self.activity = AgentMonitorActivityModel(cachedUsageLoader: cachedUsageLoader)
        self.usageRevision = usageRevision
        self.directory = sessions.localSessions.first(where: { $0.state == .active && $0.cwd != nil })
            .flatMap { sessions.gitRepositories.directory(for: $0) }
    }

    func start() {
        self.sessions.refreshOnMenuOpen()
        if self.sessions.sessionHistoryEnabled { self.history.load(reset: true) }
        guard self.monitoringTask == nil else { return }
        self.monitoringTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                if self.directory == nil {
                    self.directory = self.sessions.localSessions
                        .first(where: { $0.state == .active && $0.cwd != nil })
                        .flatMap { self.sessions.gitRepositories.directory(for: $0) }
                }
                await self.refresh()
                do {
                    try await Task.sleep(for: .seconds(30))
                } catch {
                    break
                }
            }
        }
        self.usageObserverGeneration &+= 1
        self.observeUsageRevision()
        let generation = self.usageObserverGeneration
        self.indexObserver = NotificationCenter.default.addObserver(
            forName: .codexWorkspaceUsageIndexDidChange, object: nil, queue: nil)
        { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.monitoringTask != nil,
                      self.usageObserverGeneration == generation
                else { return }
                self.activity.scheduleCachedUsageReload()
            }
        }
    }

    func stop() {
        self.history.stop()
        self.usageObserverGeneration &+= 1
        self.lastUsageRevision = nil
        if let observer = self.indexObserver {
            NotificationCenter.default.removeObserver(observer)
            self.indexObserver = nil
        }
        self.monitoringTask?.cancel()
        self.monitoringTask = nil
        self.clearDiffSelection()
        self.activity.clear()
        self.eventWatcher?.stop()
        self.eventWatcher = nil
        self.refreshRequested = false
        self.observationVersion += 1
    }

    private func observeUsageRevision() {
        guard self.monitoringTask != nil else { return }
        let generation = self.usageObserverGeneration
        let current = withObservationTracking {
            self.usageRevision()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.monitoringTask != nil,
                      self.usageObserverGeneration == generation
                else { return }
                self.observeUsageRevision()
            }
        }
        if let previous = self.lastUsageRevision, previous != current {
            let configurationChanged = previous.configuration != current?.configuration
            self.activity.scheduleCachedUsageReload(clearStale: configurationChanged)
            if configurationChanged {
                self.history.clear()
                if self.sessions.sessionHistoryEnabled { self.history.load(reset: true) }
            }
        }
        self.lastUsageRevision = current
    }

    private func requestRefresh() {
        guard self.monitoringTask != nil else { return }
        if self.isLoading {
            self.refreshRequested = true
        } else {
            Task { await self.refresh() }
        }
    }

    private func watch(root: String) {
        if self.eventWatcher == nil {
            self.eventWatcher = AgentWorktreeEventWatcher { [weak self] in
                self?.requestRefresh()
            }
        }
        self.eventWatcher?.observe(root: root)
    }

    func chooseDirectory() {
        let session = self.activity.selectedSession
        AgentSessionRepositoryPicker.shared.choose(
            for: session,
            repositories: self.sessions.gitRepositories)
        { [weak self] root in
            self?.selectDirectory(root)
            self?.requestRefresh()
            if let session { self?.activity.select(session) }
        }
    }

    func selectDirectory(_ path: String) {
        guard self.directory != path else { return }
        self.directory = path
        self.activity.clear()
        self.observationVersion += 1
        self.eventWatcher?.stop()
        self.snapshot = nil
        self.clearDiffSelection()
        self.errorMessage = nil
        self.requestRefresh()
    }

    func refresh() async {
        guard self.monitoringTask != nil, let directory = self.directory else { return }
        guard !self.isLoading else {
            self.refreshRequested = true
            return
        }
        let version = self.observationVersion
        self.isLoading = true
        defer {
            self.isLoading = false
            if self.refreshRequested, self.monitoringTask != nil {
                self.refreshRequested = false
                self.requestRefresh()
            }
        }
        do {
            let cancellation = GitWorktreeCancellation()
            let current = try await withTaskCancellationHandler {
                try await Task.detached(priority: .utility) {
                    try GitWorktreeReader(cancellation: cancellation).snapshot(at: directory)
                }.value
            } onCancel: {
                cancellation.cancel()
            }
            guard self.monitoringTask != nil, self.directory == directory,
                  self.observationVersion == version
            else { return }
            self.watch(root: current.root)
            let previous = self.snapshot
            self.snapshot = current
            self.errorMessage = nil
            if previous?.root == current.root, let selectedFile = self.selectedFile,
               let file = current.files.first(where: { $0.path == selectedFile })
            {
                // Status and line counts can be identical even when the file contents have changed.
                self.loadDiff(for: file, root: current.root)
            } else {
                self.clearDiffSelection()
            }
        } catch {
            guard self.monitoringTask != nil, self.directory == directory,
                  self.observationVersion == version
            else { return }
            self.eventWatcher?.stop()
            self.errorMessage = AgentSessionGitRepositories.message(for: error)
            self.snapshot = nil
            self.clearDiffSelection()
        }
    }

    func selectSession(_ session: AgentSession) {
        if let directory = self.sessions.gitRepositories.directory(for: session) { self.selectDirectory(directory) }
        self.clearDiffSelection()
        self.activity.select(session)
    }

    func selectFile(_ file: GitChangedFile) {
        guard let root = self.snapshot?.root else { return }
        self.activity.clear()
        self.selectedFile = file.path
        self.diffLineLimit = 1200
        self.diffText = "Загрузка изменений…"
        self.loadDiff(for: file, root: root)
    }

    private func clearDiffSelection() {
        self.diffGeneration += 1
        self.diffRequestKey = nil
        self.diffRefreshRequested = false
        self.diffTask?.cancel()
        self.diffTask = nil
        self.selectedFile = nil
        self.diffText = ""
    }

    private func loadDiff(for file: GitChangedFile, root: String) {
        let key = root + "\0" + file.path
        if self.diffTask != nil, self.diffRequestKey == key {
            self.diffRefreshRequested = true
            return
        }
        self.diffTask?.cancel()
        self.diffGeneration += 1
        let generation = self.diffGeneration
        self.diffRequestKey = key
        self.diffRefreshRequested = false
        self.diffTask = Task {
            defer {
                if self.diffGeneration == generation {
                    self.diffTask = nil
                    self.diffRequestKey = nil
                    if self.diffRefreshRequested, self.selectedFile == file.path, self.snapshot?.root == root {
                        self.diffRefreshRequested = false
                        self.loadDiff(for: file, root: root)
                    }
                }
            }
            do {
                let cancellation = GitWorktreeCancellation()
                let diff = try await withTaskCancellationHandler {
                    try await Task.detached(priority: .utility) {
                        try GitWorktreeReader(cancellation: cancellation).diff(
                            at: root, path: file.path, isUntracked: file.isUntracked)
                    }.value
                } onCancel: {
                    cancellation.cancel()
                }
                guard !Task.isCancelled, self.snapshot?.root == root, self.selectedFile == file.path
                else { return }
                self.diffText = diff.isEmpty ? "Для этого файла Git не показывает текстовых изменений." : diff
            } catch {
                guard !Task.isCancelled, self.selectedFile == file.path else { return }
                self.diffText = error.localizedDescription
            }
        }
    }
}

struct AgentFileTreeNode: Identifiable {
    let id: String
    let name: String
    let change: GitChangedFile?
    let children: [AgentFileTreeNode]?
    let fileCount: Int

    static func build(_ files: [GitChangedFile], under prefix: String = "") -> [Self] {
        let groups = Dictionary(grouping: files.filter { $0.path.hasPrefix(prefix) && $0.path != prefix }) { file in
            String(file.path.dropFirst(prefix.count)).split(separator: "/").first.map(String.init) ?? ""
        }
        return groups.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.flatMap { name -> [Self] in
            guard !name.isEmpty, let items = groups[name] else { return [] }
            let path = prefix + name
            let leaves = items.filter { $0.path == path || $0.path == path + "/" }.map {
                Self(id: $0.path, name: name, change: $0, children: nil, fileCount: 1)
            }
            let descendants = items.filter { $0.path.hasPrefix(path + "/") && $0.path != path + "/" }
            guard !descendants.isEmpty else { return leaves }
            return leaves + [Self(
                id: path + "/",
                name: name,
                change: nil,
                children: Self.build(descendants, under: path + "/"),
                fileCount: descendants.count)]
        }
    }
}

@MainActor
final class AgentMonitorPresenter {
    static let shared = AgentMonitorPresenter()
    private var controller: AgentMonitorWindowController?

    func present(
        sessions: AgentSessionsStore,
        cachedUsageLoader: @escaping AgentMonitorActivityModel.CachedUsageLoader,
        usageRevision: @escaping @MainActor () -> AgentMonitorUsageRevision?,
        openCosts: @escaping @MainActor () -> Void)
    {
        let controller = self.controller ?? AgentMonitorWindowController(
            sessions: sessions,
            cachedUsageLoader: cachedUsageLoader,
            usageRevision: usageRevision,
            openCosts: openCosts)
        self.controller = controller
        controller.present()
    }
}

@MainActor
final class AgentMonitorWindowController: NSWindowController, NSWindowDelegate {
    private let model: AgentMonitorModel

    init(
        sessions: AgentSessionsStore,
        cachedUsageLoader: @escaping AgentMonitorActivityModel.CachedUsageLoader,
        usageRevision: @escaping @MainActor () -> AgentMonitorUsageRevision?,
        openCosts: @escaping @MainActor () -> Void)
    {
        let model = AgentMonitorModel(
            sessions: sessions, cachedUsageLoader: cachedUsageLoader, usageRevision: usageRevision)
        self.model = model
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 480),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false)
        window.identifier = NSUserInterfaceItemIdentifier("com.romanfabiian.maplebar.agent-monitor")
        window.title = "Монитор агентов"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.contentMinSize = NSSize(width: 480, height: 380)
        window.center()
        super.init(window: window)
        window.delegate = self
        window.contentViewController = NSHostingController(rootView: AgentMonitorView(
            model: model, toggleSize: { [weak self] in self?.toggleSize() }, openCosts: openCosts)
            .codexBarLocalized())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func present() {
        self.model.start()
        NSApp.activate()
        self.showWindow(nil)
        self.window?.deminiaturize(nil)
        self.window?.makeKeyAndOrderFront(nil)
    }

    private func toggleSize() {
        self.model.isExpanded.toggle()
        self.window?.setContentSize(self.model.isExpanded
            ? NSSize(width: 1170, height: 700) : NSSize(width: 540, height: 480))
    }

    func windowWillClose(_: Notification) {
        self.model.stop()
    }
}

private struct AgentMonitorView: View {
    @Bindable var model: AgentMonitorModel
    let toggleSize: @MainActor () -> Void
    let openCosts: @MainActor () -> Void
    @State private var metricsHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            self.header
            Divider()
            HStack(spacing: 0) {
                self.sessionsSidebar
                    .frame(width: self.model.isExpanded ? 220 : 190)
                Divider()
                self.filesSidebar
                    .frame(maxWidth: self.model.isExpanded ? 320 : .infinity)
                if self.model.isExpanded {
                    Divider()
                    Group {
                        if self.model.activity.selectedSession != nil {
                            AgentMonitorActivityView(model: self.model.activity)
                        } else {
                            self.diffPreview
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
            Divider()
            self.footer
        }
        .animation(self.reduceMotion ? nil : .easeInOut(duration: 0.16), value: self.model.isExpanded)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform.path.ecg")
                .foregroundStyle(.secondary)
            Text("Монитор агентов")
                .font(.headline)
            Spacer(minLength: 4)
            Text("\(self.model.sessions.localSessions.filter { $0.state == .active }.count) активных")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            let snapshot = self.model.snapshot
            Text("\(snapshot?.files.count ?? 0) файлов")
                .font(.caption.monospacedDigit())
                .onHover { self.metricsHovered = $0 }
                .popover(isPresented: self.$metricsHovered, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Изменения в репозитории").font(.headline)
                        Text("+\(snapshot?.additions ?? 0) / −\(snapshot?.deletions ?? 0) строк")
                        Text("Файлы не привязаны к агентам без событий инструментов.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(12).frame(width: 290)
                }
            Button {
                Task { await self.model.refresh() }
                self.model.activity.reload()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .disabled(self.model.isLoading)
            .help("Обновить")
            Button(action: self.toggleSize) {
                Image(systemName: self.model.isExpanded
                    ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
            .help(self.model.isExpanded ? "Компактное окно" : "Расширить окно")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var sessionsSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Сессии агентов").font(.subheadline.weight(.semibold)).padding(12)
            TextField(L("Search sessions by name, project or ID"), text: Binding(
                get: { self.model.history.search }, set: { self.model.history.search = $0 }))
                .textFieldStyle(.roundedBorder).padding(.horizontal, 8).padding(.bottom, 8)
                .onChange(of: self.model.history.search) { self.model.history.load(reset: true) }
                .onChange(of: self.model.sessions.sessionHistoryEnabled) { _, enabled in
                    if enabled { self.model.history.load(reset: true) } else { self.model.history.clear() }
                }
            Divider()
            TimelineView(.periodic(from: .now, by: 15)) { context in
                List {
                    let sessions = self.model.history.displayedSessions(live: self.model.sessions.localSessions)
                    ForEach([AgentSession.State.active, .idle, .completed], id: \.rawValue) { state in
                        let group = sessions.filter { $0.state == state }
                        if !group.isEmpty {
                            Section(AgentSessionPresentation.stateLabel(state)) {
                                ForEach(group) { session in
                                    Button {
                                        self.model.selectSession(session)
                                        if !self.model.isExpanded { self.toggleSize() }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Label(
                                                session.sessionName ?? session.projectName ?? session.id,
                                                systemImage: state == .active ? "circle.fill" : "bubble.left")
                                                .font(.caption.weight(.medium)).lineLimit(2)
                                                .foregroundStyle(state == .active ? .green : .primary)
                                            Text(AgentSessionPresentation.subtitle(session, now: context.date))
                                                .font(.caption2).foregroundStyle(.secondary)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .help("\(session.id)\n\(session.cwd ?? "Рабочая папка неизвестна")")
                                }
                            }
                        }
                    }
                    if self.model.history.hasMore {
                        Button("Показать больше") { self.model.history.load() }
                            .disabled(self.model.history.isLoading)
                    }
                    if self.model.history.isLoading { ProgressView().controlSize(.small) }
                    if let error = self.model.history.error {
                        Text(error).font(.caption2).foregroundStyle(.secondary)
                        Button("Повторить") { self.model.history.load(reset: self.model.history.sessions.isEmpty) }
                    }
                    if sessions.isEmpty, !self.model.history.isLoading {
                        Text("Сессии не найдены").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .listStyle(.sidebar)
            }
        }
    }

    private var filesSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Файлы").font(.subheadline.weight(.semibold))
                Spacer()
                Button("Папка…") { self.model.chooseDirectory() }
                    .controlSize(.small)
            }
            .padding(10)
            Text(self.model.snapshot?.root ?? self.model.directory ?? "Выберите Git-проект")
                .font(.caption2).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 10).padding(.bottom, 8)
            Divider()
            if let error = self.model.errorMessage {
                ContentUnavailableView(
                    "Невозможно прочитать Git",
                    systemImage: "exclamationmark.triangle",
                    description: Text(error))
            } else if let snapshot = self.model.snapshot {
                if snapshot.files.isEmpty {
                    ContentUnavailableView("Изменений нет", systemImage: "checkmark.circle")
                } else {
                    List {
                        OutlineGroup(AgentFileTreeNode.build(snapshot.files), children: \.children) { node in
                            self.fileRow(node)
                        }
                    }
                    .listStyle(.sidebar)
                    if snapshot.isTruncated {
                        Text("Показаны первые \(GitWorktreeReader.maxFiles) файлов.")
                            .font(.caption2).foregroundStyle(.secondary).padding(7)
                    }
                }
            } else {
                ContentUnavailableView(
                    "Выберите проект",
                    systemImage: "folder.badge.questionmark",
                    description: Text("Нажмите «Папка…» или выберите агента."))
            }
        }
    }

    @ViewBuilder
    private func fileRow(_ node: AgentFileTreeNode) -> some View {
        if let file = node.change {
            Button {
                self.model.selectFile(file)
                if !self.model.isExpanded { self.toggleSize() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "doc.text")
                        .foregroundStyle(.secondary)
                    Text(node.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 3)
                    if let additions = file.additions, let deletions = file.deletions {
                        Text("+\(additions)").foregroundStyle(.green)
                        Text("−\(deletions)").foregroundStyle(.red)
                    } else {
                        Text(file.isUntracked ? "новый" : file.status)
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption.monospacedDigit())
            }
            .buttonStyle(.plain)
            .help(file.path)
        } else {
            HStack(spacing: 6) {
                Image(systemName: "folder")
                Text(node.name)
                Spacer()
                Text("\(node.fileCount)").foregroundStyle(.secondary)
            }
            .font(.caption)
        }
    }

    private var diffPreview: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(self.model.selectedFile ?? "Быстрый просмотр")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text("Только чтение").font(.caption2).foregroundStyle(.secondary)
            }
            .padding(12)
            Divider()
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(self.diffPreviewRows, id: \.offset) { _, line in
                        Text(String(line))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(self.diffColor(String(line)))
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            if self.diffLineCount > self.model.diffLineLimit {
                HStack {
                    Text("Показано \(self.model.diffLineLimit) из \(self.diffLineCount) строк")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Ещё 1200 строк") { self.model.diffLineLimit += 1200 }
                        .controlSize(.small)
                }
                .padding(10)
            }
        }
    }

    private var diffLineCount: Int {
        self.model.diffText.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    private var diffPreviewRows: [(offset: Int, element: Substring)] {
        let lines = self.model.diffText.split(separator: "\n", omittingEmptySubsequences: false)
        return Array(lines.prefix(self.model.diffLineLimit).enumerated())
    }

    private func diffColor(_ line: String) -> Color {
        if line.hasPrefix("+"), !line.hasPrefix("+++") { return .green }
        if line.hasPrefix("-"), !line.hasPrefix("---") { return .red }
        return .primary
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Text("Изменения проекта не доказывают авторство агента")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Button("Отчёт о расходах…", action: self.openCosts)
                .buttonStyle(.link)
                .font(.caption)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}
