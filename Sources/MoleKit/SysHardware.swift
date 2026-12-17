import Foundation
import IOKit
import IOKit.ps

/// Battery, GPU, temperature sensors, disk activity and Bluetooth batteries from IOKit.
private func registryProperties(_ service: io_registry_entry_t) -> [String: Any] {
    var props: Unmanaged<CFMutableDictionary>?
    guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
          let dict = props?.takeRetainedValue() as? [String: Any] else { return [:] }
    return dict
}

private func forEachService(_ className: String, _ body: ([String: Any]) -> Void) {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator) == KERN_SUCCESS else { return }
    defer { IOObjectRelease(iterator) }
    var service = IOIteratorNext(iterator)
    while service != 0 {
        body(registryProperties(service))
        IOObjectRelease(service)
        service = IOIteratorNext(iterator)
    }
}

private func int(_ any: Any?) -> Int? { (any as? NSNumber)?.intValue }

struct BatterySample {
    var present = false
    var percent = 0
    var charging = false
    var onAC = false
    var minutesLeft: Int?       // to empty, or to full while charging
    var cycles: Int?
    var healthPercent: Int?     // max capacity vs design
    var adapterWatts: Int?
    var systemWatts: Double?    // what the Mac draws now
    var batteryWatts: Double?   // + charging, − discharging
}

enum BatteryReader {
    static func read() -> BatterySample {
        var b = BatterySample()
        let blob = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let list = IOPSCopyPowerSourcesList(blob).takeRetainedValue() as [CFTypeRef]
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            b.present = true
            let cur = int(d[kIOPSCurrentCapacityKey]) ?? 0, max = int(d[kIOPSMaxCapacityKey]) ?? 100
            b.percent = max > 0 ? cur * 100 / max : cur
            b.charging = d[kIOPSIsChargingKey] as? Bool ?? false
            b.onAC = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            let t = int(b.charging ? d[kIOPSTimeToFullChargeKey] : d[kIOPSTimeToEmptyKey]) ?? -1
            b.minutesLeft = t > 0 ? t : nil
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if service != 0 {
            defer { IOObjectRelease(service) }
            let p = registryProperties(service)
            b.cycles = int(p["CycleCount"])
            let data = p["BatteryData"] as? [String: Any] ?? [:]
            if let raw = int(p["AppleRawMaxCapacity"] ?? data["AppleRawMaxCapacity"]),
               let design = int(p["DesignCapacity"] ?? data["DesignCapacity"]), design > 0 {
                b.healthPercent = min(100, raw * 100 / design)
            }
            b.adapterWatts = int((p["AdapterDetails"] as? [String: Any])?["Watts"])
            if let mv = int(p["Voltage"]), let ma = (p["Amperage"] as? NSNumber)?.int64Value {
                b.batteryWatts = Double(mv) * Double(Int64(truncatingIfNeeded: ma)) / 1_000_000
            }
            if let load = int((p["PowerTelemetryData"] as? [String: Any])?["SystemLoad"]) {
                b.systemWatts = Double(load) / 1000
            }
        }
        return b
    }
}

struct GPUSample {
    var name = "GPU"
    var cores: Int?
    var utilization: Double?    // 0…100
    var renderer: Double?
    var tiler: Double?
    var memoryInUse: UInt64?
}

enum GPUReader {
    static func read() -> GPUSample {
        var g = GPUSample()
        forEachService("IOAccelerator") { p in
            guard let stats = p["PerformanceStatistics"] as? [String: Any] else { return }
            if let m = p["model"] as? String { g.name = m }
            g.cores = int(p["gpu-core-count"]) ?? g.cores
            if let u = int(stats["Device Utilization %"]) { g.utilization = Double(u) }
            if let r = int(stats["Renderer Utilization %"]) { g.renderer = Double(r) }
            if let t = int(stats["Tiler Utilization %"]) { g.tiler = Double(t) }
            if let m = (stats["In use system memory"] as? NSNumber)?.uint64Value { g.memoryInUse = m }
        }
        return g
    }
}

/// Bytes read/written by all disks since boot; the monitor turns deltas into speeds.
enum DiskIOReader {
    static func totals() -> (read: UInt64, write: UInt64) {
        var r: UInt64 = 0, w: UInt64 = 0
        forEachService("IOBlockStorageDriver") { p in
            guard let s = p["Statistics"] as? [String: Any] else { return }
            r += (s["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            w += (s["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
        }
        return (r, w)
    }
}

struct BluetoothDevice: Identifiable, Hashable {
    let name: String
    let battery: Int?
    var id: String { name }
}

enum BluetoothReader {
    /// Connected accessories that report a battery level (keyboards, mice, AirPods…).
    static func read() -> [BluetoothDevice] {
        var out: [BluetoothDevice] = []
        forEachService("AppleDeviceManagementHIDEventService") { p in
            guard let name = p["Product"] as? String, let pct = int(p["BatteryPercent"]),
                  !out.contains(where: { $0.name == name }) else { return }
            out.append(BluetoothDevice(name: name, battery: pct))
        }
        return out
    }
}

struct SensorReading: Identifiable, Hashable {
    let name: String
    let celsius: Double
    var id: String { name }
}

/// Temperature sensors through the IOHIDEventSystem (Apple Silicon), loaded at run time
/// the way Stats does it. Returns nothing if the private calls are not available.
/// Used only on SystemMonitor's serial queue, never from two threads at once.
final class SensorReader: @unchecked Sendable {
    private typealias CreateFn = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias SetMatchingFn = @convention(c) (AnyObject, CFDictionary) -> Int32
    private typealias CopyServicesFn = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias CopyPropertyFn = @convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?
    private typealias CopyEventFn = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias FloatValueFn = @convention(c) (AnyObject, Int32) -> Double

    private var client: AnyObject?
    private var copyServices: CopyServicesFn?
    private var copyProperty: CopyPropertyFn?
    private var copyEvent: CopyEventFn?
    private var floatValue: FloatValueFn?

    init() {
        guard let h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW) else { return }
        func sym<T>(_ name: String, _ type: T.Type) -> T? {
            dlsym(h, name).map { unsafeBitCast($0, to: type) }
        }
        guard let create = sym("IOHIDEventSystemClientCreate", CreateFn.self),
              let setMatching = sym("IOHIDEventSystemClientSetMatching", SetMatchingFn.self) else { return }
        copyServices = sym("IOHIDEventSystemClientCopyServices", CopyServicesFn.self)
        copyProperty = sym("IOHIDServiceClientCopyProperty", CopyPropertyFn.self)
        copyEvent = sym("IOHIDServiceClientCopyEvent", CopyEventFn.self)
        floatValue = sym("IOHIDEventGetFloatValue", FloatValueFn.self)
        guard let c = create(kCFAllocatorDefault)?.takeRetainedValue() else { return }
        let matching = ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary
        _ = setMatching(c, matching)
        client = c
    }

    func read() -> [SensorReading] {
        guard let client, let copyServices, let copyProperty, let copyEvent, let floatValue,
              let services = copyServices(client)?.takeRetainedValue() as? [AnyObject] else { return [] }
        let temperatureEvent: Int64 = 15
        var out: [SensorReading] = []
        for service in services {
            guard let name = copyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String,
                  let event = copyEvent(service, temperatureEvent, 0, 0)?.takeRetainedValue() else { continue }
            let value = floatValue(event, Int32(temperatureEvent << 16))
            if value > 0 && value < 130 { out.append(SensorReading(name: name, celsius: value)) }
        }
        return out.sorted { $0.name < $1.name }
    }

    /// CPU ≈ average of die sensors, GPU, SSD and battery, like Stats' summary.
    static func summary(_ list: [SensorReading]) -> [SensorReading] {
        func avg(_ match: (String) -> Bool) -> Double? {
            let v = list.filter { match($0.name) }.map(\.celsius)
            return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
        }
        var out: [SensorReading] = []
        if let c = avg({ $0.contains("tdie") || $0.contains("pACC") || $0.contains("eACC") }) { out.append(.init(name: "Процессор", celsius: c)) }
        if let g = avg({ $0.contains("GPU") }) { out.append(.init(name: "Видеочип", celsius: g)) }
        if let s = avg({ $0.contains("NAND") }) { out.append(.init(name: "SSD", celsius: s)) }
        if let b = avg({ $0.lowercased().contains("battery") }) { out.append(.init(name: "Батарея", celsius: b)) }
        if let d = avg({ $0.contains("tdev") }) { out.append(.init(name: "Корпус и плата", celsius: d)) }
        return out
    }
}
