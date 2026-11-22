import AppKit
import CodexBarCore
import Foundation
import Observation

/// Explicit local associations; a chat folder may contain several unrelated repositories.
@MainActor
@Observable
final class AgentSessionGitRepositories {
    static let defaultsKey = "agentSessionGitRepositories"
    private var paths: [String: String]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        self.paths = (defaults.dictionary(forKey: Self.defaultsKey) as? [String: String] ?? [:])
            .filter { $0.value.hasPrefix("/") }
    }

    static func key(for session: AgentSession) -> String {
        Data([session.host, session.provider.rawValue, session.id].joined(separator: "\u{1f}").utf8)
            .base64EncodedString()
    }

    func directory(for session: AgentSession) -> String? {
        if let explicit = self.paths[Self.key(for: session)] { return explicit }
        // Provider-specific by design: Codex forks can retain the parent's session_meta header.
        if !self.paths.isEmpty, session.provider == .codex,
           let transcript = session.transcriptPath,
           let metadata = CodexRolloutFirstLineParser.read(from: URL(fileURLWithPath: transcript)),
           metadata.sessionID != session.id, let cwd = session.cwd, metadata.cwd == cwd
        {
            var parent = session
            parent.id = metadata.sessionID
            if let inherited = self.paths[Self.key(for: parent)] { return inherited }
        }
        return session.cwd
    }

    func connect(_ directory: String, to session: AgentSession) {
        guard directory.hasPrefix("/"), !directory.contains("\0") else { return }
        self.paths[Self.key(for: session)] = URL(fileURLWithPath: directory).standardizedFileURL.path
        self.defaults.set(self.paths, forKey: Self.defaultsKey)
    }

    static func message(for error: Error) -> String {
        switch error as? GitWorktreeError {
        case .notRepository: "В папке сессии нет репозитория. Выберите папку проекта."
        case .timedOut: "Чтение репозитория заняло слишком много времени. Попробуйте ещё раз."
        case .tooMuchOutput: "Изменений слишком много для безопасного предпросмотра."
        case .invalidPath: "Папка репозитория недоступна. Выберите другую папку."
        default: "Не удалось прочитать репозиторий. Проверьте доступ к папке и наличие Git."
        }
    }
}

@MainActor
final class AgentSessionRepositoryPicker {
    static let shared = AgentSessionRepositoryPicker()
    private var panel: NSOpenPanel?
    private var task: Task<Void, Never>?

    func choose(
        for session: AgentSession?,
        repositories: AgentSessionGitRepositories,
        completion: @escaping @MainActor (String) -> Void = { _ in })
    {
        guard self.panel == nil, self.task == nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Подключить"
        panel.message = "Выберите папку Git-репозитория для этой сессии. Файлы проекта не изменяются."
        if let session, let directory = repositories.directory(for: session) {
            panel.directoryURL = URL(fileURLWithPath: directory)
        }
        self.panel = panel
        NSApp.activate()
        panel.begin { [weak self] response in
            guard let self else { return }
            self.panel = nil
            guard response == .OK, let directory = panel.url?.path else { return }
            self.task = Task { [weak self] in
                defer { self?.task = nil }
                do {
                    let root = try await Task.detached(priority: .utility) {
                        try GitWorktreeReader().snapshot(at: directory).root
                    }.value
                    if let session { repositories.connect(root, to: session) }
                    completion(root)
                } catch {
                    let alert = NSAlert()
                    alert.messageText = "Репозиторий не подключён"
                    alert.informativeText = AgentSessionGitRepositories.message(for: error)
                    alert.runModal()
                }
            }
        }
    }
}
