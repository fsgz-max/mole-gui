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
                        let n = String(cString: name)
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
                    if name != "lo0" { out[name] = String(cString: host) }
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
