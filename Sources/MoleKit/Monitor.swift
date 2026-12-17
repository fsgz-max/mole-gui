import SwiftUI
import AppKit
import UserNotifications

@MainActor
final class MonitorSettings: ObservableObject {
    private let d = Prefs.shared

    @Published var enabled: [MonitorModule: Bool] = [:] { didSet { save() } }
    @Published var style: [MonitorModule: WidgetStyle] = [:] { didSet { save() } }
    @Published var interval: Double { didSet { save() } }
    @Published var hideDock: Bool { didSet { save() } }
    /// On (default): a Dock icon while the window is open. Off: menu bar only, like Stats.
    @Published var dockIcon: Bool { didSet { save() } }
    @Published var cpuAbove: Int { didSet { save() } }
    @Published var ramAbove: Int { didSet { save() } }
    @Published var tempAbove: Int { didSet { save() } }
    @Published var batteryBelow: Int { didSet { save() } }
    @Published var diskFreeBelowGB: Int { didSet { save() } }
    @Published var clockSeconds: Bool { didSet { save() } }
    @Published var clockDate: Bool { didSet { save() } }
    @Published var zones: [String] { didSet { save() } }
    /// Own names for zones in the clock popup, e.g. "Мама" for Asia/Novosibirsk.
    @Published var zoneNames: [String: String] = [:] { didSet { save() } }
    @Published var combined: Bool { didSet { save() } }
    @Published var smoothCharts: Bool { didSet { save() } }
    @Published var order: [MonitorModule] { didSet { save() } }
    @Published var moduleColorHex: [MonitorModule: String] = [:] { didSet { save() } }
    @Published var hotkey: Bool { didSet { save() } }
    @Published var batteryInterval: Double { didSet { save() } }   // 0 = as on mains power
    @Published var valueColor: TextColorMode { didSet { save() } }
    @Published var labelColor: TextColorMode { didSet { save() } }
    @Published var valueHex: String { didSet { save() } }
    @Published var labelHex: String { didSet { save() } }
    @Published var backdrop: Bool { didSet { save() } }
    @Published var backdropOpacity: Double { didSet { save() } }
    // Look of the menu-bar widgets: global values and per-module overrides.
    @Published var valueSize: Double { didSet { save() } }       // pt, numbers
    @Published var labelSize: Double { didSet { save() } }       // pt, small caption above
    @Published var gap: Double { didSet { save() } }             // pt between modules in combined mode
    @Published var extraWidth: Double { didSet { save() } }      // pt added to every module
    @Published var lineSpacing: Double { didSet { save() } }     // pt between caption and number
    @Published var moduleWidth: [MonitorModule: Double] = [:] { didSet { save() } }      // pt added to one module
    @Published var moduleValueSize: [MonitorModule: Double] = [:] { didSet { save() } }  // 0 = as all

    private var loading = true
    /// Off in developer previews, so trying looks never changes the user's saved settings.
    var persist = true

    init(readOnly: Bool = false) {
        interval = d.object(forKey: "monitor.interval") as? Double ?? 2
        hideDock = d.object(forKey: "monitor.hideDock") as? Bool ?? true
        dockIcon = d.object(forKey: "monitor.dockWhenOpen") as? Bool ?? true
        cpuAbove = d.integer(forKey: "monitor.cpuAbove")
        ramAbove = d.integer(forKey: "monitor.ramAbove")
        tempAbove = d.integer(forKey: "monitor.tempAbove")
        batteryBelow = d.integer(forKey: "monitor.batteryBelow")
        diskFreeBelowGB = d.integer(forKey: "monitor.diskFreeBelowGB")
        clockSeconds = d.bool(forKey: "monitor.clockSeconds")
        clockDate = d.object(forKey: "monitor.clockDate") as? Bool ?? true
        zones = d.stringArray(forKey: "monitor.zones") ?? ["Europe/Moscow", "UTC"]
        zoneNames = d.dictionary(forKey: "monitor.zoneNames") as? [String: String] ?? [:]
        combined = d.object(forKey: "monitor.combined") as? Bool ?? true
        smoothCharts = d.object(forKey: "monitor.smoothCharts") as? Bool ?? true
        let savedOrder = (d.stringArray(forKey: "monitor.order") ?? []).compactMap(MonitorModule.init(rawValue:))
        order = savedOrder + MonitorModule.allCases.filter { !savedOrder.contains($0) }
        hotkey = d.object(forKey: "monitor.hotkey") as? Bool ?? true
        batteryInterval = d.object(forKey: "monitor.batteryInterval") as? Double ?? 3
        var mc: [MonitorModule: String] = [:]
        for m in MonitorModule.allCases { mc[m] = d.string(forKey: "monitor.color.\(m.rawValue)") ?? "" }
        moduleColorHex = mc
        valueColor = TextColorMode(rawValue: d.string(forKey: "monitor.valueColor") ?? "") ?? .auto
        labelColor = TextColorMode(rawValue: d.string(forKey: "monitor.labelColor") ?? "") ?? .auto
        valueHex = d.string(forKey: "monitor.valueHex") ?? "#FFFFFF"
        labelHex = d.string(forKey: "monitor.labelHex") ?? "#C8C8C8"
        backdrop = d.bool(forKey: "monitor.backdrop")
        backdropOpacity = d.object(forKey: "monitor.backdropOpacity") as? Double ?? 0.35
        valueSize = d.object(forKey: "monitor.valueSize") as? Double ?? 11
        labelSize = d.object(forKey: "monitor.labelSize") as? Double ?? 7.5
        gap = d.object(forKey: "monitor.gap") as? Double ?? 7
        extraWidth = d.object(forKey: "monitor.extraWidth") as? Double ?? 0
        lineSpacing = d.object(forKey: "monitor.lineSpacing") as? Double ?? 0
        var mw: [MonitorModule: Double] = [:], mv: [MonitorModule: Double] = [:]
        for m in MonitorModule.allCases {
            mw[m] = d.double(forKey: "monitor.width.\(m.rawValue)")
            mv[m] = d.double(forKey: "monitor.valueSize.\(m.rawValue)")
        }
        moduleWidth = mw
        moduleValueSize = mv
        var en: [MonitorModule: Bool] = [:], st: [MonitorModule: WidgetStyle] = [:]
        let migrated = d.bool(forKey: "monitor.migratedFromStats")
        for m in MonitorModule.allCases {
            if let v = d.object(forKey: "monitor.enabled.\(m.rawValue)") as? Bool { en[m] = v }
            else if !migrated { en[m] = Self.statsState(m) }
            else { en[m] = false }
            // Stats' compact look (small label over the value) by default, so all items fit next to the notch.
            let saved = d.integer(forKey: "monitor.styleVersion") >= 2 ? d.string(forKey: "monitor.style.\(m.rawValue)") : nil
            st[m] = WidgetStyle(rawValue: saved ?? "") ?? (m.styles.contains(.labelValue) && m != .battery ? .labelValue : m.styles.first!)
        }
        enabled = en
        style = st
        loading = false
        guard !readOnly else { persist = false; return }
        d.set(true, forKey: "monitor.migratedFromStats")
        d.set(2, forKey: "monitor.styleVersion")
        save()
    }

    /// First run: start with the modules that were on in Stats, so nothing disappears from the menu bar.
    static func statsState(_ m: MonitorModule) -> Bool {
        let v = CFPreferencesCopyAppValue("\(m.statsName)_state" as CFString, "eu.exelban.Stats" as CFString)
        return (v as? Bool) ?? m.statsDefault
    }

    func isOn(_ m: MonitorModule) -> Bool { enabled[m] ?? false }
    /// Enabled modules in the user's order (left to right in the menu bar).
    var shownModules: [MonitorModule] { order.filter { isOn($0) } }

    func move(_ m: MonitorModule, by delta: Int) {
        guard let i = order.firstIndex(of: m) else { return }
        let j = min(max(i + delta, 0), order.count - 1)
        guard i != j else { return }
        var o = order
        o.remove(at: i); o.insert(m, at: j)
        order = o
    }
    func valueSize(_ m: MonitorModule) -> Double { (moduleValueSize[m] ?? 0) > 0 ? moduleValueSize[m]! : valueSize }
    func widthAdd(_ m: MonitorModule) -> Double { extraWidth + (moduleWidth[m] ?? 0) }

    func resetLook() {
        valueSize = 11; labelSize = 7.5; gap = 7; extraWidth = 0; lineSpacing = 0
        moduleWidth = [:]; moduleValueSize = [:]
        valueColor = .auto; labelColor = .auto; backdrop = false; backdropOpacity = 0.35
    }
    var anyOn: Bool { MonitorModule.allCases.contains { isOn($0) } }
    func styleOf(_ m: MonitorModule) -> WidgetStyle {
        let s = style[m] ?? m.styles.first!
        return m.styles.contains(s) ? s : m.styles.first!
    }

    private func save() {
        guard !loading, persist else { return }
        for (m, v) in enabled { d.set(v, forKey: "monitor.enabled.\(m.rawValue)") }
        for (m, v) in style { d.set(v.rawValue, forKey: "monitor.style.\(m.rawValue)") }
        d.set(interval, forKey: "monitor.interval")
        d.set(hideDock, forKey: "monitor.hideDock")
        d.set(dockIcon, forKey: "monitor.dockWhenOpen")
        d.set(cpuAbove, forKey: "monitor.cpuAbove")
        d.set(ramAbove, forKey: "monitor.ramAbove")
        d.set(tempAbove, forKey: "monitor.tempAbove")
        d.set(batteryBelow, forKey: "monitor.batteryBelow")
        d.set(diskFreeBelowGB, forKey: "monitor.diskFreeBelowGB")
        d.set(clockSeconds, forKey: "monitor.clockSeconds")
        d.set(clockDate, forKey: "monitor.clockDate")
        d.set(zones, forKey: "monitor.zones")
        d.set(zoneNames, forKey: "monitor.zoneNames")
        d.set(combined, forKey: "monitor.combined")
        d.set(smoothCharts, forKey: "monitor.smoothCharts")
        d.set(order.map(\.rawValue), forKey: "monitor.order")
        d.set(hotkey, forKey: "monitor.hotkey")
        d.set(batteryInterval, forKey: "monitor.batteryInterval")
        for (m, v) in moduleColorHex { d.set(v, forKey: "monitor.color.\(m.rawValue)") }
        d.set(valueColor.rawValue, forKey: "monitor.valueColor")
        d.set(labelColor.rawValue, forKey: "monitor.labelColor")
        d.set(valueHex, forKey: "monitor.valueHex")
        d.set(labelHex, forKey: "monitor.labelHex")
        d.set(backdrop, forKey: "monitor.backdrop")
        d.set(backdropOpacity, forKey: "monitor.backdropOpacity")
        d.set(valueSize, forKey: "monitor.valueSize")
        d.set(labelSize, forKey: "monitor.labelSize")
        d.set(gap, forKey: "monitor.gap")
        d.set(extraWidth, forKey: "monitor.extraWidth")
        d.set(lineSpacing, forKey: "monitor.lineSpacing")
        for (m, v) in moduleWidth { d.set(v, forKey: "monitor.width.\(m.rawValue)") }
        for (m, v) in moduleValueSize { d.set(v, forKey: "monitor.valueSize.\(m.rawValue)") }
        announce()
    }

    /// The window app tells the menu-bar agent that settings changed (once per burst of slider moves).
    private var announceWork: DispatchWorkItem?
    private func announce() {
        guard !Role.isAgent else { return }
        announceWork?.cancel()
        let work = DispatchWorkItem { Prefs.post(Prefs.settingsChanged) }
        announceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    /// In the agent: take the values the window app just saved.
    func reload() {
        Prefs.refresh()
        let f = MonitorSettings(readOnly: true)
        loading = true
        enabled = f.enabled; style = f.style; interval = f.interval; hideDock = f.hideDock; dockIcon = f.dockIcon
        cpuAbove = f.cpuAbove; ramAbove = f.ramAbove; tempAbove = f.tempAbove; batteryBelow = f.batteryBelow
        diskFreeBelowGB = f.diskFreeBelowGB; clockSeconds = f.clockSeconds; clockDate = f.clockDate; zones = f.zones
        zoneNames = f.zoneNames; combined = f.combined; smoothCharts = f.smoothCharts; order = f.order
        moduleColorHex = f.moduleColorHex; hotkey = f.hotkey; batteryInterval = f.batteryInterval
        valueColor = f.valueColor; labelColor = f.labelColor; valueHex = f.valueHex; labelHex = f.labelHex
        backdrop = f.backdrop; backdropOpacity = f.backdropOpacity; valueSize = f.valueSize; labelSize = f.labelSize
        gap = f.gap; extraWidth = f.extraWidth; lineSpacing = f.lineSpacing; moduleWidth = f.moduleWidth; moduleValueSize = f.moduleValueSize
        loading = false
    }
}

/// Samples the Mac on a background queue and publishes the numbers for the menu bar and popovers.
@MainActor
final class SystemMonitor: ObservableObject {
    @Published var cpu = CPUSample()
    @Published var memory = MemorySample()
    @Published var gpu = GPUSample()
    @Published var battery = BatterySample()
    @Published var disk = DiskSpace()
    @Published var sensors: [SensorReading] = []
    @Published var bluetooth: [BluetoothDevice] = []
    @Published var netRx: Double = 0
    @Published var netTx: Double = 0
    @Published var netTotal: (rx: UInt64, tx: UInt64) = (0, 0)
    @Published var addresses: [String: String] = [:]
    @Published var diskRead: Double = 0
    @Published var diskWrite: Double = 0
    @Published var history: [String: [Double]] = [:]
    @Published var topCPU: [ProcessInfoRow] = []
    @Published var topMemory: [ProcessInfoRow] = []
    @Published var now = Date()
    @Published var lastSampleAt = Date()
    /// Still charts when "Reduce motion" is on in macOS accessibility settings.
    var flow: ChartFlow? { settings.smoothCharts && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? ChartFlow(last: lastSampleAt, interval: max(1, settings.interval)) : nil }

    @Published var perf = PerfReader.Sample()
    @Published var gpuProcs: [ProcessUsage] = []
    @Published var diskProcs: [ProcessUsage] = []
    @Published var netProcs: [ProcessUsage] = []

    let longHistory = LongHistory()
    private var lastBatteryRead = Date.distantPast
    var wantsProcesses = false
    /// The module whose popover is open: per-process readers run only for it.
    var detailModule: MonitorModule?
    var onUpdate: (() -> Void)?
    let settings: MonitorSettings

    private let queue = DispatchQueue(label: "molegui.monitor", qos: .utility)
    private let cpuReader = CPUReader()
    private let perfReader = PerfReader()
    private let gpuProcReader = GPUProcessReader()
    private let diskProcReader = DiskProcessReader()
    private let netProcReader = NetProcessReader()
    private var sensorReader: SensorReader?
    private var timer: Timer?
    private var lastNet: (rx: UInt64, tx: UInt64, at: Date)?
    private var lastDisk: (r: UInt64, w: UInt64, at: Date)?
    private var lastAlert: [String: Date] = [:]

    init(settings: MonitorSettings) {
        self.settings = settings
        // Real samples from the previous run, so charts are not empty after a restart.
        let d = UserDefaults.standard
        if let saved = d.dictionary(forKey: "monitor.history") as? [String: [Double]],
           Date().timeIntervalSince1970 - d.double(forKey: "monitor.historySavedAt") < 15 * 60 {
            history = saved
        }
        queue.async { [weak self] in
            let reader = SensorReader()
            DispatchQueue.main.async { self?.sensorReader = reader }
        }
        observeVisibility()
    }

    var cpuTemp: Double? { SensorReader.summary(sensors).first { $0.name == "Процессор" }?.celsius }

    private var timerInterval: Double = 0

    /// On battery the user may want slower updates (less energy); checked after every sample.
    var effectiveInterval: Double {
        let onBattery = !(battery.onAC) && battery.present
        return max(1, onBattery && settings.batteryInterval > 0 ? max(settings.batteryInterval, settings.interval) : settings.interval)
    }

    // MARK: Pause while nobody can see the menu bar

    /// Screens asleep, screen locked or another user's session in front: no samples, no redraws.
    @Published private(set) var paused = false
    private var screensAsleep = false, locked = false, sessionInactive = false
    private var pauseObservers: [NSObjectProtocol] = []

    private func observeVisibility() {
        let ws = NSWorkspace.shared.notificationCenter
        let dist = DistributedNotificationCenter.default()
        func on(_ c: NotificationCenter, _ name: Notification.Name, _ f: @escaping @MainActor (SystemMonitor) -> Void) {
            pauseObservers.append(c.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in if let self { f(self); self.updatePaused() } }
            })
        }
        on(ws, NSWorkspace.screensDidSleepNotification) { $0.screensAsleep = true }
        on(ws, NSWorkspace.screensDidWakeNotification) { $0.screensAsleep = false }
        on(ws, NSWorkspace.sessionDidResignActiveNotification) { $0.sessionInactive = true }
        on(ws, NSWorkspace.sessionDidBecomeActiveNotification) { $0.sessionInactive = false }
        on(dist, Notification.Name("com.apple.screenIsLocked")) { $0.locked = true }
        on(dist, Notification.Name("com.apple.screenIsUnlocked")) { $0.locked = false }
    }

    private func updatePaused() {
        let p = screensAsleep || locked || sessionInactive
        guard p != paused else { return }
        paused = p
        if p {
            timer?.invalidate()
            timer = nil
            saveHistory()
        } else {
            // Rates need two fresh readings: the gap while paused is not a speed.
            lastNet = nil
            lastDisk = nil
            start()
        }
    }

    var running: Bool { timer != nil }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func start() {
        timer?.invalidate()
        guard !paused else { return }
        sample()
        timerInterval = effectiveInterval
        timer = Timer.scheduledTimer(withTimeInterval: timerInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.sample()
                if self.effectiveInterval != self.timerInterval { self.start() }
            }
        }
        timer?.tolerance = 0.2
    }

    func values(_ key: String) -> [Double] { history[key] ?? [] }

    func saveHistory() {
        UserDefaults.standard.set(history, forKey: "monitor.history")
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "monitor.historySavedAt")
    }

    private func push(_ key: String, _ v: Double) {
        longHistory.add(key, v)
        var a = history[key] ?? []
        a.append(v)
        if a.count > 150 { a.removeFirst(a.count - 150) }
        history[key] = a
    }

    /// Set while a screen shows every module (the menu-bar settings): then everything is read.
    var fullSampling = false
    private var lastSlowRead = Date.distantPast
    private var lastSlowDetail: MonitorModule?

    /// Reads only what is shown: enabled widgets, the open popup, notification thresholds.
    func sample() {
        let wantProcs = wantsProcesses
        let detail = detailModule
        let sensors = sensorReader
        let cpuReader = cpuReader
        let perfReader = perfReader, gpuProcReader = gpuProcReader, diskProcReader = diskProcReader, netProcReader = netProcReader
        let s = settings, all = fullSampling
        func need(_ m: MonitorModule) -> Bool { all || s.isOn(m) || detail == m }
        let needGPU = need(.gpu)
        // Battery health is also kept per day: read it at least every 5 minutes.
        let needBattery = need(.battery) || s.batteryBelow > 0 || detail == .sensors || Date().timeIntervalSince(lastBatteryRead) > 300
        if needBattery { lastBatteryRead = Date() }
        let needDisk = need(.disk) || s.diskFreeBelowGB > 0
        let needNet = need(.network)
        let needTemps = need(.sensors) || s.tempAbove > 0 || [.cpu, .gpu, .battery].contains(detail)
        let needBT = need(.bluetooth)
        let needPerf = all || [.cpu, .gpu, .sensors].contains(detail)
        // Process lists come from `ps` and `nettop` (the only way to see other users' processes without root):
        // every 3 s is enough for a top-8 list and saves two process launches a second.
        let slowDue = Date().timeIntervalSince(lastSlowRead) >= 2.9 || detail != lastSlowDetail
        if slowDue { lastSlowRead = Date(); lastSlowDetail = detail }
        queue.async { [weak self] in
            let perf = needPerf ? perfReader.read() : nil
            let gpuP = detail == .gpu ? gpuProcReader.read() : nil
            let diskP = detail == .disk ? diskProcReader.read() : nil
            let netP = detail == .network && slowDue ? netProcReader.read() : nil
            let cpu = cpuReader.read()
            let mem = MemoryReader.read()
            let gpu = needGPU ? GPUReader.read() : nil
            let bat = needBattery ? BatteryReader.read() : nil
            let disk = needDisk ? DiskSpace.read() : nil
            let io = needDisk ? DiskIOReader.totals() : nil
            let net = needNet ? NetworkReader.counters() : nil
            let addr = needNet ? NetworkReader.addresses() : nil
            let temps = needTemps ? (sensors?.read() ?? []) : nil
            let bt = needBT ? BluetoothReader.read() : nil
            // Only the list the open popup shows: one `ps` per sample.
            let procsCPU = wantProcs && detail != .ram && slowDue ? ProcessList.top(sortByMemory: false, byApp: true) : nil
            let procsMem = wantProcs && detail == .ram && slowDue ? ProcessList.top(sortByMemory: true, byApp: true) : nil
            DispatchQueue.main.async {
                if let perf { self?.perf = perf }
                if let gpuP { self?.gpuProcs = gpuP }
                if let diskP { self?.diskProcs = diskP }
                if let netP { self?.netProcs = netP }
                self?.apply(cpu: cpu, mem: mem, gpu: gpu, bat: bat, disk: disk, io: io, net: net, addr: addr,
                            temps: temps, bt: bt, procsCPU: procsCPU, procsMem: procsMem)
            }
        }
    }

    private func apply(cpu: CPUSample?, mem: MemorySample?, gpu: GPUSample?, bat: BatterySample?, disk: DiskSpace?,
                       io: (read: UInt64, write: UInt64)?, net: [String: NetworkReader.Counters]?, addr: [String: String]?,
                       temps: [SensorReading]?, bt: [BluetoothDevice]?, procsCPU: [ProcessInfoRow]?, procsMem: [ProcessInfoRow]?) {
        let t = Date()
        now = t
        lastSampleAt = t
        if let cpu { self.cpu = cpu; push("cpu", cpu.total) }
        if let mem { memory = mem; push("ram", mem.usedPercent) }
        if let gpu { self.gpu = gpu; push("gpu", gpu.utilization ?? 0); push("gpuMem", Double(gpu.memoryInUse ?? 0)) }
        if let bat { battery = bat }
        if let disk { self.disk = disk }
        if let io {
            if let l = lastDisk {
                let dt = t.timeIntervalSince(l.at)
                if dt > 0 {
                    diskRead = Double(io.read &- l.r) / dt
                    diskWrite = Double(io.write &- l.w) / dt
                }
            }
            lastDisk = (io.read, io.write, t)
            push("diskRead", diskRead); push("diskWrite", diskWrite)
        } else {
            lastDisk = nil
        }
        if let net {
            let phys = net.filter { NetworkReader.isPhysical($0.key) }
            let rx = phys.values.reduce(0) { $0 + $1.rx }, tx = phys.values.reduce(0) { $0 + $1.tx }
            if let l = lastNet {
                let dt = t.timeIntervalSince(l.at)
                if dt > 0, rx >= l.rx, tx >= l.tx {
                    netRx = Double(rx - l.rx) / dt
                    netTx = Double(tx - l.tx) / dt
                }
            }
            lastNet = (rx, tx, t)
            netTotal = (rx, tx)
            push("netRx", netRx); push("netTx", netTx)
        } else {
            lastNet = nil
        }
        if let addr { addresses = addr }
        if let temps {
            sensors = temps
            if let c = cpuTemp { push("temp", c) }
        }
        if let bt { bluetooth = bt }
        if let procsCPU { topCPU = procsCPU }
        if let procsMem { topMemory = procsMem }
        checkAlerts()
        longHistory.tick(battery: battery)
        onUpdate?()
    }

    // MARK: Notifications

    private func checkAlerts() {
        let s = settings
        if s.cpuAbove > 0, cpu.total >= Double(s.cpuAbove) {
            alert("cpu", "Процессор загружен на \(Int(cpu.total)) %", "Порог: \(s.cpuAbove) %. Что грузит — в меню «Процессор».")
        }
        if s.ramAbove > 0, memory.usedPercent >= Double(s.ramAbove) {
            alert("ram", "Память занята на \(Int(memory.usedPercent)) %", "Порог: \(s.ramAbove) %.")
        }
        if s.tempAbove > 0, let c = cpuTemp, c >= Double(s.tempAbove) {
            alert("temp", "Процессор нагрелся до \(Int(c)) °C", "Порог: \(s.tempAbove) °C.")
        }
        if s.batteryBelow > 0, battery.present, !battery.onAC, battery.percent <= s.batteryBelow {
            alert("battery", "Батарея: \(battery.percent) %", "Подключите зарядку.")
        }
        if s.diskFreeBelowGB > 0, disk.total > 0, disk.free < Int64(s.diskFreeBelowGB) * 1_000_000_000 {
            alert("disk", "На диске осталось \(Fmt.bytes(disk.free))", "Освободить место поможет экран «Очистка».")
        }
    }

    private func alert(_ key: String, _ title: String, _ body: String) {
        if let last = lastAlert[key], Date().timeIntervalSince(last) < 15 * 60 { return }
        lastAlert[key] = Date()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "molegui.\(key)", content: content, trigger: nil))
    }

    static func requestNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }
}

enum Speed {
    static func text(_ bytesPerSecond: Double) -> String {
        bytesPerSecond < 1000 ? "0 КБ/с" : Fmt.bytes(Int64(bytesPerSecond)) + "/с"
    }
}
