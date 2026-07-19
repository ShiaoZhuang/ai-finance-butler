import SwiftUI

struct RootTabView: View {
    enum AppTab: Hashable { case ledger, analytics, settings }
    @State private var selection: AppTab = RootTabView.initialTab()

    var body: some View {
        TabView(selection: $selection) {
            SwiftUI.Tab("明细", systemImage: "list.bullet.rectangle.portrait.fill", value: AppTab.ledger) {
                LedgerHomeView()
            }
            SwiftUI.Tab("图表", systemImage: "chart.line.uptrend.xyaxis", value: AppTab.analytics) {
                AnalyticsView()
            }
            SwiftUI.Tab("设置", systemImage: "gearshape.fill", value: AppTab.settings) {
                SettingsView()
            }
        }
        .tint(LedgerTheme.ColorToken.brand)
    }

    private static func initialTab() -> AppTab {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-uiTestTab"), arguments.indices.contains(index + 1) else { return .ledger }
        switch arguments[index + 1] {
        case "analytics": return .analytics
        case "settings": return .settings
        default: return .ledger
        }
    }
}
