import AppKit

extension StatusItemController {
    @objc func openAgentMonitor(_: Any?) {
        AgentMonitorPresenter.shared.present(sessions: self.agentSessions) { [weak self] in
            guard let self else { return }
            CodexWorkspacesPresenter.shared.present(store: self.store, settings: self.settings)
        }
    }
}
