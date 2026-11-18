import CodexBarCore
import SwiftUI

/// Read-only summary of completed operations; inputs and outputs are never loaded here.
struct AgentMonitorActivityView: View {
    @Bindable var model: AgentMonitorActivityModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Действия агента")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Обновить") { self.model.reload() }
                    .disabled(self.model.isLoading)
                    .controlSize(.small)
            }
            .padding(12)
            Divider()
            self.usageSummary
            Divider()

            if self.model.isLoading {
                ProgressView("Чтение журнала…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let message = self.model.message {
                ContentUnavailableView(
                    "История действий",
                    systemImage: "clock.arrow.circlepath",
                    description: Text(message))
            } else {
                List(self.model.operations) { operation in
                    HStack(spacing: 10) {
                        Image(systemName: self.icon(for: operation.kind))
                            .foregroundStyle(operation.needsAttention ? .red : .secondary)
                            .frame(width: 19)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(self.title(for: operation))
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(operation.completedAt.formatted(date: .omitted, time: .standard))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 6)
                        if let milliseconds = operation.durationMilliseconds {
                            Text(self.duration(milliseconds))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text(self.outcome(for: operation.outcome))
                            .font(.caption2)
                            .foregroundStyle(operation.needsAttention ? .red : .secondary)
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.plain)
            }

            Divider()
            HStack {
                Text(self.model.isPartial ? "Частичные данные" : "Завершённые действия")
                Spacer()
                if let lastLoadedAt = self.model.lastLoadedAt {
                    Text(lastLoadedAt.formatted(date: .omitted, time: .shortened))
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(10)
        }
    }

    private var usageSummary: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let usage = self.model.sessionUsage {
                HStack(alignment: .top, spacing: 14) {
                    self.metric(
                        "Токены",
                        value: CodexWorkspacesInspectorPresentation.projection
                            .displayedTokens(for: usage.totals)?.formatted() ?? "—")
                    self.metric("Стоимость (оценка)", value: self.estimatedCost(for: usage.costEstimate))
                    self.metric("Модель", value: usage.topModel ?? "—")
                }
                if self.model.usageIsPartial || usage.hasUnknownCost {
                    Text("Неполные данные")
                        .foregroundStyle(.secondary)
                        .font(.caption2)
                }
                if let date = self.model.usageSnapshotAt {
                    HStack(spacing: 5) {
                        Text("Кеш от \(date.formatted(date: .abbreviated, time: .shortened))")
                        if let days = self.model.usageHistoryDays {
                            Text("· \(days) дн.")
                        }
                        Text("· не в реальном времени")
                    }
                    .foregroundStyle(.secondary)
                    .font(.caption2)
                }
            } else if self.model.isUsageLoading {
                ProgressView("Чтение кеша расходов…")
                    .controlSize(.small)
            } else {
                Text("Нет кешированных расходов для этой сессии. Откройте отчёт и обновите панель.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
    }

    private func metric(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func estimatedCost(for estimate: CodexLocalCostEstimate) -> String {
        switch CodexWorkspacesCost(
            estimate: CodexWorkspacesInspectorPresentation.projection.displayedCost(for: estimate))
        {
        case let .known(value):
            return value.formatted(.currency(code: "USD"))
        case let .partial(knownUSD):
            return "≥ " + knownUSD.formatted(.currency(code: "USD"))
        case .unavailable, .hidden:
            return "—"
        }
    }

    private func title(for operation: SessionToolOperation) -> String {
        switch operation.kind {
        case .command: "Команда"
        case .mcp: "MCP: \(operation.name)"
        case .dynamic: "Инструмент: \(operation.name)"
        case .fileChange: "Изменение файла"
        case .webSearch: "Поиск в интернете"
        case .image: "Изображение"
        case .extensionItem: "Расширение"
        }
    }

    private func icon(for kind: SessionToolOperation.Kind) -> String {
        switch kind {
        case .command: "terminal"
        case .mcp, .dynamic: "wrench.and.screwdriver"
        case .fileChange: "doc.badge.ellipsis"
        case .webSearch: "globe"
        case .image: "photo"
        case .extensionItem: "puzzlepiece.extension"
        }
    }

    private func outcome(for outcome: SessionToolOperation.Outcome) -> String {
        switch outcome {
        case .completed: "Готово"
        case .nonzeroExit: "Код ошибки"
        case .toolError: "Ошибка"
        case .declined: "Отклонено"
        case .unknown: "Неизвестно"
        }
    }

    private func duration(_ milliseconds: Double) -> String {
        if milliseconds < 1000 { return "\(Int(milliseconds)) мс" }
        return String(format: "%.1f с", milliseconds / 1000)
    }
}
