import SwiftUI

private enum AppTab: Hashable {
    case dashboard
    case report
    case scanLog
    case settings
}

@main
struct OnlyYouApp: App {
    @StateObject private var dashboardVM = HealthDashboardViewModel()
    @StateObject private var profileStore = UserProfileStore()
    @State private var selectedTab: AppTab = .dashboard
    @State private var scanLogSessionID = 0
    @AppStorage("darkMode")    private var darkMode: Bool = false
    @AppStorage("appLanguage") private var language: String = "en"
    @AppStorage("appTheme")    private var themeName: String = AppTheme.teal.rawValue
    @Environment(\.scenePhase) private var scenePhase

    private var isZh: Bool { language == "zh" }
    private var themeColor: Color { AppTheme(rawValue: themeName)?.color ?? AppTheme.teal.color }

    var body: some Scene {
        WindowGroup {
            TabView(selection: $selectedTab) {
                ContentView()
                    .tag(AppTab.dashboard)
                    .tabItem { Label(isZh ? "健康数据" : "Dashboard", systemImage: "heart.text.square.fill") }

                ReportView()
                    .tag(AppTab.report)
                    .tabItem { Label(isZh ? "AI 报告" : "AI Report", systemImage: "doc.text.fill") }

                PhotoAnalysisView(sessionID: scanLogSessionID)
                    .tag(AppTab.scanLog)
                    .tabItem { Label(isZh ? "扫描记录" : "Scan & Log", systemImage: "camera.viewfinder") }

                SettingsView()
                    .tag(AppTab.settings)
                    .tabItem { Label(isZh ? "设置" : "Settings", systemImage: "gearshape.fill") }
            }
            .tint(themeColor)
            .environmentObject(dashboardVM)
            .environmentObject(profileStore)
            .preferredColorScheme(darkMode ? .dark : .light)
            .onChange(of: selectedTab) { tab in
                if tab == .dashboard {
                    dashboardVM.refresh()
                } else if tab == .scanLog {
                    scanLogSessionID += 1
                }
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active { dashboardVM.refresh() }
            }
        }
    }
}
