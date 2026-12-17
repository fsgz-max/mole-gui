import Foundation
import IOKit
import Darwin

/// CPU frequency and component power from IOReport (Apple Silicon), GPU time and disk I/O per process.
/// The private IOReport calls are loaded at run time; without them the values simply stay empty.
/// Used only on SystemMonitor's serial queue, never from two threads at once.
final class PerfReader: @unchecked Sendable {
    struct Sample {
        var freqAll: Double?    // MHz
        var freqE: Double?
        var freqP: Double?
        var cpuWatts: Double?
        var gpuWatts: Double?
        var aneWatts: Double?
    }

    private typealias CopyChannels = @convention(c) (CFString, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFMutableDictionary>?
    private typealias CreateSub = @convention(c) (UnsafeMutableRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?) -> Unmanaged<AnyObject>?
    private typealias CreateSamples = @convention(c) (AnyObject, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias Delta = @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias StrFn = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    private typealias CountFn = @convention(c) (CFDictionary) -> Int32
    private typealias NameFn = @convention(c) (CFDictionary, Int32) -> Unmanaged<CFString>?
    private typealias ValueFn = @convention(c) (CFDictionary, Int32) -> Int64

    private var subscription: AnyObject?
    private var subbed: CFMutableDictionary?
    private var previous: CFDictionary?
    private var previousAt = Date()
    private var createSamples: CreateSamples?
    private var delta: Delta?
    private var group: StrFn?, channel: StrFn?, unit: StrFn?
    private var stateCount: CountFn?, stateName: NameFn?, residency: ValueFn?, integer: ValueFn?
    private var eTable: [Double] = [], pTable: [Double] = []

    init() {
        guard let h = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW) else { return }
        func sym<T>(_ n: String, _ t: T.Type) -> T? { dlsym(h, n).map { unsafeBitCast($0, to: t) } }
        guard let copy = sym("IOReportCopyChannelsInGroup", CopyChannels.self),
              let sub = sym("IOReportCreateSubscription", CreateSub.self) else { return }
        createSamples = sym("IOReportCreateSamples", CreateSamples.self)
        delta = sym("IOReportCreateSamplesDelta", Delta.self)
        group = sym("IOReportChannelGetGroup", StrFn.self)
        channel = sym("IOReportChannelGetChannelName", StrFn.self)
        unit = sym("IOReportChannelGetUnitLabel", StrFn.self)
        stateCount = sym("IOReportStateGetCount", CountFn.self)
        stateName = sym("IOReportStateGetNameForIndex", NameFn.self)
        residency = sym("IOReportStateGetResidency", ValueFn.self)
        integer = sym("IOReportSimpleGetIntegerValue", ValueFn.self)

        var all: [Any] = []
        for (g, s) in [("CPU Stats", "CPU Core Performance States"), ("Energy Model", nil as String?)] {
            if let d = copy(g as CFString, s as CFString?, 0, 0, 0)?.takeRetainedValue() as NSDictionary?,
               let ch = d["IOReportChannels"] as? [Any] { all += ch }
        }
        guard !all.isEmpty else { return }
        let desired = NSMutableDictionary(dictionary: ["IOReportChannels": all]) as CFMutableDictionary
        var out: Unmanaged<CFMutableDictionary>?
        subscription = sub(nil, desired, &out, 0, nil)?.takeRetainedValue()
        subbed = out?.takeRetainedValue()
        eTable = Self.frequencies("voltage-states1-sram")
        pTable = Self.frequencies("voltage-states5-sram")
    }

    /// DVFS table from the power manager node: pairs of (frequency Hz, voltage), little-endian UInt32.
    static func frequencies(_ key: String) -> [Double] {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("pmgr"))
        guard service != 0 else { return [] }
        defer { IOObjectRelease(service) }
        guard let data = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Data else { return [] }
        var out: [Double] = []
        var i = 0
        while i + 8 <= data.count {
            let hz = data.subdata(in: i..<(i + 4)).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            if hz > 0 { out.append(Double(hz) / 1_000_000) }
            i += 8
        }
        return out
    }

    func read() -> Sample {
        var s = Sample()
        guard let subscription, let subbed, let createSamples, let delta,
              let now = createSamples(subscription, subbed, nil)?.takeRetainedValue() else { return s }
        let at = Date()
        defer { previous = now; previousAt = at }
        guard let prev = previous, let d = delta(prev, now, nil)?.takeRetainedValue() as NSDictionary?,
              let chans = d["IOReportChannels"] as? [CFDictionary] else { return s }
        let seconds = max(at.timeIntervalSince(previousAt), 0.1)
        var eSum = 0.0, eRes = 0.0, pSum = 0.0, pRes = 0.0
        for ch in chans {
            let g = group?(ch)?.takeUnretainedValue() as String? ?? ""
            let name = channel?(ch)?.takeUnretainedValue() as String? ?? ""
            if g == "CPU Stats", let stateCount, let stateName, let residency {
                let isE = name.hasPrefix("ECPU"), isP = name.hasPrefix("PCPU")
                guard isE || isP else { continue }
                let table = isE ? eTable : pTable
                var active = 0
                for i in 0..<stateCount(ch) {
                    let state = stateName(ch, i)?.takeUnretainedValue() as String? ?? ""
                    if state == "IDLE" || state == "DOWN" || state == "OFF" { continue }
                    let r = Double(residency(ch, i))
                    if active < table.count {
                        if isE { eSum += r * table[active]; eRes += r } else { pSum += r * table[active]; pRes += r }
                    }
                    active += 1
                }
            } else if g == "Energy Model", let integer {
                let u = unit?(ch)?.takeUnretainedValue() as String? ?? "mJ"
                let scale: Double = u == "nJ" ? 1e-9 : (u == "uJ" ? 1e-6 : 1e-3)
                let watts = Double(integer(ch, 0)) * scale / seconds
                switch name {
                case "CPU Energy": s.cpuWatts = watts > 0 ? watts : nil   // some macOS versions report 0 here
                case "GPU Energy": s.gpuWatts = watts
                case "ANE": s.aneWatts = watts
                default: break
                }
            }
        }
        if eRes > 0 { s.freqE = eSum / eRes }
        if pRes > 0 { s.freqP = pSum / pRes }
        if eRes + pRes > 0 { s.freqAll = (eSum + pSum) / (eRes + pRes) }
        return s
    }
}

struct ProcessUsage: Identifiable, Hashable {
    let pid: Int
    let name: String
    let value: Double       // percent for GPU, bytes/s for disk
    let value2: Double      // disk: written bytes/s
    var id: Int { pid }
}

/// GPU time per process from the graphics driver's user clients (what Stats shows as GPU top processes).
/// Used only on SystemMonitor's serial queue, never from two threads at once.
final class GPUProcessReader: @unchecked Sendable {
    private var last: [Int: (ns: UInt64, name: String)] = [:]
    private var lastAt = Date()

    func read() -> [ProcessUsage] {
        var now: [Int: (ns: UInt64, name: String)] = [:]
        // User clients are not matchable services: walk the children of each GPU in the registry.
        var clients: [io_registry_entry_t] = []
        var accels: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &accels) == KERN_SUCCESS else { return [] }
        var accel = IOIteratorNext(accels)
        while accel != 0 {
            var children: io_iterator_t = 0
            if IORegistryEntryGetChildIterator(accel, kIOServicePlane, &children) == KERN_SUCCESS {
                var child = IOIteratorNext(children)
                while child != 0 { clients.append(child); child = IOIteratorNext(children) }
                IOObjectRelease(children)
            }
            IOObjectRelease(accel)
            accel = IOIteratorNext(accels)
        }
        IOObjectRelease(accels)
        for service in clients {
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let p = props?.takeRetainedValue() as? [String: Any],
               let creator = p["IOUserClientCreator"] as? String {
                // "pid 400, WindowServer"
                let parts = creator.replacingOccurrences(of: "pid ", with: "").split(separator: ",", maxSplits: 1)
                if let pid = Int(parts.first ?? ""), parts.count == 2 {
                    let ns = (p["AppUsage"] as? [[String: Any]] ?? []).reduce(UInt64(0)) {
                        $0 + ((($1["accumulatedGPUTime"] as? NSNumber)?.uint64Value) ?? 0)
                    }
                    let name = parts[1].trimmingCharacters(in: .whitespaces)
                    now[pid] = ((now[pid]?.ns ?? 0) + ns, name)
                }
            }
            IOObjectRelease(service)
        }
        let at = Date()
        let dt = max(at.timeIntervalSince(lastAt), 0.1) * 1e9
        var out: [ProcessUsage] = []
        for (pid, v) in now {
            let before = last[pid]?.ns ?? v.ns
            let used = v.ns >= before ? Double(v.ns - before) : 0
            out.append(ProcessUsage(pid: pid, name: v.name, value: min(100, used / dt * 100), value2: 0))
        }
        last = now
        lastAt = at
        return out.sorted { $0.value > $1.value }
    }
}

/// Bytes read and written per process (proc_pid_rusage), for Stats-like disk top processes.
/// Used only on SystemMonitor's serial queue, never from two threads at once.
final class DiskProcessReader: @unchecked Sendable {
    private var last: [Int32: (r: UInt64, w: UInt64)] = [:]
    private var lastAt = Date()

    func read() -> [ProcessUsage] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(count) + 32)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        var now: [Int32: (r: UInt64, w: UInt64)] = [:]
        var names: [Int32: String] = [:]
        for pid in pids.prefix(Int(max(n, 0))) where pid > 0 {
            var info = rusage_info_v2()
            let ok = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
            }
            guard ok == 0 else { continue }
            now[pid] = (info.ri_diskio_bytesread, info.ri_diskio_byteswritten)
            if let l = last[pid], info.ri_diskio_bytesread > l.r || info.ri_diskio_byteswritten > l.w {
                var buf = [CChar](repeating: 0, count: 256)
                proc_name(pid, &buf, UInt32(buf.count))
                names[pid] = String(cBuffer: buf)
            }
        }
        let at = Date()
        let dt = max(at.timeIntervalSince(lastAt), 0.1)
        var out: [ProcessUsage] = []
        for (pid, name) in names {
            guard let v = now[pid], let l = last[pid] else { continue }
            out.append(ProcessUsage(pid: Int(pid), name: name.isEmpty ? "pid \(pid)" : name,
                                    value: Double(v.r &- l.r) / dt, value2: Double(v.w &- l.w) / dt))
        }
        last = now
        lastAt = at
        return out.sorted { $0.value + $0.value2 > $1.value + $1.value2 }
    }
}
