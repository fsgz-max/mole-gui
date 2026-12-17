import Foundation
import Darwin

/// Native readers for CPU, memory, uptime and processes (the same kernel calls Stats uses),
/// cheap enough to run every second for the menu bar.
func sysctlInt(_ name: String) -> Int? {
    var value: Int64 = 0
    var size = MemoryLayout<Int64>.size
    guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
    if size == 4 { return Int(Int32(truncatingIfNeeded: value)) }
    return Int(value)
}

struct CPUSample {
    var total: Double = 0      // 0…100
    var user: Double = 0
    var system: Double = 0
    var cores: [Double] = []
    var eCores = 0
    var pCores = 0
    var load: (Double, Double, Double) = (0, 0, 0)
}

/// Used only on SystemMonitor's serial queue, never from two threads at once.
final class CPUReader: @unchecked Sendable {
    private typealias Ticks = (user: UInt32, system: UInt32, idle: UInt32, nice: UInt32)
    private var previous: [Ticks] = []
    let eCores = sysctlInt("hw.perflevel1.logicalcpu") ?? 0
    let pCores = sysctlInt("hw.perflevel0.logicalcpu") ?? 0

    func read() -> CPUSample? {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        var current: [Ticks] = []
        for i in 0..<Int(count) {
            let base = Int(CPU_STATE_MAX) * i
            current.append((UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
                            UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
                            UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
                            UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])))
        }
        defer { previous = current }
        guard previous.count == current.count else { return nil }

        var s = CPUSample(eCores: eCores, pCores: pCores)
        var tu: Double = 0, ts: Double = 0, tt: Double = 0
        for (now, before) in zip(current, previous) {
            let u = Double(now.user &- before.user) + Double(now.nice &- before.nice)
            let sy = Double(now.system &- before.system)
            let idle = Double(now.idle &- before.idle)
            let all = u + sy + idle
            s.cores.append(all > 0 ? (u + sy) / all * 100 : 0)
            tu += u; ts += sy; tt += all
        }
        if tt > 0 {
            s.user = tu / tt * 100
            s.system = ts / tt * 100
            s.total = s.user + s.system
        }
        var avg = [Double](repeating: 0, count: 3)
        if getloadavg(&avg, 3) == 3 { s.load = (avg[0], avg[1], avg[2]) }
        return s
    }
}

struct MemorySample {
    var total: UInt64 = 0
    var used: UInt64 = 0
    var app: UInt64 = 0
    var wired: UInt64 = 0
    var compressed: UInt64 = 0
    /// Size of the data in the compressor before compression.
    var compressedOriginal: UInt64 = 0
    var cached: UInt64 = 0
    var free: UInt64 = 0
    var swapUsed: UInt64 = 0
    var swapTotal: UInt64 = 0
    var pressure = 1          // 1 normal, 2 warning, 4 critical
    var level = 0             // memory load 0…100, as Stats shows it
    var usedPercent: Double { total > 0 ? Double(used) / Double(total) * 100 : 0 }
}

enum MemoryReader {
    static func read() -> MemorySample? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        var pageSize = vm_size_t(0)
        host_page_size(mach_host_self(), &pageSize)    // the kernel's page (16 KB on Apple Silicon, also under Rosetta)
        let page = UInt64(pageSize)
        var m = MemorySample()
        m.total = UInt64(sysctlInt("hw.memsize") ?? 0)
        // The same split Activity Monitor shows.
        let internalPages = UInt64(stats.internal_page_count)
        let purgeable = UInt64(stats.purgeable_count)
        m.app = (internalPages > purgeable ? internalPages - purgeable : 0) * page
        m.wired = UInt64(stats.wire_count) * page
        m.compressed = UInt64(stats.compressor_page_count) * page
        m.compressedOriginal = UInt64(stats.total_uncompressed_pages_in_compressor) * page
        m.cached = (UInt64(stats.external_page_count) + purgeable) * page
        m.used = m.app + m.wired + m.compressed
        m.free = m.total > m.used ? m.total - m.used : 0

        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
            m.swapUsed = swap.xsu_used
            m.swapTotal = swap.xsu_total
        }
        m.pressure = sysctlInt("kern.memorystatus_vm_pressure_level") ?? 1
        if let free = sysctlInt("kern.memorystatus_level") { m.level = max(0, min(100, 100 - free)) }
        return m
    }
}

enum SystemClock {
    static var bootTime: Date? {
        var tv = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &tv, &size, nil, 0) == 0 else { return nil }
        return Date(timeIntervalSince1970: Double(tv.tv_sec))
    }

    static func uptimeText() -> String {
        guard let boot = bootTime else { return "—" }
        let s = Int(Date().timeIntervalSince(boot))
        let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
        return d > 0 ? "\(d) дн \(h) ч" : "\(h) ч \(m) мин"
    }
}

struct ProcessInfoRow: Identifiable, Hashable {
    let pid: Int
    let name: String
    let cpu: Double
    let memory: UInt64
    /// How many processes this row stands for (an app with its helpers).
    var count = 1
    /// The app bundle the processes belong to, for its icon.
    var bundle: String? = nil
    var id: Int { pid }
}

enum ProcessList {
    /// Top processes by CPU (sortByMemory = false) or by memory, via `ps`.
    /// `byApp` adds up an app's helpers (Claude Helper, Renderer…) into one row named after the app.
    static func top(sortByMemory: Bool, limit: Int = 8, byApp: Bool = false) -> [ProcessInfoRow] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = [byApp ? "-Aeo" : "-Aceo", "pid=,pcpu=,rss=,comm=", sortByMemory ? "-m" : "-r"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return parse(String(decoding: data, as: UTF8.self), sortByMemory: sortByMemory, limit: limit, byApp: byApp)
    }

    static func parse(_ text: String, sortByMemory: Bool, limit: Int, byApp: Bool) -> [ProcessInfoRow] {
        var rows: [ProcessInfoRow] = []
        var groups: [String: ProcessInfoRow] = [:]
        var order: [String] = []
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard parts.count == 4, let pid = Int(parts[0]), let cpu = Double(parts[1].replacingOccurrences(of: ",", with: ".")),
                  let rss = UInt64(parts[2]) else { continue }
            let command = String(parts[3])
            guard byApp else {
                rows.append(ProcessInfoRow(pid: pid, name: command, cpu: cpu, memory: rss * 1024))
                if rows.count >= limit { break }
                continue
            }
            let bundle = MemoryDoctor.bundleRoot(command)
            let key = bundle ?? command
            if let g = groups[key] {
                groups[key] = ProcessInfoRow(pid: g.pid, name: g.name, cpu: g.cpu + cpu, memory: g.memory + rss * 1024,
                                             count: g.count + 1, bundle: bundle)
            } else {
                order.append(key)
                groups[key] = ProcessInfoRow(pid: pid, name: bundle.map(appName) ?? toolName(command), cpu: cpu,
                                             memory: rss * 1024, bundle: bundle)
            }
        }
        guard byApp else { return rows }
        let all = order.compactMap { groups[$0] }
        return Array(all.sorted { sortByMemory ? $0.memory > $1.memory : $0.cpu > $1.cpu }.prefix(limit))
    }

    nonisolated(unsafe) private static var names: [String: String] = [:]
    private static let namesLock = NSLock()

    /// "Claude", "Mole GUI": the name Finder shows for the bundle.
    static func appName(_ bundle: String) -> String {
        namesLock.lock(); defer { namesLock.unlock() }
        if let hit = names[bundle] { return hit }
        var name = FileManager.default.displayName(atPath: bundle)
        if name.hasSuffix(".app") { name.removeLast(4) }
        names[bundle] = name
        return name
    }

    /// A process outside any app: its file name, drivers without the "com.apple.DriverKit-" prefix.
    static func toolName(_ command: String) -> String {
        let name = (command as NSString).lastPathComponent
        return name.hasPrefix("com.apple.DriverKit-") ? String(name.dropFirst("com.apple.DriverKit-".count)) : name
    }
}
