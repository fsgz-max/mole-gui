import Testing
import SwiftUI
@testable import MoleKit

/// Layout regressions seen before: a header that grew to thousands of points tall (and pushed a whole screen
/// out of the window), menu-bar widgets that changed width when a number got another digit.
@Suite("Layout")
@MainActor
struct LayoutTests {
    func size<V: View>(_ view: V, width: CGFloat) -> CGSize {
        let r = ImageRenderer(content: view.frame(width: width).fixedSize(horizontal: false, vertical: true))
        r.proposedSize = ProposedViewSize(width: width, height: nil)
        return r.nsImage?.size ?? .zero
    }

    /// The Intel-code tab as the Clean screen shows it: a stretching card with a header and rows.
    @Test func cleanToolTabFitsTheWindow() {
        let tools = MoleToolsModel()
        tools.tab = .slim
        tools.slim = [ToolRow(path: "", title: "Visual Studio Code", detail: "код для Intel", size: 214_000_000),
                      ToolRow(path: "", title: "Brave Browser", detail: "код для Intel", size: 10_300_000)]
        let screen = VStack(alignment: .leading, spacing: 16) {
            Text("Очистка").font(.largeTitle)
            MoleToolsView()
        }
        .padding(24)
        .environmentObject(tools)
        for width in [900.0, 1300.0] {
            let h = size(screen, width: width).height
            #expect(h > 100 && h < 1500, "width \(width): height \(h)")
        }
    }

    @Test func toolHeaderStaysShort() {
        let header = ToolHeader(title: "Папки сборки старых проектов",
                                note: "mo purge: node_modules, build, target, .gradle и т. п. в проектах, которые не менялись больше 7 дней. Они создаются заново при следующей сборке.") {
            Button("Найти заново") {}
            Button("Удалить 2,50 ГБ…") {}
        }
        for width in [600.0, 900.0, 1300.0] {
            let h = size(header, width: width).height
            #expect(h > 30 && h < 160, "width \(width): height \(h)")
        }
    }

    @Test func freeMemoryRowsHaveSaneHeight() {
        let item = FreeItem(id: "/Applications/Example.app", name: "Example", bundlePath: nil, bundleID: "com.example", kind: .app,
                            bytes: 1_200_000_000, pids: [1], warning: "Закроется и Claude Code: разговор в нём прервётся.", defaultOn: false)
        let row = HStack { Text(item.name); Spacer(); Text(Fmt.bytes(Int64(item.bytes))) }.padding(5)
        #expect(size(row, width: 560).height < 60)
    }

    @Test func widgetWidthDoesNotJumpWithDigits() {
        let settings = MonitorSettings(readOnly: true)
        let monitor = SystemMonitor(settings: settings)
        monitor.cpu.total = 7
        let narrow = WidgetRenderer.image(.cpu, style: .labelValue, monitor: monitor, settings: settings).size.width
        monitor.cpu.total = 97
        let wide = WidgetRenderer.image(.cpu, style: .labelValue, monitor: monitor, settings: settings).size.width
        #expect(narrow == wide)
    }
}
