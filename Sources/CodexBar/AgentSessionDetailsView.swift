import AppKit
import CodexBarCore
import Observation
import SwiftUI

@MainActor
@Observable
final class AgentSessionDetailsModel {
    private let initialSession: AgentSession
    @ObservationIgnored private let latestSession: @MainActor () -> AgentSession?
    var session: AgentSession {
        self.latestSession() ?? self.initialSession
    }

    let isRemote: Bool
    let activity: AgentMonitorActivityModel
    var files: [GitChangedFile] = []
    var gitMessage = "Чтение изменений…"
    var gitRoot: String?
    @ObservationIgnored private let repositoryDirectory: @MainActor () -> String?
    @ObservationIgnored let chooseRepository: @MainActor () -> Void
    var processes: [AgentProcessResource] = []
    var cpuByPID: [Int32: Double] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?

    init(
        session: AgentSession,
        isRemote: Bool,
        latestSession: @escaping @MainActor () -> AgentSession? = { nil },
        repositoryDirectory: @escaping @MainActor () -> String? = { nil },
        chooseRepository: @escaping @MainActor () -> Void = {},
        loader: @escaping AgentMonitorActivityModel.CachedUsageLoader)
    {
        self.initialSession = session
        self.latestSession = latestSession
        self.repositoryDirectory = repositoryDirectory
        self.chooseRepository = chooseRepository
        self.isRemote = isRemote
        self.activity = AgentMonitorActivityModel(cachedUsageLoader: loader)
    }

    func start() {
        guard self.task == nil, !self.isRemote else { return }
        self.gitMessage = "Чтение изменений…"
        self.gitRoot = nil
        self.activity.select(self.session)
        self.task = Task { [weak self] in
            guard let self else { return }
            if let cwd = self.repositoryDirectory() ?? self.session.cwd {
                let cancellation = GitWorktreeCancellation()
                do {
                    let snapshot = try await withTaskCancellationHandler {
                        try await Task.detached(priority: .utility) {
                            try GitWorktreeReader(cancellation: cancellation).snapshot(at: cwd)
                        }.value
                    } onCancel: { cancellation.cancel() }
                    guard !Task.isCancelled else { return }
                    self.gitRoot = snapshot.root
                    self.files = snapshot.files
                    self.gitMessage = snapshot.isTruncated ? "Первые 300 файлов проекта" : "Изменения проекта"
                } catch {
                    guard !Task.isCancelled else { return }
                    self.gitMessage = AgentSessionGitRepositories.message(for: error)
                }
            } else { self.gitMessage = "Рабочая папка неизвестна" }
            let providerName = self.session.provider.rawValue
            var previous: [Int32: AgentProcessResource] = [:]
            var previousAt = ContinuousClock.now
            while !Task.isCancelled {
                let pid = self.session.pid
                let records = await Task.detached(priority: .utility) {
                    if let pid { return MacResourceReader.processes(rootPID: pid) }
                    return MacResourceReader.sharedAgentProcesses(providerName: providerName)
                }.value
                guard !Task.isCancelled else { return }
                let now = ContinuousClock.now
                let elapsed = previousAt.duration(to: now).components
                let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
                self.cpuByPID = Dictionary(uniqueKeysWithValues: records.compactMap { record in
                    guard let old = previous[record.id], old.startedAt == record.startedAt,
                          record.cpuNanoseconds >= old.cpuNanoseconds, seconds > 0 else { return nil }
                    return (record.id, Double(record.cpuNanoseconds - old.cpuNanoseconds) / 1e9 / seconds * 100)
                })
                self.processes = records.sorted { $0.residentBytes > $1.residentBytes }
                previous = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
                previousAt = now
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }

    func stop() {
        self.task?.cancel()
        self.task = nil
        self.activity.clear()
        self.files = []
        self.gitRoot = nil
        self.processes = []
        self.cpuByPID = [:]
    }
}

@MainActor
final class AgentSessionDetailsMenu: NSMenu, NSMenuDelegate {
    private let model: AgentSessionDetailsModel

    init(model: AgentSessionDetailsModel) {
        self.model = model
        super.init(title: "Информация о сессии")
        self.delegate = self
        let item = NSMenuItem()
        let view = NSHostingView(rootView: AgentSessionDetailsView(model: model, chooseRepository: { [weak self] in
            let parent = self?.supermenu
            self?.cancelTracking()
            parent?.cancelTracking()
            DispatchQueue.main.async { model.chooseRepository() }
        }))
        view.frame = NSRect(x: 0, y: 0, width: 360, height: 480)
        item.view = view
        self.addItem(item)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func menuWillOpen(_: NSMenu) { self.model.start() }
    func menuDidClose(_: NSMenu) { self.model.stop() }
}

private struct AgentSessionDetailsView: View {
    let model: AgentSessionDetailsModel
    let chooseRepository: @MainActor () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Label(self.model.session.provider.rawValue.capitalized, systemImage: "terminal")
                        .font(.headline)
                    Text(self.model.session.sessionName ?? self.model.session.projectName ?? "Сессия агента")
                        .font(.subheadline).lineLimit(2)
                    Text(AgentSessionPresentation.stateLabel(self.model.session.state))
                        .foregroundStyle(self.model.session.state == .active ? .green : .secondary)
                }
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Проект: \(self.model.session.projectName ?? "—")")
                        let session = self.model.session
                        let start = session.startedAt?.formatted(date: .abbreviated, time: .shortened) ?? "—"
                        let age = AgentSessionPresentation.interval(since: session.startedAt, now: context.date)
                        let activity = AgentSessionPresentation.interval(
                            since: session.lastActivityAt,
                            now: context.date)
                        Text("Начало: \(start)")
                        Text("С начала сессии: \(age)")
                        Text("Последняя активность: \(activity) назад")
                        Text("ID: \(self.model.session.id)").textSelection(.enabled)
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                if self.model.isRemote {
                    Text("Подробности доступны на удалённом компьютере.").foregroundStyle(.secondary)
                } else {
                    self.usage
                    Divider()
                    self.changes
                    Divider()
                    self.processList
                }
            }
            .font(.system(size: 11))
            .padding(16)
            .frame(width: 360, alignment: .leading)
        }
    }

    private var usage: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Токены и действия", systemImage: "chart.bar").fontWeight(.semibold)
            if let usage = self.model.activity.sessionUsage {
                let tokens = CodexWorkspacesInspectorPresentation.projection.displayedTokens(for: usage.totals)
                HStack { Text("Токены"); Spacer(); Text(tokens?.formatted() ?? "—").monospacedDigit() }
                HStack { Text("Модель"); Spacer(); Text(usage.topModel ?? "—").lineLimit(1) }
                HStack { Text("Стоимость · оценка"); Spacer(); Text(self.costLabel(usage.costEstimate)) }
                if self.model.activity.usageIsPartial || usage.hasUnknownCost {
                    Text("Неполные данные расходов").foregroundStyle(.secondary)
                }
                if let date = self.model.activity.usageSnapshotAt {
                    Text("Кеш от \(date.formatted(date: .omitted, time: .shortened)) · исторические данные")
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(self.model.activity.isUsageLoading ? "Чтение кеша…" : "Расходы отсутствуют в локальном кеше")
                    .foregroundStyle(.secondary)
            }
            if self.model.activity.isLoading {
                ProgressView().controlSize(.small)
            } else if let message = self.model.activity.message {
                Text(message).foregroundStyle(.secondary)
            }
            ForEach(self.model.activity.operations.prefix(4)) { operation in
                HStack {
                    Text(operation.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Image(systemName: operation.needsAttention ? "exclamationmark.circle" : "clock")
                        .foregroundStyle(operation.needsAttention ? .orange : .secondary)
                    Text(operation.completedAt.formatted(date: .omitted, time: .shortened)).foregroundStyle(.secondary)
                }
            }
            if self.model.activity.isPartial { Text("Частичная история").foregroundStyle(.secondary) }
        }
    }

    private func costLabel(_ estimate: CodexLocalCostEstimate) -> String {
        switch CodexWorkspacesCost(
            estimate: CodexWorkspacesInspectorPresentation.projection.displayedCost(for: estimate))
        {
        case let .known(value): value.formatted(.currency(code: "USD"))
        case let .partial(value): "≥ " + value.formatted(.currency(code: "USD"))
        case .hidden, .unavailable: "—"
        }
    }

    private var changes: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(self.model.gitMessage, systemImage: "doc.text").fontWeight(.semibold)
            if let root = self.model.gitRoot {
                Text(root).lineLimit(2).truncationMode(.middle).foregroundStyle(.secondary)
            }
            Button("Выбрать репозиторий…", action: self.chooseRepository)
                .buttonStyle(.link)
            if self.model.files.isEmpty, self.model.gitMessage == "Изменения проекта" {
                Text("Изменённые файлы не обнаружены").foregroundStyle(.secondary)
            }
            ForEach(self.model.files.prefix(6)) { file in
                HStack {
                    Text(file.path).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(file.additions.map { "+\($0)" } ?? file.status).foregroundStyle(.green)
                    if let count = file.deletions { Text("−\(count)").foregroundStyle(.red) }
                }
            }
            if self.model.files
                .count > 6 { Text("Ещё \(self.model.files.count - 6) файлов в мониторе").foregroundStyle(.secondary) }
            Text("Изменения проекта могут принадлежать нескольким агентам.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var processList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(self.model.session.pid == nil ? "Общие процессы агента" : "Процессы сессии", systemImage: "cpu")
                .fontWeight(.semibold)
            if self.model.session.pid == nil {
                Text(L("No dedicated session PID is known. These processes serve the application and other sessions."))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if self.model.processes.isEmpty {
                Text("Доступный процесс сессии не определён").foregroundStyle(.secondary)
            }
            ForEach(self.model.processes.prefix(6)) { process in
                HStack {
                    Text("\(process.name) · \(process.id)").lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(self.model.cpuByPID[process.id].map { String(format: "%.0f%%", $0) } ?? "—")
                        .monospacedDigit()
                    Text(ByteCountFormatter.string(fromByteCount: Int64(process.residentBytes), countStyle: .memory))
                        .monospacedDigit().foregroundStyle(.secondary)
                }
            }
            Text(
                L("Process CPU is per core. RAM is resident memory. A process may serve several sessions."))
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}
