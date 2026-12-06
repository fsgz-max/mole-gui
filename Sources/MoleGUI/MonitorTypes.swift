import SwiftUI

/// Menu-bar modules, the same set Stats has.
enum MonitorModule: String, CaseIterable, Identifiable {
    case cpu, gpu, ram, disk, sensors, network, battery, bluetooth, clock
    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu: return "Процессор"
        case .gpu: return "Видеочип"
        case .ram: return "Память"
        case .disk: return "Диск"
        case .sensors: return "Датчики"
        case .network: return "Сеть"
        case .battery: return "Батарея"
        case .bluetooth: return "Bluetooth"
        case .clock: return "Часы"
        }
    }

    var short: String {
        switch self {
        case .cpu: return "ЦП"
        case .gpu: return "GPU"
        case .ram: return "ОЗУ"
        case .disk: return "SSD"
        case .sensors: return "°C"
        case .network: return "СЕТЬ"
        case .battery: return "БАТ"
        case .bluetooth: return "BT"
        case .clock: return ""
        }
    }

    var symbol: String {
        switch self {
        case .cpu: return "cpu"
        case .gpu: return "cube.transparent"
        case .ram: return "memorychip"
        case .disk: return "internaldrive"
        case .sensors: return "thermometer.medium"
        case .network: return "network"
        case .battery: return "battery.75percent"
        case .bluetooth: return "dot.radiowaves.left.and.right"
        case .clock: return "clock"
        }
    }

    var tint: NSColor {
        switch self {
        case .cpu: return NSColor(srgbRed: 1.0, green: 0.71, blue: 0.28, alpha: 1)
        case .gpu: return NSColor(srgbRed: 0.74, green: 0.55, blue: 1.0, alpha: 1)
        case .ram: return NSColor(srgbRed: 0.44, green: 0.72, blue: 1.0, alpha: 1)
        case .disk: return NSColor(srgbRed: 0.71, green: 0.61, blue: 1.0, alpha: 1)
        case .sensors: return NSColor(srgbRed: 1.0, green: 0.42, blue: 0.42, alpha: 1)
        case .network: return NSColor(srgbRed: 0.32, green: 0.88, blue: 0.83, alpha: 1)
        case .battery: return NSColor(srgbRed: 0.49, green: 0.89, blue: 0.55, alpha: 1)
        case .bluetooth: return NSColor(srgbRed: 0.31, green: 0.55, blue: 1.0, alpha: 1)
        case .clock: return NSColor(srgbRed: 0.85, green: 0.85, blue: 0.9, alpha: 1)
        }
    }

    var color: Color { Color(nsColor: tint) }

    /// Widget looks that make sense for this module.
    var styles: [WidgetStyle] {
        switch self {
        case .clock: return [.value]
        case .bluetooth: return [.iconValue]
        case .network: return [.iconValue, .chart]
        case .battery: return [.iconValue, .labelValue]
        case .cpu: return WidgetStyle.allCases
        default: return [.iconValue, .labelValue, .chart, .bars]
        }
    }

    /// Stats' own module name, to carry over its settings once.
    var statsName: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .ram: return "RAM"
        case .disk: return "Disk"
        case .sensors: return "Sensors"
        case .network: return "Network"
        case .battery: return "Battery"
        case .bluetooth: return "Bluetooth"
        case .clock: return "Clock"
        }
    }

    var statsDefault: Bool { [.cpu, .ram, .disk, .network, .battery].contains(self) }
}

/// Colour of the numbers or captions in the menu bar.
enum TextColorMode: String, CaseIterable, Identifiable {
    case auto, white, black, module, load, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return "Авто (как в системе)"
        case .white: return "Белый"
        case .black: return "Чёрный"
        case .module: return "Цвет раздела"
        case .load: return "По нагрузке"
        case .custom: return "Свой цвет"
        }
    }
}

enum WidgetStyle: String, CaseIterable, Identifiable {
    case iconValue, labelValue, chart, bars, value
    var id: String { rawValue }
    var title: String {
        switch self {
        case .iconValue: return "Значок и число"
        case .labelValue: return "Подпись и число"
        case .chart: return "График"
        case .bars: return "Столбики"
        case .value: return "Текст"
        }
    }
}
