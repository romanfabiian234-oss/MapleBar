import AppKit
import CodexBarCore
import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class MacSystemMonitor {
    var sample: MacResourceSample?
    var cpuPercent: Double?
    @ObservationIgnored private var task: Task<Void, Never>?

    func start() {
        guard self.task == nil else { return }
        self.task = Task { [weak self] in
            while !Task.isCancelled {
                let sample = await Task.detached(priority: .utility) { MacResourceReader.sample() }.value
                guard let self, !Task.isCancelled else { return }
                self.cpuPercent = MacResourceSample.cpuPercent(
                    previous: self.sample?.cpuTicks,
                    current: sample.cpuTicks)
                self.sample = sample
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }

    func stop() {
        self.task?.cancel()
        self.task = nil
        self.cpuPercent = nil
        self.sample = nil
    }
}

struct MacSystemMonitorView: View {
    let monitor: MacSystemMonitor
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L("Mac Status"), systemImage: "waveform.path.ecg")
                .font(.system(size: 13, weight: .semibold))
            self.meter(
                "CPU",
                value: self.monitor.cpuPercent.map { String(format: "%.0f%%", $0) } ?? "Измерение…",
                fraction: (self.monitor.cpuPercent ?? 0) / 100)
            let sample = self.monitor.sample
            self.meter("RAM", value: self.memoryLabel, fraction: sample.flatMap { sample in
                sample.memoryUsed.map { Double($0) / Double(sample.memoryTotal) }
            } ?? 0)
            HStack {
                Text("Нагрев")
                Spacer()
                Circle().fill(self.thermalColor).frame(width: 6, height: 6)
                Text(self.thermalLabel)
            }
            HStack {
                Text("Нагрузка на память")
                Spacer()
                Text(sample?.memoryPressure ?? "Измерение…").foregroundStyle(.secondary)
            }
            if sample?.thermalState == .serious || sample?.thermalState == .critical {
                Label("Высокий нагрев. Уменьшите тяжёлую фоновую нагрузку.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.caption)
            }
        }
        .font(.system(size: 11))
        .padding(.horizontal, 18).padding(.vertical, 12)
        .frame(width: self.width, height: 200, alignment: .topLeading)
        .help(
            L("CPU covers all cores. RAM includes application, wired and compressed memory. " +
                "Heat is the macOS thermal state. Celsius is unavailable."))
    }

    private var memoryLabel: String {
        guard let sample = self.monitor.sample, let used = sample.memoryUsed else { return "Недоступно" }
        return String(
            format: "%.1f / %.0f ГБ",
            Double(used) / 1_073_741_824,
            Double(sample.memoryTotal) / 1_073_741_824)
    }

    private var thermalLabel: String {
        switch self.monitor.sample?.thermalState {
        case .nominal: "Нормальный"
        case .fair: "Повышенный"
        case .serious: "Высокий"
        case .critical: "Критический"
        default: "Недоступно"
        }
    }

    private var thermalColor: Color {
        switch self.monitor.sample?.thermalState {
        case .nominal: .green
        case .fair: .yellow
        case .serious, .critical: .orange
        default: .secondary
        }
    }

    private func meter(_ title: String, value: String, fraction: Double) -> some View {
        VStack(spacing: 5) {
            HStack { Text(title); Spacer(); Text(value).monospacedDigit().foregroundStyle(.secondary) }
            GeometryReader { geometry in
                Capsule().fill(.primary.opacity(0.09))
                    .overlay(alignment: .leading) {
                        Capsule().fill(Color.teal)
                            .frame(width: geometry.size.width * min(1, max(0, fraction)))
                    }
            }
            .frame(height: 4)
        }
    }
}

extension StatusItemController {
    func makeSystemMonitorMenuItem(width: CGFloat) -> NSMenuItem {
        let view = MacSystemMonitorView(monitor: self.systemMonitor, width: width)
        if self.menuCardRenderingEnabledForController {
            return self.makeMenuCardItem(view, id: "macSystemMonitor", width: width)
        }
        let item = NSMenuItem()
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: 200)
        item.view = hosting
        item.isEnabled = false
        return item
    }
}
