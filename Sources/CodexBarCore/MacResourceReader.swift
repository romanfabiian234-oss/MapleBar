import Foundation
#if canImport(Darwin)
import Darwin
#endif

public enum MacThermalState: Sendable {
    case nominal, fair, serious, critical, unavailable
}

public struct MacResourceSample: Sendable {
    public let cpuTicks: [UInt64]?
    public let memoryUsed: UInt64?
    public let memoryTotal: UInt64
    public let memoryPressure: String
    public let thermalState: MacThermalState
    public let sampledAt: Date

    public static func cpuPercent(previous: [UInt64]?, current: [UInt64]?) -> Double? {
        guard let previous, let current, previous.count == 4, current.count == 4 else { return nil }
        let delta = zip(current, previous)
            .map { UInt64(UInt32(truncatingIfNeeded: $0) &- UInt32(truncatingIfNeeded: $1)) }
        let total = delta.reduce(0.0) { $0 + Double($1) }
        guard total > 0 else { return nil }
        return min(100, max(0, 100 * (1 - Double(delta[2]) / total)))
    }
}

public struct AgentProcessResource: Sendable, Identifiable {
    public let id: Int32
    public let name: String
    public let residentBytes: UInt64
    public let cpuNanoseconds: UInt64
    public let startedAt: Date
}

public enum MacResourceReader {
    public static func sample() -> MacResourceSample {
        var ticks: [UInt64]?
        var used: UInt64?
        var pressure: Int32 = 0
        var thermal: MacThermalState = .unavailable
        #if canImport(Darwin)
        thermal = switch ProcessInfo.processInfo.thermalState {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: .unavailable
        }
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var cpu = host_cpu_load_info()
        var cpuCount = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let cpuStatus = withUnsafeMutablePointer(to: &cpu) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(cpuCount)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &cpuCount)
            }
        }
        if cpuStatus == KERN_SUCCESS {
            ticks = [UInt64(cpu.cpu_ticks.0), UInt64(cpu.cpu_ticks.1), UInt64(cpu.cpu_ticks.2), UInt64(cpu.cpu_ticks.3)]
        }
        var vm = vm_statistics64()
        var vmCount = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let vmStatus = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &vmCount)
            }
        }
        var pageSize: vm_size_t = 0
        if vmStatus == KERN_SUCCESS, host_page_size(host, &pageSize) == KERN_SUCCESS {
            used = self.usedMemoryBytes(
                vm: vm, pageSize: UInt64(pageSize), totalMemory: ProcessInfo.processInfo.physicalMemory)
        }
        var length = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &length, nil, 0) != 0 { pressure = 0 }
        #endif
        let pressureLabel = switch pressure {
        case 1: "Нормальная"
        case 2: "Повышенная"
        case 4: "Критическая"
        default: "Недоступно"
        }
        return MacResourceSample(
            cpuTicks: ticks,
            memoryUsed: used,
            memoryTotal: ProcessInfo.processInfo.physicalMemory,
            memoryPressure: pressureLabel,
            thermalState: thermal,
            sampledAt: Date())
    }

    #if canImport(Darwin)
    /// Anonymous pageable memory includes inactive app pages; reclaimable purgeable pages are excluded.
    /// Wired and physically occupied compressor pages are counted separately, without adding file cache.
    static func usedMemoryBytes(vm: vm_statistics64, pageSize: UInt64, totalMemory: UInt64) -> UInt64? {
        guard pageSize > 0, totalMemory > 0 else { return nil }
        let anonymous = UInt64(vm.internal_page_count)
        let appPages = anonymous - min(anonymous, UInt64(vm.purgeable_count))
        let pages = appPages + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)
        let (bytes, overflow) = pages.multipliedReportingOverflow(by: pageSize)
        return overflow ? nil : min(totalMemory, bytes)
    }
    #endif

    /// Only the selected agent's process tree. No arguments, environments or unrelated process contents.
    public static func processes(rootPID: Int32) -> [AgentProcessResource] {
        #if canImport(Darwin)
        guard let root = DarwinProcessEnumerator.bsdInfo(pid: rootPID) else { return [] }
        let records = DarwinProcessEnumerator.allPIDs().compactMap { pid -> (Int32, Int32)? in
            DarwinProcessEnumerator.bsdInfo(pid: pid).map { (pid, $0.ppid) }
        }
        var selected: Set<Int32> = [rootPID]
        var frontier: Set<Int32> = [rootPID]
        for _ in 0..<8 where !frontier.isEmpty {
            let children = Set(records.filter { frontier.contains($0.1) }.map(\.0)).subtracting(selected)
            selected.formUnion(children)
            frontier = children
        }
        guard DarwinProcessEnumerator.bsdInfo(pid: rootPID)?.startTime == root.startTime else { return [] }
        return self.resources(pids: Array(selected.sorted().prefix(128)))
        #else
        return []
        #endif
    }

    /// Shared provider processes are labeled separately when a desktop session has no dedicated PID.
    public static func sharedAgentProcesses(providerName: String) -> [AgentProcessResource] {
        #if canImport(Darwin)
        let name = providerName.lowercased()
        let pids = DarwinProcessEnumerator.allPIDs().filter { pid in
            guard let path = DarwinProcessEnumerator.executablePath(pid: pid)?.lowercased() else { return false }
            return URL(fileURLWithPath: path).lastPathComponent == name || path.contains("/\(name).app/")
        }
        return self.resources(pids: Array(pids.prefix(64)))
        #else
        return []
        #endif
    }

    #if canImport(Darwin)
    private static func resources(pids: [Int32]) -> [AgentProcessResource] {
        pids.compactMap { pid in
            guard let identity = DarwinProcessEnumerator.bsdInfo(pid: pid) else { return nil }
            var task = proc_taskinfo()
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, Int32(MemoryLayout<proc_taskinfo>.size)) ==
                MemoryLayout<proc_taskinfo>.size,
                DarwinProcessEnumerator.bsdInfo(pid: pid)?.startTime == identity.startTime else { return nil }
            let name = DarwinProcessEnumerator.executablePath(pid: pid).map {
                URL(fileURLWithPath: $0).lastPathComponent
            } ?? "Процесс"
            return AgentProcessResource(
                id: pid,
                name: name,
                residentBytes: task.pti_resident_size,
                cpuNanoseconds: task.pti_total_user + task.pti_total_system,
                startedAt: identity.startTime)
        }
    }
    #endif
}
