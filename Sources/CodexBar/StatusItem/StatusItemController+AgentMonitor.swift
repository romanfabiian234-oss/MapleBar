import AppKit

extension StatusItemController {
    @objc func openAgentMonitor(_: Any?) {
        AgentMonitorPresenter.shared.present(
            sessions: self.agentSessions,
            cachedUsageLoader: { [weak self] in
                guard let self else { return nil }
                let configuration = CodexWorkspacesWindowController.inspectorConfiguration(
                    store: self.store, settings: self.settings)
                return await self.store.costUsageFetcher.loadCachedCodexLocalProjectUsageSnapshot(
                    codexHomePath: configuration.codexHomePath,
                    historyDays: configuration.historyDays,
                    hidePersonalInfo: configuration.hidePersonalInfo)
            },
            usageRevision: { [weak self] in
                guard let self else { return nil }
                return AgentMonitorUsageRevision(
                    configuration: CodexWorkspacesWindowController.inspectorConfiguration(
                        store: self.store, settings: self.settings),
                    // Provider-specific by design: only Codex publishes the Workspaces usage snapshot.
                    tokenPublicationRevision: self.store.tokenSnapshotPublicationRevision(for: .codex))
            },
            openCosts: { [weak self] in
                guard let self else { return }
                CodexWorkspacesPresenter.shared.present(store: self.store, settings: self.settings)
            })
    }
}
