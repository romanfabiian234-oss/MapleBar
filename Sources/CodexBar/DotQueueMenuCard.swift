import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
final class DotQueueMenuPresence {
    var active = false
    var refreshID = 0
}

@MainActor
final class DotQueueCardHost: NSHostingView<DotQueueMenuCard> {
    private let presence: DotQueueMenuPresence

    init(width: CGFloat) {
        let presence = DotQueueMenuPresence()
        self.presence = presence
        super.init(rootView: DotQueueMenuCard(presence: presence, width: width))
        self.frame = NSRect(x: 0, y: 0, width: width, height: 342)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    required init(rootView: DotQueueMenuCard) {
        self.presence = rootView.presence
        super.init(rootView: rootView)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        self.presence.active = self.window != nil
    }

    func setTracking(_ isTracking: Bool) {
        self.presence.active = isTracking
    }

    func refreshNow() {
        self.presence.active = true
        self.presence.refreshID &+= 1
    }
}

struct DotQueueMenuCard: View {
    let presence: DotQueueMenuPresence
    let width: CGFloat
    @AppStorage("mapleDotQueueSourceV1") private var storedSource = ""
    @State private var snapshot: DotQueueSnapshot?
    @State private var receivedAt: Date?
    @State private var readFailed = false
    @State private var now = Date()

    private struct RefreshKey: Equatable {
        let visible: Bool
        let source: String
        let generation: Int
    }

    private var source: DotQueueSource? {
        DotQueueSource.saved(self.storedSource)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                UsageMenuCardTitleView(title: "Dots")
                Spacer()
                Text(verbatim: self.source?.repository.split(separator: "/").last.map(String.init) ?? "")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let receivedAt {
                HStack(spacing: 5) {
                    Text(dotQueueText("dot_queue_fetched"))
                    Text(receivedAt, style: .relative)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Divider()
            if let source, let snapshot, let receivedAt {
                self.sections(source: source, snapshot: snapshot, receivedAt: receivedAt)
            } else {
                Text(dotQueueText(self.source == nil ? "dot_queue_tab_connect_hint" :
                        self.readFailed ? "dot_queue_unreachable" : "dot_queue_loading"))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Divider()
            HStack(spacing: 6) {
                Image(systemName: "speedometer")
                Text(dotQueueText("dot_queue_private_limits_unknown"))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, UsageMenuCardLayout.horizontalPadding)
        .padding(.vertical, UsageMenuCardLayout.sectionTopPadding)
        .frame(width: self.width, height: 342, alignment: .topLeading)
        .environment(\.locale, codexBarLocalizedLocale())
        .onChange(of: self.storedSource) { _, _ in
            self.snapshot = nil
            self.receivedAt = nil
            self.readFailed = false
        }
        .task(id: RefreshKey(
            visible: self.presence.active,
            source: self.storedSource,
            generation: self.presence.refreshID))
        {
            await self.refreshWhileVisible()
        }
    }

    private func sections(source: DotQueueSource, snapshot: DotQueueSnapshot, receivedAt: Date) -> some View {
        let status = snapshot.status(now: self.now, fetchedAt: receivedAt, lastRequestFailed: self.readFailed)
        return VStack(alignment: .leading, spacing: 7) {
            Label(dotQueueText(status.localizedKey), systemImage: status.systemImage)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            if let active = snapshot.lease, status == .reserved {
                Text(verbatim: active.id)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            HStack(spacing: 5) {
                Text(dotQueueText("dot_queue_next_estimate"))
                Spacer()
                if !snapshot.paused, let due = source.nextScheduledEstimate(after: self.now) {
                    Text(due, format: .dateTime.hour().minute()).monospacedDigit()
                } else {
                    Text(verbatim: "—")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Divider()
            HStack {
                Text(dotQueueText("dot_queue_plan")).font(.subheadline.bold())
                Spacer()
                Text(verbatim: "\(snapshot.tasks.count - snapshot.unfinished.count) / \(snapshot.tasks.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(
                value: Double(snapshot.tasks.count - snapshot.unfinished.count),
                total: Double(max(1, snapshot.tasks.count)))
                .tint(.teal)
                .accessibilityLabel(dotQueueText("dot_queue_completion_accessibility"))
            ForEach(Array(snapshot.unfinished.prefix(2))) { item in
                HStack {
                    Text(verbatim: item.id).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(dotQueueText(item.state == "blocked" ? "dot_queue_blocked" :
                            snapshot.isReady(item) ? "dot_queue_tab_queued" : "dot_queue_dependencies"))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .font(.caption)
            }
            if snapshot.unfinished.count > 2 {
                Text(verbatim: "+\(snapshot.unfinished.count - 2)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let last = snapshot.last {
                Divider()
                Text(dotQueueText("dot_queue_latest")).font(.subheadline.bold())
                Text(verbatim: String(last.result.prefix(150)))
                    .font(.caption)
                    .lineLimit(2)
                Text(last.at, format: .dateTime.month(.abbreviated).day().hour().minute())
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func refreshWhileVisible() async {
        guard self.presence.active, let source = self.source else { return }
        while !Task.isCancelled, self.presence.active {
            do {
                let result = try await DotQueueReader.fetch(source)
                guard !Task.isCancelled else { return }
                self.snapshot = result
                self.receivedAt = Date()
                self.readFailed = false
            } catch {
                guard !Task.isCancelled else { return }
                self.readFailed = true
            }
            self.now = Date()
            do {
                try await Task.sleep(for: .seconds(self.readFailed ? 90 : 30))
            } catch { return }
        }
    }
}

extension DotQueueSnapshot.Status {
    var localizedKey: String {
        switch self {
        case .reserved: "dot_queue_reserved"
        case .ready: "dot_queue_ready"
        case .waiting: "dot_queue_waiting"
        case .idle: "dot_queue_idle"
        case .paused: "dot_queue_paused"
        case .stale: "dot_queue_stale"
        case .reconcile: "dot_queue_reconcile"
        }
    }

    var systemImage: String {
        switch self {
        case .reserved: "arrow.triangle.2.circlepath"
        case .stale, .reconcile: "exclamationmark.triangle"
        case .paused: "pause.circle"
        case .ready, .waiting: "clock"
        case .idle: "checkmark.circle"
        }
    }
}

extension StatusItemController {
    func addDotQueueTab(to menu: NSMenu, width: CGFloat) {
        let item = NSMenuItem()
        item.representedObject = "dotQueueCard"
        item.view = DotQueueCardHost(width: width)
        item.isEnabled = false
        menu.addItem(item)
        menu.addItem(.separator())
    }

    func dotQueueCard(in menu: NSMenu?) -> DotQueueCardHost? {
        menu?.items.lazy.compactMap { $0.view as? DotQueueCardHost }.first
    }
}
