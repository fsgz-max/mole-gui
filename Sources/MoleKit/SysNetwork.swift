import Foundation
import Darwin

/// Network byte counters (64-bit, from the routing sysctl), local addresses and disk space.
enum NetworkReader {
    struct Counters { var rx: UInt64; var tx: UInt64 }

    /// Bytes received/sent per interface since boot.
    static func counters() -> [String: Counters] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        guard sysctl(&mib, 6, nil, &len, nil, 0) == 0, len > 0 else { return [:] }
        var buf = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, 6, &buf, &len, nil, 0) == 0 else { return [:] }
        var out: [String: Counters] = [:]
        buf.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= len {
                let hdr = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                if Int32(hdr.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= len {
                    let h2 = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE) + 1)
                    if if_indextoname(UInt32(h2.ifm_index), &name) != nil {
                        let n = String(cBuffer: name)
                        out[n] = Counters(rx: h2.ifm_data.ifi_ibytes, tx: h2.ifm_data.ifi_obytes)
                    }
                }
                guard hdr.ifm_msglen > 0 else { break }
                offset += Int(hdr.ifm_msglen)
            }
        }
        return out
    }

    /// Physical interfaces only: a VPN tunnel (utun) would count the same traffic twice.
    static func isPhysical(_ name: String) -> Bool { name.hasPrefix("en") }

    /// IPv4 addresses of active interfaces, e.g. ["en0": "192.168.1.10"].
    static func addresses() -> [String: String] {
        var out: [String: String] = [:]
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return out }
        defer { freeifaddrs(ifap) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            let ifa = cur.pointee
            if let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let name = String(cString: ifa.ifa_name)
                    if name != "lo0" { out[name] = String(cBuffer: host) }
                }
            }
            p = ifa.ifa_next
        }
        return out
    }
}

struct DiskSpace {
    var name = "Macintosh HD"
    var total: Int64 = 0
    var free: Int64 = 0
    var usedPercent: Double { total > 0 ? Double(total - free) / Double(total) * 100 : 0 }

    static func read() -> DiskSpace {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeLocalizedNameKey]
        let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys)
        return DiskSpace(name: v?.volumeLocalizedName ?? "Macintosh HD",
                         total: Int64(v?.volumeTotalCapacity ?? 0),
                         free: v?.volumeAvailableCapacityForImportantUsage ?? 0)
    }
}

/// Traffic per process from `nettop` (bytes since each process started); speeds are the change between two reads.
/// Used only on SystemMonitor's serial queue, never from two threads at once.
final class NetProcessReader: @unchecked Sendable {
    private var last: [Int: (rx: UInt64, tx: UInt64)] = [:]
    private var lastAt = Date()

    func read() -> [ProcessUsage] {
        let text = Shell.run("/usr/bin/nettop", ["-P", "-L", "1", "-J", "bytes_in,bytes_out", "-x"])
        let (now, names) = Self.parse(text)
        let at = Date()
        let dt = max(at.timeIntervalSince(lastAt), 0.1)
        var out: [ProcessUsage] = []
        for (pid, v) in now {
            guard let l = last[pid], v.rx >= l.rx, v.tx >= l.tx, v.rx > l.rx || v.tx > l.tx else { continue }
            out.append(ProcessUsage(pid: pid, name: names[pid] ?? "pid \(pid)",
                                    value: Double(v.rx - l.rx) / dt, value2: Double(v.tx - l.tx) / dt))
        }
        last = now
        lastAt = at
        return out.sorted { $0.value + $0.value2 > $1.value + $1.value2 }
    }

    /// "Safari.3387,613238,257386," → pid 3387: in 613238, out 257386.
    static func parse(_ text: String) -> ([Int: (rx: UInt64, tx: UInt64)], [Int: String]) {
        var now: [Int: (rx: UInt64, tx: UInt64)] = [:]
        var names: [Int: String] = [:]
        for line in text.split(separator: "\n") {
            let f = line.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count >= 3, let dot = f[0].lastIndex(of: "."),
                  let pid = Int(f[0][f[0].index(after: dot)...]), let rx = UInt64(f[1]), let tx = UInt64(f[2]) else { continue }
            now[pid] = (rx, tx)
            names[pid] = String(f[0][..<dot])
        }
        return (now, names)
    }
}
