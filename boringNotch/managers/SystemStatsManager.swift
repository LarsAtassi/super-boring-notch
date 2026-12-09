//
//  SystemStatsManager.swift
//  boringNotch
//
//  CPU, GPU, memory, network and disk figures for the Stats panel. Everything
//  is read from the kernel's own counters; nothing here needs a permission.
//

import Combine
import Darwin
import Defaults
import Foundation
import IOKit

/// One line of the Stats panel.
enum SystemStatMetric: String, Codable, CaseIterable, Identifiable, Defaults.Serializable {
    case cpu
    case gpu
    case memory
    case network
    case disk

    var id: String { rawValue }

    /// The three letters the panel has room for.
    var shortTitle: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "RAM"
        case .network: return "NET"
        case .disk: return "SSD"
        }
    }

    var title: String {
        switch self {
        case .cpu: return "Processor"
        case .gpu: return "Graphics"
        case .memory: return "Memory"
        case .network: return "Network"
        case .disk: return "Disk"
        }
    }
}

extension Defaults.Keys {
    /// Show the stats as a panel in the Home grid.
    static let showSystemStatsPanel = Key<Bool>("showSystemStatsPanel", default: false)
    /// Which lines the panel shows. Their order is fixed; this is only a set.
    static let systemStatsMetrics = Key<[SystemStatMetric]>(
        "systemStatsMetrics",
        default: SystemStatMetric.allCases
    )
}

/// What the panel draws: the latest reading of everything, plus a short
/// history of the figures that are worth a graph.
struct SystemStats: Equatable {
    enum MemoryPressure: Equatable {
        case normal, warning, critical
    }

    /// Share of all cores that was busy, 0...1. Nil until there are two
    /// readings to compare.
    var cpu: Double?
    /// Busiest graphics device, 0...1. Nil where the system does not say.
    var gpu: Double?

    var memoryUsed: UInt64 = 0
    var memoryTotal: UInt64 = 0
    var memoryPressure: MemoryPressure = .normal

    /// Bytes per second over the last interval.
    var download: Double?
    var upload: Double?

    var diskFree: Int64?
    var diskTotal: Int64?

    var thermalState: ProcessInfo.ThermalState = .nominal

    /// Oldest first, each 0...1.
    var cpuHistory: [Double] = []
    var gpuHistory: [Double] = []
    /// Oldest first, bytes per second.
    var downloadHistory: [Double] = []

    var memoryFraction: Double {
        memoryTotal > 0 ? min(1, Double(memoryUsed) / Double(memoryTotal)) : 0
    }

    var diskUsedFraction: Double? {
        guard let diskFree, let diskTotal, diskTotal > 0 else { return nil }
        return min(1, max(0, 1 - Double(diskFree) / Double(diskTotal)))
    }
}

@MainActor
final class SystemStatsManager: ObservableObject {
    static let shared = SystemStatsManager()

    @Published private(set) var stats = SystemStats()
    /// Whether this Mac reports a graphics load at all. Settled by the first
    /// reading, so the panel does not gain a line a moment after it appears.
    @Published private(set) var reportsGPU = false

    /// Seconds between readings.
    static let interval: TimeInterval = 2
    /// Readings kept for the graphs: a minute and a half.
    static let historyLength = 45
    /// The disk fills slowly and is the one figure that costs a file-system
    /// call, so it is read on every fifteenth tick.
    private static let diskEvery = 15

    private var sampler = SystemStatsSampler()
    private var timer: Timer?
    private var observation: AnyCancellable?
    private var ticks = 0

    private init() {}

    /// Follows the setting from now on. Called once at launch.
    func activate() {
        guard observation == nil else { return }
        observation = Defaults.publisher(.showSystemStatsPanel)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] change in
                self?.setEnabled(change.newValue)
            }
    }

    private func setEnabled(_ enabled: Bool) {
        timer?.invalidate()
        timer = nil

        guard enabled else {
            // Nothing is measured while the panel is off.
            stats = SystemStats()
            sampler = SystemStatsSampler()
            ticks = 0
            return
        }

        // The first reading only sets the baseline the second is compared
        // with, so take it now rather than when the notch is first opened.
        sample()
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
        timer.tolerance = 0.4
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func sample() {
        var next = stats
        let reading = sampler.read(includingDisk: ticks % Self.diskEvery == 0)
        ticks += 1

        next.cpu = reading.cpu
        next.gpu = reading.gpu
        next.memoryUsed = reading.memoryUsed
        next.memoryTotal = reading.memoryTotal
        next.memoryPressure = reading.memoryPressure
        next.download = reading.download
        next.upload = reading.upload
        next.thermalState = ProcessInfo.processInfo.thermalState
        if let disk = reading.disk {
            next.diskFree = disk.free
            next.diskTotal = disk.total
        }

        if let cpu = reading.cpu { Self.push(cpu, onto: &next.cpuHistory) }
        if let gpu = reading.gpu { Self.push(gpu, onto: &next.gpuHistory) }
        if let download = reading.download { Self.push(download, onto: &next.downloadHistory) }

        if reading.gpu != nil, !reportsGPU { reportsGPU = true }
        stats = next
    }

    private static func push(_ value: Double, onto history: inout [Double]) {
        history.append(value)
        if history.count > historyLength {
            history.removeFirst(history.count - historyLength)
        }
    }
}

// MARK: - Reading the counters

/// Reads the kernel's counters and turns the running totals into rates.
/// Holds the previous totals; otherwise free of state and of the main actor.
struct SystemStatsSampler {
    struct Reading {
        var cpu: Double?
        var gpu: Double?
        var memoryUsed: UInt64 = 0
        var memoryTotal: UInt64 = 0
        var memoryPressure: SystemStats.MemoryPressure = .normal
        var download: Double?
        var upload: Double?
        var disk: (free: Int64, total: Int64)?
    }

    private struct CPUTicks {
        var user: UInt32, system: UInt32, idle: UInt32, nice: UInt32
    }

    private struct InterfaceBytes {
        var received: UInt32, sent: UInt32
    }

    private let host = mach_host_self()
    private var lastCPU: CPUTicks?
    private var lastNetwork: [String: InterfaceBytes] = [:]
    private var lastNetworkTime: TimeInterval?

    mutating func read(includingDisk: Bool) -> Reading {
        var reading = Reading()
        reading.cpu = readCPU()
        reading.gpu = Self.readGPU()
        if let memory = readMemory() {
            reading.memoryUsed = memory.used
            reading.memoryTotal = memory.total
        }
        reading.memoryPressure = Self.readMemoryPressure()
        if let network = readNetwork() {
            reading.download = network.download
            reading.upload = network.upload
        }
        if includingDisk { reading.disk = Self.readDisk() }
        return reading
    }

    // MARK: CPU

    /// The kernel counts ticks spent in each state since boot, summed over
    /// every core. The load is the busy share of the ticks since last time.
    private mutating func readCPU() -> Double? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride
        )
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        let now = CPUTicks(
            user: info.cpu_ticks.0,
            system: info.cpu_ticks.1,
            idle: info.cpu_ticks.2,
            nice: info.cpu_ticks.3
        )
        defer { lastCPU = now }
        guard let last = lastCPU else { return nil }

        // The counters are 32 bits wide and wrap; wrapping subtraction gives
        // the right difference across a wrap.
        let busy = UInt64(now.user &- last.user)
            + UInt64(now.system &- last.system)
            + UInt64(now.nice &- last.nice)
        let total = busy + UInt64(now.idle &- last.idle)
        guard total > 0 else { return nil }
        return Double(busy) / Double(total)
    }

    // MARK: GPU

    /// Graphics drivers publish a "Device Utilization %" in the I/O registry.
    /// With more than one device, the busiest is the one worth showing.
    private static func readGPU() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOAccelerator"),
            &iterator
        ) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        var busiest: Double?
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }

            guard let property = IORegistryEntryCreateCFProperty(
                service,
                "PerformanceStatistics" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue(),
                let statistics = property as? [String: Any],
                let percent = statistics["Device Utilization %"] as? NSNumber
            else { continue }

            let load = min(1, max(0, percent.doubleValue / 100))
            busiest = max(busiest ?? 0, load)
        }
        return busiest
    }

    // MARK: Memory

    /// "Memory used" the way Activity Monitor counts it: app memory plus
    /// wired plus compressed. Cached files are left out, because the system
    /// gives that memory back the moment something needs it.
    private func readMemory() -> (used: UInt64, total: UInt64)? {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride
        )
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        var pageSize: vm_size_t = 0
        guard host_page_size(host, &pageSize) == KERN_SUCCESS, pageSize > 0 else { return nil }

        let app = UInt64(info.internal_page_count) - min(
            UInt64(info.purgeable_count),
            UInt64(info.internal_page_count)
        )
        let pages = app + UInt64(info.wire_count) + UInt64(info.compressor_page_count)
        let total = ProcessInfo.processInfo.physicalMemory
        return (min(pages * UInt64(pageSize), total), total)
    }

    /// The kernel's own verdict on memory: 1 is fine, 2 is tight, 4 is out.
    /// A better signal than the share in use, which sits high on a healthy Mac.
    private static func readMemoryPressure() -> SystemStats.MemoryPressure {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else {
            return .normal
        }
        switch level {
        case 4: return .critical
        case 2: return .warning
        default: return .normal
        }
    }

    // MARK: Network

    /// Bytes in and out per second, summed over the physical interfaces.
    ///
    /// Only `en*` (Wi-Fi, Ethernet, tethering) is counted. A VPN's traffic
    /// crosses its tunnel interface and then a physical one, so adding the
    /// tunnels in would count it twice.
    private mutating func readNetwork() -> (download: Double, upload: Double)? {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0, let first = addresses else { return nil }
        defer { freeifaddrs(addresses) }

        var current: [String: InterfaceBytes] = [:]
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            guard let address = entry.pointee.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_LINK),
                  let data = entry.pointee.ifa_data else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            guard name.hasPrefix("en") else { continue }

            let counters = data.assumingMemoryBound(to: if_data.self).pointee
            current[name] = InterfaceBytes(received: counters.ifi_ibytes, sent: counters.ifi_obytes)
        }

        let now = ProcessInfo.processInfo.systemUptime
        defer {
            lastNetwork = current
            lastNetworkTime = now
        }
        guard let then = lastNetworkTime, now - then > 0.2 else { return nil }

        var received: UInt64 = 0
        var sent: UInt64 = 0
        for (name, bytes) in current {
            // An interface that was not there last time has no difference yet.
            guard let last = lastNetwork[name] else { continue }
            received += UInt64(bytes.received &- last.received)
            sent += UInt64(bytes.sent &- last.sent)
        }
        let elapsed = now - then
        return (Double(received) / elapsed, Double(sent) / elapsed)
    }

    // MARK: Disk

    /// Space on the volume the user's files live on. "Important usage" is the
    /// figure Finder shows: it counts space the system can free on demand.
    private static func readDisk() -> (free: Int64, total: Int64)? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? home.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeTotalCapacityKey,
        ]),
            let free = values.volumeAvailableCapacityForImportantUsage,
            let total = values.volumeTotalCapacity, total > 0
        else { return nil }
        return (free, Int64(total))
    }
}

// MARK: - Wording

enum SystemStatsFormat {
    static func percent(_ fraction: Double?) -> String {
        guard let fraction else { return "–" }
        return "\(Int((min(1, max(0, fraction)) * 100).rounded()))%"
    }

    /// A transfer rate in as few characters as will do: "0K", "340K", "1.2M",
    /// "34M", "1.2G". Per second is understood.
    static func compactRate(_ bytesPerSecond: Double?) -> String {
        guard let bytesPerSecond else { return "–" }
        let kilo = max(0, bytesPerSecond) / 1000
        if kilo < 999.5 { return "\(Int(kilo.rounded()))K" }
        let mega = kilo / 1000
        if mega < 9.95 { return String(format: "%.1fM", mega) }
        if mega < 999.5 { return "\(Int(mega.rounded()))M" }
        return String(format: "%.1fG", mega / 1000)
    }

    /// The same rate spelled out, for tooltips and wide panels.
    static func rate(_ bytesPerSecond: Double?) -> String {
        guard let bytesPerSecond else { return "–" }
        let kilo = max(0, bytesPerSecond) / 1000
        if kilo < 999.5 { return "\(Int(kilo.rounded())) KB/s" }
        let mega = kilo / 1000
        if mega < 9.95 { return String(format: "%.1f MB/s", mega) }
        if mega < 999.5 { return "\(Int(mega.rounded())) MB/s" }
        return String(format: "%.1f GB/s", mega / 1000)
    }

    /// Memory in the binary gigabytes it is sold in: "11.2", "16".
    static func memoryGigabytes(_ bytes: UInt64) -> String {
        let gigabytes = Double(bytes) / 1_073_741_824
        let rounded = (gigabytes * 10).rounded() / 10
        return rounded == rounded.rounded()
            ? String(format: "%.0f", rounded)
            : String(format: "%.1f", rounded)
    }

    /// Disk space in the decimal units Finder uses: "412 GB", "1.2 TB".
    static func diskSpace(_ bytes: Int64) -> String {
        let gigabytes = Double(max(0, bytes)) / 1_000_000_000
        if gigabytes >= 999.5 { return String(format: "%.1f TB", gigabytes / 1000) }
        if gigabytes >= 9.95 { return "\(Int(gigabytes.rounded())) GB" }
        return String(format: "%.1f GB", gigabytes)
    }
}
