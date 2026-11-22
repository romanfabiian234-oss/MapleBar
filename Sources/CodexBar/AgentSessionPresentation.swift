import CodexBarCore
import Foundation

/// Session age and last activity intentionally use different clocks and labels.
enum AgentSessionPresentation {
    static func stateLabel(_ state: AgentSession.State) -> String {
        switch state {
        case .active: "Работает"
        case .idle: "Ожидание"
        case .completed: "Завершён"
        }
    }

    static func interval(since date: Date?, now: Date) -> String {
        guard let date else { return "—" }
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return "\(seconds) с" }
        if seconds < 3600 { return "\(seconds / 60) мин" }
        if seconds < 86400 { return "\(seconds / 3600) ч \(seconds % 3600 / 60) мин" }
        return "\(seconds / 86400) д \(seconds % 86400 / 3600) ч"
    }

    static func subtitle(_ session: AgentSession, now: Date) -> String {
        let age = self.interval(since: session.startedAt, now: now)
        let activity = self.interval(since: session.lastActivityAt, now: now)
        return "\(session.dialect?.rawValue ?? session.provider.rawValue) · \(self.stateLabel(session.state))" +
            " · с начала \(age) · активность \(activity) назад"
    }

    static func sorted(_ sessions: [AgentSession]) -> [AgentSession] {
        sessions.sorted {
            let lhs = $0.lastActivityAt ?? $0.startedAt ?? .distantPast
            let rhs = $1.lastActivityAt ?? $1.startedAt ?? .distantPast
            return lhs == rhs ? $0.id < $1.id : lhs > rhs
        }
    }
}
