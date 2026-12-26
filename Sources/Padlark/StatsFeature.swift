import Darwin
import PadCore
import SwiftUI

/// Processor, memory, disk and network, read only while the view is on screen.
final class StatsFeature: IslandFeature, ObservableObject {
    struct Figures: Equatable {
        var cpu, down, up: Double?
        var memoryUsed, memoryTotal, diskFree, diskTotal: Double
    }

    let id = "stats"
    @Published private(set) var figures: Figures?
    private let sampler = SystemSampler()

    var tool: IslandTool? {
        IslandTool(id: id, title: "Stats", symbol: "gauge.medium") { [self] in AnyView(StatsView(feature: self)) }
    }

    func start(_ model: IslandModel) {}
    func stop() { figures = nil }

    /// Shows made-up figures, for rendering.
    func preview(_ figures: Figures) { self.figures = figures }

    /// Runs until the view is gone, which cancels it.
    @MainActor func follow() async {
        await sampler.begin()
        var wait = 0.5
        while !Task.isCancelled {
            let next = await sampler.sample()
            guard !Task.isCancelled else { return }
            if let next, next != figures { figures = next }
            try? await Task.sleep(for: .seconds(wait), tolerance: .seconds(0.2))
            wait = 2
        }
    }
}

/// Reads the totals, off the main thread.
private actor SystemSampler {
    private var last: SystemReading?
    private var figures: StatsFeature.Figures?
    private var disk: (at: Double, free: Double, total: Double)?

    /// Rates need two readings; an old one would average over the time between.
    func begin() { last = nil }

    func sample() -> StatsFeature.Figures? {
        let uptime = ProcessInfo.processInfo.systemUptime
        if SystemReading.diskIsDue(last: disk?.at, at: uptime) {
            let space = SystemReading.disk()
            disk = (uptime, space.free, space.total)
        }
        guard let disk, let now = SystemReading.now(disk: (disk.free, disk.total)) else { return nil }
        let traffic = last.flatMap { now.traffic(since: $0) }
        figures = .init(cpu: last.flatMap { now.cpu(since: $0) } ?? figures?.cpu,
                        down: traffic?.down ?? figures?.down, up: traffic?.up ?? figures?.up,
                        memoryUsed: now.memoryUsed, memoryTotal: now.memoryTotal,
                        diskFree: now.diskFree, diskTotal: now.diskTotal)
        last = now
        return figures
    }
}

extension SystemReading {
    static func disk() -> (free: Double, total: Double) {
        let values = try? URL(fileURLWithPath: "/System/Volumes/Data")
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        return (Double(values?.volumeAvailableCapacityForImportantUsage ?? 0), Double(values?.volumeTotalCapacity ?? 0))
    }

    static func now(disk: (free: Double, total: Double)) -> SystemReading? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }

        var load = host_cpu_load_info(), loadCount = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / 4)
        let loaded = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(loadCount)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &loadCount) }
        }
        var memory = vm_statistics64(), memoryCount = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / 4)
        let counted = withUnsafeMutablePointer(to: &memory) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(memoryCount)) { host_statistics64(host, HOST_VM_INFO64, $0, &memoryCount) }
        }
        var page: vm_size_t = 0
        guard loaded == KERN_SUCCESS, counted == KERN_SUCCESS, host_page_size(host, &page) == KERN_SUCCESS else { return nil }
        // User, system, idle, nice.
        let ticks = load.cpu_ticks
        // As Activity Monitor adds it up: apps, wired and compressed.
        let apps = Double(memory.internal_page_count) - Double(memory.purgeable_count)
        let used = max(apps, 0) + Double(memory.wire_count) + Double(memory.compressor_page_count)

        return SystemReading(at: ProcessInfo.processInfo.systemUptime, busy: ticks.0 &+ ticks.1 &+ ticks.3, idle: ticks.2,
                             network: interfaces(), memoryUsed: used * Double(page),
                             memoryTotal: Double(ProcessInfo.processInfo.physicalMemory),
                             diskFree: disk.free, diskTotal: disk.total)
    }

    /// Wi-Fi and wired. Others, such as a VPN's, carry the same bytes again.
    private static func interfaces() -> [String: (received: UInt32, sent: UInt32)] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [:] }
        defer { freeifaddrs(list) }
        var result: [String: (received: UInt32, sent: UInt32)] = [:]
        for entry in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let entry = entry?.pointee, entry.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), let data = entry.ifa_data else { continue }
            let name = String(cString: entry.ifa_name)
            guard name.hasPrefix("en") else { continue }
            let totals = data.assumingMemoryBound(to: if_data.self).pointee
            result[name] = (totals.ifi_ibytes, totals.ifi_obytes)
        }
        return result
    }
}

struct StatsView: View {
    @ObservedObject var feature: StatsFeature
    /// Off for rendering to a file.
    var live = true

    var body: some View {
        let now = feature.figures
        HStack(spacing: 8) {
            tile("cpu", "CPU", now?.cpu.map { "\(Int(($0 * 100).rounded()))%" }, "in use", now?.cpu)
            tile("memorychip", "Memory", now.map { Amount.memory($0.memoryUsed) },
                 now.map { "of \(Amount.memory($0.memoryTotal))" }, now.map { $0.memoryUsed / max($0.memoryTotal, 1) })
            tile("internaldrive", "Disk", now.map { Amount.disk($0.diskFree) }, "free",
                 now.map { 1 - $0.diskFree / max($0.diskTotal, 1) })
            network(now)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { if live { await feature.follow() } }
    }

    private func tile(_ symbol: String, _ title: String, _ value: String?, _ note: String?, _ level: Double?) -> some View {
        frame(symbol, title) {
            Text(value ?? "\u{2013}").font(.system(size: 17, weight: .medium)).monospacedDigit().minimumScaleFactor(0.7)
            Text(note ?? " ").font(.system(size: 10)).foregroundStyle(Ink.dim)
            Spacer(minLength: 0)
            GeometryReader { bar in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(white: 0.27))
                    Capsule().fill(Ink.text).frame(width: bar.size.width * min(max(level ?? 0, 0), 1))
                }
            }
            .frame(height: 4)
        }
    }

    private func network(_ now: StatsFeature.Figures?) -> some View {
        frame("network", "Network") {
            Spacer(minLength: 0)
            ForEach([("arrow.down", now?.down), ("arrow.up", now?.up)], id: \.0) { symbol, rate in
                HStack(spacing: 4) {
                    Image(systemName: symbol).font(.system(size: 9, weight: .semibold)).foregroundStyle(Ink.dim)
                    Text(rate.map(Amount.rate) ?? "\u{2013}").font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .minimumScaleFactor(0.8)
                }
                .frame(height: 20)
            }
            Spacer(minLength: 0)
        }
    }

    private func frame<Content: View>(_ symbol: String, _ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 10)).frame(width: 14)
                Text(title).font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(Ink.dim).padding(.bottom, 4)
            content()
        }
        .lineLimit(1)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading).frame(height: 104)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Ink.tile))
        .accessibilityElement(children: .combine)
    }
}
