import Charts
import SwiftUI

// MARK: - Metric navigation wrapper

private struct MetricNavigation: Identifiable {
    let id = UUID()
    let metric: HealthMetric
    let section: HealthSection
    let normalRange: String?
}

private struct DashboardReminder: Identifiable {
    let icon: String
    let text: String

    var id: String { text }
}

struct ContentView: View {
    @StateObject private var viewModel = HealthDashboardViewModel()
    @EnvironmentObject private var profileStore: UserProfileStore
    @StateObject private var weatherService = WeatherService()
    @State private var showProfileSetup = false
    @State private var selectedMetric: MetricNavigation?
    @State private var expandedSections: Set<String> = []
    @State private var metricToDelete: HealthMetric?

    @State private var aiTips: [DashboardReminder] = []
    @State private var isFetchingTips = false
    @State private var showScoreHistory = false
    @ObservedObject private var scoreStore = HealthScoreStore.shared

    @AppStorage("appTheme")    private var themeName: String = AppTheme.teal.rawValue
    @AppStorage("appLanguage") private var language: String = "en"
    @Environment(\.colorScheme) private var colorScheme
    private var isZh: Bool { language == "zh" }

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    headerCard

                    if let error = viewModel.errorMessage {
                        errorCard(error)
                    }

                    if viewModel.isLoading && viewModel.sections.isEmpty {
                        loadingCard
                    }

                    if viewModel.sections.isEmpty && !viewModel.isLoading && viewModel.errorMessage == nil {
                        emptyStateCard
                    }

                    ForEach(viewModel.sections) { section in
                        sectionView(section)
                    }
                }
                .padding(16)
                .padding(.bottom, 32)
            }
            .background(backgroundGradient.ignoresSafeArea())
            .navigationTitle("OnlyYou")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if viewModel.canRefresh {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(isZh ? "刷新" : "Refresh") { viewModel.refresh() }
                    }
                }
            }
            .refreshable { await viewModel.refreshIfConnected() }
            .task {
                await viewModel.prepare()
                weatherService.requestWeather()
                if profileStore.profile.name.isEmpty { showProfileSetup = true }
            }
            .onAppear {
                refreshAITipsIfNeeded()
                viewModel.recomputeNutritionFromLog()
            }
            .onChange(of: viewModel.isLoading) { loading in
                if !loading { refreshAITipsIfNeeded() }
            }
            .onChange(of: language) { _ in
                refreshAITipsIfNeeded()
            }
            .sheet(isPresented: $showProfileSetup) {
                ProfileSetupView(profile: $profileStore.profile) {
                    showProfileSetup = false
                }
                .presentationDetents([.large])
            }
            .sheet(item: $selectedMetric) { nav in
                MetricDetailView(metric: nav.metric, section: nav.section, normalRange: nav.normalRange)
            }
            .sheet(isPresented: $showScoreHistory) {
                HealthScoreHistoryView()
                    .environmentObject(profileStore)
                    .environmentObject(viewModel)
                    .presentationDetents([.large])
            }
            .alert(
                isZh ? "删除「\(metricToDelete?.title ?? "")」？" : "Remove \"\(metricToDelete?.title ?? "")\"?",
                isPresented: Binding(
                    get: { metricToDelete != nil },
                    set: { if !$0 { metricToDelete = nil } }
                )
            ) {
                Button(isZh ? "删除" : "Remove", role: .destructive) {
                    if let id = metricToDelete?.customEntryId {
                        CustomHealthStore.shared.remove(id: id)
                        viewModel.refresh()
                    }
                    metricToDelete = nil
                }
                Button(isZh ? "取消" : "Cancel", role: .cancel) { metricToDelete = nil }
            } message: {
                Text(isZh ? "此操作将从仪表板和AI报告中移除该条目及其历史记录。" : "This will remove the entry and its history from your dashboard and AI reports.")
            }
        }
    }

    // MARK: - Header

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Text(headerDateText)
                    if let updated = viewModel.lastUpdated {
                        Text("·")
                        Text(formattedHeaderTime(updated))
                    }
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.white.opacity(0.88))
                Spacer()
                if let w = weatherService.weather {
                    Label("\(w.temperatureString)  \(w.localizedDescription(isZh: isZh))", systemImage: w.systemImage)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.white.opacity(0.88))
                }
            }

            HStack(alignment: .center, spacing: 12) {
                ProfileAvatarView(size: 42, emoji: profileStore.profile.avatarEmoji)
                    .overlay(
                        Circle()
                            .stroke(Color.white.opacity(0.22), lineWidth: 1)
                    )

                // Name + edit button inline
                HStack(spacing: 5) {
                    Text(profileStore.profile.name.isEmpty
                         ? (isZh ? "你好！" : "Hello!")
                         : (isZh ? "你好，\(profileStore.profile.name)！" : "Hello, \(profileStore.profile.name)!"))
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)

                    Button { showProfileSetup = true } label: {
                        Image(systemName: "pencil.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(Color.white.opacity(0.55))
                    }
                }

                Spacer()

                // Score badge right-aligned on same row
                Button { showScoreHistory = true } label: {
                    if let overall = scoreStore.overallScore {
                        HStack(spacing: 4) {
                            Text(scoreLabel(overall))
                                .contentTransition(.numericText())
                                .animation(.spring, value: overall)
                            Image(systemName: "chart.line.uptrend.xyaxis")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(scoreColor(overall).opacity(0.55)))
                    } else {
                        Image(systemName: "chart.line.uptrend.xyaxis")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.65))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 5) {
                ForEach(displayedTips) { tip in
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: tip.icon)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.9))
                            .frame(width: 14, alignment: .center)
                            .padding(.top, 1)
                        Text(tip.text)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.white.opacity(0.92))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(.ultraThinMaterial)
                            .environment(\.colorScheme, .dark)
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .fill(LinearGradient(
                    colors: AppTheme(rawValue: themeName)?.gradientColors ?? AppTheme.teal.gradientColors,
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
                .shadow(color: (AppTheme(rawValue: themeName)?.color ?? .teal).opacity(0.35), radius: 24, x: 0, y: 12)
        )
    }

    // MARK: - Sections

    private var currentHour: Int {
        Calendar.current.component(.hour, from: Date())
    }

    private var stepsToday: Double {
        dashboardMetricValue(sectionID: "activity", preferredIDs: ["steps"]) ?? 0
    }

    private var exerciseMinutesToday: Double {
        dashboardMetricValue(sectionID: "activity", preferredIDs: ["exercise"]) ?? 0
    }

    private var waterTodayML: Double {
        dashboardMetricValue(sectionID: "nutrition", preferredIDs: ["water-today", "water"]) ?? 0
    }

    private var isGoodOutdoorWeather: Bool {
        guard let code = weatherService.weather?.weatherCode else { return false }
        return [0, 1, 2].contains(code) && (6..<20).contains(currentHour)
    }

    private var criticalReminders: [DashboardReminder] {
        var reminders: [DashboardReminder] = []

        if currentHour >= 21 || currentHour < 5 {
            reminders.append(reminder(
                icon: "fork.knife",
                en: "No more food tonight. Let your body shift into recovery mode.",
                zh: "今晚别再进食，让身体进入修复模式。"
            ))
        }

        if currentHour >= 20 || currentHour < 6 {
            reminders.append(reminder(
                icon: "bed.double.fill",
                en: "Wind down now. Cut screens and dim the lights.",
                zh: "开始放松，减少屏幕和强光刺激。"
            ))
        }

        let hydrationTarget: Double
        switch currentHour {
        case ..<12: hydrationTarget = 800
        case ..<18: hydrationTarget = 1600
        default:    hydrationTarget = 2200
        }
        if waterTodayML < hydrationTarget {
            let needed = max(250, Int((hydrationTarget - waterTodayML).rounded()))
            reminders.append(reminder(
                icon: "drop.fill",
                en: "Drink more water now. Add about \(needed) mL next.",
                zh: "先补水，再喝约 \(needed) mL。"
            ))
        }

        if currentHour < 12 && stepsToday < 1500 {
            reminders.append(reminder(
                icon: isGoodOutdoorWeather ? "sun.max.fill" : "figure.walk",
                en: isGoodOutdoorWeather
                    ? "Get daylight early with a 10-20 minute walk."
                    : "Start moving early with a 10-20 minute walk.",
                zh: isGoodOutdoorWeather
                    ? "趁现在去晒太阳并快走 10–20 分钟。"
                    : "尽早活动起来，快走 10–20 分钟。"
            ))
        } else if currentHour < 18 && (stepsToday < 4000 || exerciseMinutesToday < 10) {
            reminders.append(reminder(
                icon: isGoodOutdoorWeather ? "figure.walk.motion" : "figure.run",
                en: isGoodOutdoorWeather
                    ? "You're light on movement. Get outside for a brisk walk."
                    : "You're light on movement. Fit in 10-20 minutes of exercise.",
                zh: isGoodOutdoorWeather
                    ? "今天活动偏少，出去快走一会儿。"
                    : "今天活动偏少，安排 10–20 分钟运动。"
            ))
        } else if currentHour < 21 && (stepsToday < 7000 || exerciseMinutesToday < 20) {
            reminders.append(reminder(
                icon: "figure.run",
                en: "You still need more movement today. Add a workout or evening walk.",
                zh: "今天活动量还不够，晚些再补一段运动或散步。"
            ))
        }

        let fillerPool: [DashboardReminder]
        switch currentHour {
        case 5..<12:
            fillerPool = [
                reminder(icon: "drop.fill",
                         en: "Front-load hydration before lunch.",
                         zh: "午饭前先把补水做起来。"),
                reminder(icon: "sun.max.fill",
                         en: "Get daylight early to lock in your rhythm.",
                         zh: "尽早接触日光，帮助稳定昼夜节律。"),
                reminder(icon: "figure.walk",
                         en: "Break up sitting with a short walk this morning.",
                         zh: "上午久坐时，安排一段短走。")
            ]
        case 12..<18:
            fillerPool = [
                reminder(icon: "figure.walk.motion",
                         en: "Break the afternoon slump with a brisk walk.",
                         zh: "下午犯困时，去快走一会儿。"),
                reminder(icon: "drop.fill",
                         en: "Finish most of your water before dinner.",
                         zh: "把大部分饮水量放在晚饭前完成。"),
                reminder(icon: "figure.stand",
                         en: "Stand up and stretch before your next task block.",
                         zh: "开始下一段工作前先起身拉伸。")
            ]
        case 18..<21:
            fillerPool = [
                reminder(icon: "fork.knife",
                         en: "Keep dinner light and finish eating early.",
                         zh: "晚餐尽量清淡，并早点吃完。"),
                reminder(icon: "figure.walk",
                         en: "Use the evening to close your step gap.",
                         zh: "趁傍晚把今天的步数补上。"),
                reminder(icon: "drop.fill",
                         en: "Hydrate now, but keep it moderate close to bed.",
                         zh: "现在可以补水，但临睡前别喝太多。")
            ]
        default:
            fillerPool = [
                reminder(icon: "moon.zzz.fill",
                         en: "Protect sleep now. Keep your room dim and cool.",
                         zh: "现在要保护睡眠，把灯光调暗、环境降温。"),
                reminder(icon: "iphone.slash",
                         en: "Put the phone away for the night.",
                         zh: "把手机放下，准备进入夜间休息。"),
                reminder(icon: "bed.double.fill",
                         en: "Aim to be fully off your feet and ready for sleep soon.",
                         zh: "尽快结束活动，让身体准备入睡。")
            ]
        }

        var unique: [DashboardReminder] = []
        var seen = Set<String>()
        for reminder in reminders + fillerPool {
            if seen.insert(reminder.text).inserted {
                unique.append(reminder)
            }
            if unique.count == 3 { break }
        }
        return unique
    }

    private func reminder(icon: String, en: String, zh: String) -> DashboardReminder {
        DashboardReminder(icon: icon, text: isZh ? zh : en)
    }

    private func scoreColor(_ score: Int) -> Color {
        switch score {
        case 8...10: return Color(red: 0.10, green: 0.62, blue: 0.40)
        case 6...7:  return Color(red: 0.80, green: 0.45, blue: 0.05)
        default:     return Color(red: 0.78, green: 0.20, blue: 0.20)
        }
    }

    private var headerDateText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: isZh ? "zh_CN" : "en_US")
        formatter.dateFormat = isZh ? "M月d日 EEEE" : "EEEE, MMMM d"
        return formatter.string(from: Date())
    }

    private func formattedHeaderTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: isZh ? "zh_CN" : "en_US")
        formatter.dateFormat = isZh ? "HH:mm" : "h:mm a"
        return formatter.string(from: date)
    }

    private func scoreLabel(_ score: Int) -> String {
        isZh ? "评分：\(score)/10" : "Score: \(score)/10"
    }

    private var displayedTips: [DashboardReminder] {
        GeminiService.isConfigured ? aiTips : []
    }

    private func fetchAITips() {
        guard GeminiService.isConfigured else {
            aiTips = []
            isFetchingTips = false
            return
        }
        guard !isFetchingTips, !viewModel.sections.isEmpty else { return }
        isFetchingTips = true
        Task {
            do {
                let tips = try await GeminiService.generateDashboardTips(
                    sections: viewModel.sections,
                    profile: profileStore.profile,
                    healthHistory: HealthMemoryStore.shared.formattedHistoryMultiTimeframe(),
                    language: language
                )
                await MainActor.run {
                    aiTips = tips.map { DashboardReminder(icon: $0.icon, text: $0.text) }
                    isFetchingTips = false
                }
            } catch {
                await MainActor.run {
                    aiTips = []
                    isFetchingTips = false
                }
            }
        }
    }

    private func refreshAITipsIfNeeded() {
        guard GeminiService.isConfigured else {
            aiTips = []
            return
        }
        guard !viewModel.sections.isEmpty else { return }
        fetchAITips()
    }

    private func dashboardMetricValue(sectionID: String, preferredIDs: [String]) -> Double? {
        guard let section = viewModel.sections.first(where: { $0.id == sectionID }) else { return nil }
        for id in preferredIDs {
            if let metric = section.metrics.first(where: { $0.id == id }),
               let value = numericValue(from: metric.value) {
                return value
            }
        }
        return nil
    }

    private func numericValue(from text: String) -> Double? {
        let lower = text.lowercased()
        guard !lower.contains("no data"), lower != "—" else { return nil }
        var numStr = ""
        var foundDigit = false
        var foundDot = false
        for char in text {
            if char.isNumber {
                numStr.append(char)
                foundDigit = true
            } else if char == "." && foundDigit && !foundDot {
                numStr.append(char)
                foundDot = true
            } else if foundDigit {
                break
            }
        }
        return Double(numStr)
    }

    private func metricSortPriority(_ metric: HealthMetric) -> Int {
        let range = metric.normalRange ?? normalRange(for: metric.id)
        guard let r = range else { return 2 }  // unknown → last
        switch MetricStatusParser.evaluate(value: metric.value, range: r, metricId: metric.id) {
        case .abnormal: return 0
        case .normal:   return 1
        case .unknown:  return 2
        }
    }

    private func sectionStatusCounts(for section: HealthSection) -> (normal: Int, abnormal: Int) {
        var normal = 0
        var abnormal = 0
        for metric in section.metrics {
            let range = metric.normalRange ?? normalRange(for: metric.id)
            guard let r = range else { continue }
            switch MetricStatusParser.evaluate(value: metric.value, range: r, metricId: metric.id) {
            case .normal:   normal += 1
            case .abnormal: abnormal += 1
            case .unknown:  break
            }
        }
        return (normal, abnormal)
    }

    private func sectionView(_ section: HealthSection) -> some View {
        let color = sectionColor(for: section.id)
        let isExpanded = expandedSections.contains(section.id)
        let counts = sectionStatusCounts(for: section)

        return VStack(alignment: .leading, spacing: 0) {
            // Header (always visible, tappable to expand/collapse)
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    if isExpanded { expandedSections.remove(section.id) }
                    else { expandedSections.insert(section.id) }
                }
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(color.opacity(0.12))
                            .frame(width: 34, height: 34)
                        Image(systemName: section.systemImage)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(color)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(localizedSectionTitle(section))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(color)
                        Text(sectionDescription(for: section.id))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    // Abnormal count (only) — shown before rating
                    if counts.abnormal > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.system(size: 11))
                            Text("\(counts.abnormal)")
                                .font(.caption2.weight(.bold))
                        }
                        .foregroundStyle(Color(red: 0.88, green: 0.44, blue: 0.08))
                    }

                    // AI score badge — right-aligned
                    if let score = scoreStore.sectionScores[section.id] {
                        Text(scoreLabel(score))
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(scoreColor(score)))
                    }

                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Metrics grid (shown when expanded)
            if isExpanded {
                Divider().padding(.horizontal, 16)

                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(section.metrics.sorted { metricSortPriority($0) < metricSortPriority($1) }) { metric in
                        MetricCardView(
                            metric: metric,
                            accentColor: color,
                            normalRange: normalRange(for: metric.id)
                        )
                        .onTapGesture {
                            selectedMetric = MetricNavigation(
                                metric: metric,
                                section: section,
                                normalRange: normalRange(for: metric.id)
                            )
                        }
                        .onLongPressGesture(minimumDuration: 0.5) {
                            if metric.customEntryId != nil {
                                metricToDelete = metric
                            }
                        }
                    }
                }
                .padding(14)
                .padding(.top, 2)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color(.secondarySystemBackground))
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(LinearGradient(colors: [Color.white.opacity(0.2), .clear], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                )
                .shadow(color: color.opacity(0.12), radius: 20, x: 0, y: 10)
                .shadow(color: .black.opacity(0.04), radius: 5, x: 0, y: 2)
        )
    }

    // MARK: - Section Metadata

    private func sectionColor(for id: String) -> Color {
        switch id {
        case "activity":      return Color(red: 0.10, green: 0.55, blue: 0.48)
        case "mobility":      return Color(red: 0.80, green: 0.42, blue: 0.12)
        case "heart":         return Color(red: 0.85, green: 0.20, blue: 0.30)
        case "body":          return Color(red: 0.55, green: 0.30, blue: 0.72)
        case "sleep":         return Color(red: 0.24, green: 0.33, blue: 0.72)
        case "nutrition":     return Color(red: 0.22, green: 0.60, blue: 0.25)
        case "mindfulness":   return Color(red: 0.20, green: 0.62, blue: 0.75)
        default:
            if id.hasPrefix("custom-") {
                let category = id.replacingOccurrences(of: "custom-", with: "")
                switch category {
                case "supplements":       return Color(red: 0.14, green: 0.52, blue: 0.78)
                case "lab results":       return Color(red: 0.65, green: 0.18, blue: 0.22)
                case "injections":        return Color(red: 0.78, green: 0.38, blue: 0.10)
                case "wellness":          return Color(red: 0.10, green: 0.62, blue: 0.55)
                case "treatments":        return Color(red: 0.55, green: 0.28, blue: 0.78)
                case "water":             return Color(red: 0.10, green: 0.45, blue: 0.80)
                case "medications", "medication": return Color(red: 0.55, green: 0.25, blue: 0.60)
                case "skincare":          return Color(red: 0.88, green: 0.38, blue: 0.55)
                case "recovery":          return Color(red: 0.24, green: 0.33, blue: 0.72)
                default:                  return Color(red: 0.55, green: 0.28, blue: 0.78)
                }
            }
            return .teal
        }
    }

    private func localizedSectionTitle(_ section: HealthSection) -> String {
        guard isZh else { return section.title }
        switch section.id {
        case "activity":    return "活动与健身"
        case "mobility":    return "运动能力"
        case "heart":       return "心脏与生命体征"
        case "body":        return "身体组成"
        case "sleep":       return "睡眠"
        case "nutrition":   return "营养"
        case "mindfulness": return "正念"
        default:
            if section.id.hasPrefix("custom-") {
                let cat = section.id.replacingOccurrences(of: "custom-", with: "")
                switch cat {
                case "supplements":              return "营养补充剂"
                case "lab results":              return "实验室检查"
                case "injections":               return "注射记录"
                case "wellness":                 return "健康疗程"
                case "treatments":               return "治疗记录"
                case "water":                    return "饮水记录"
                case "medications", "medication": return "药物记录"
                case "skincare":                 return "护肤记录"
                case "recovery":                 return "恢复记录"
                case "other":                    return "其他"
                default:                         return section.title
                }
            }
            return section.title
        }
    }

    private func sectionDescription(for id: String) -> String {
        if isZh {
            switch id {
            case "activity":    return "步数、热量、运动、游泳与活动量"
            case "mobility":    return "步态、步行速度、跑步指标与平衡"
            case "heart":       return "心率、HRV、VO₂ 最大值、血压与体征"
            case "body":        return "体重、BMI、体脂率与瘦体重"
            case "sleep":       return "睡眠时长、快速眼动、深睡与核心睡眠"
            case "nutrition":   return "热量、宏量营养素、糖分、钠与水分"
            case "mindfulness": return "正念时间与心理恢复"
            default:
                if id.hasPrefix("custom-") { 
                    if id == "custom-other" { return "其他记录" }
                    return "手动记录与照片扫描条目" 
                }
                return ""
            }
        }
        switch id {
        case "activity":      return "Steps, energy, exercise, swimming & movement"
        case "mobility":      return "Gait, walking speed, running metrics & balance"
        case "heart":         return "Heart rate, HRV, VO₂ max, BP & vitals"
        case "body":          return "Weight, BMI, body fat & lean mass"
        case "sleep":         return "Sleep duration, REM, deep & core stages"
        case "nutrition":     return "Calories, macros, sugar, sodium & hydration"
        case "mindfulness":   return "Mindful minutes & mental recovery"
        default:
            if id.hasPrefix("custom-") { return "Manually tracked & photo-scanned entries" }
            return ""
        }
    }

    // MARK: - Normal Range Lookup

    private func normalRange(for metricId: String) -> String? {
        let age      = profileStore.profile.age
        let isFemale = profileStore.profile.gender.lowercased().contains("female")
        switch metricId {
        // Activity
        case "steps":           return "7,000–10,000/day"
        case "active-e":        return isFemale ? "250–500 kcal" : "350–600 kcal"
        case "exercise":        return "≥30 min"
        case "stand":           return "≥30 min/day"
        case "flights":         return "≥10 floors"
        case "daylight":        return "≥20 min"
        case "physical-effort": return "1.5–3.0 METs"
        // Mobility & Gait
        case "walk-speed":      return age.map { $0 > 65 ? "≥1.1 km/h" : "≥4.5 km/h" } ?? "≥4.5 km/h"
        case "step-len":        return isFemale ? "60–70 cm" : "68–78 cm"
        case "walk-asym":       return "≤5%"
        case "double-sup":      return "20–40%"
        case "stair-up":        return "≥0.5 m/s"
        case "stair-dn":        return "≥0.5 m/s"
        case "walk-steady":     return "≥80%"
        case "6mwt":            return age.map { $0 > 65 ? "≥400 m" : "≥500 m" } ?? "≥500 m"
        case "vert-osc":        return "6–10 cm"
        case "gct":             return "200–280 ms"
        // Heart & Vitals
        // hr is a point-in-time reading; elevated during exercise is normal — no status badge
        case "hr":              return nil
        case "rhr":             return age.map { $0 > 65 ? "60–90 bpm" : "55–80 bpm" } ?? "55–80 bpm"
        case "whr":             return "70–100 bpm"
        case "hrv":             return age.map { $0 < 30 ? "50–100 ms" : $0 < 50 ? "30–70 ms" : "20–50 ms" } ?? "20–100 ms"
        case "vo2":
            guard let a = age else { return "≥40 mL/kg·min" }
            if isFemale { return a < 30 ? "≥42" : a < 40 ? "≥39" : a < 50 ? "≥35" : "≥29 mL/kg·min" }
            return a < 30 ? "≥52" : a < 40 ? "≥50" : a < 50 ? "≥43" : "≥36 mL/kg·min"
        case "cardio-rec":      return "≥12 bpm"
        case "spo2":            return "95–100%"
        case "resp":            return "12–20 /min"
        case "sys-bp":          return "90–120 mmHg"
        case "dia-bp":          return "60–80 mmHg"
        case "temp":            return "36.1–37.2 °C"
        case "wrist-temp":      return "-0.5–0.5 °C Δ baseline"
        // Body
        case "bmi":             return age.map { $0 > 65 ? "22–27" : "18.5–24.9" } ?? "18.5–24.9"
        case "fat":             return isFemale ? "20–33%" : "8–24%"
        // Sleep
        case "sleep-total":     return "7–9 hrs"
        case "sleep-rem":       return "1.5–2 hrs"
        case "sleep-deep":      return "1–1.5 hrs"
        case "sleep-core":      return "3–5 hrs"
        // Nutrition
        case "diet-e":          return isFemale ? "1,600–2,000 kcal" : "2,000–2,400 kcal"
        case "water":           return "2,000–3,000 mL"
        case "protein":         return isFemale ? "46–60 g" : "56–75 g"
        case "carbs":           return "225–325 g"
        case "fiber":           return isFemale ? "21–25 g" : "30–38 g"
        case "diet-sugar":      return isFemale ? "≤25 g" : "≤36 g"
        case "sat-fat":         return "≤20 g"
        case "sodium":          return "≤2,300 mg"
        case "cholesterol":     return "≤300 mg"
        // Mindfulness
        case "mindful":         return "≥10 min"
        default:                return nil
        }
    }

    // MARK: - State Cards

    private func errorCard(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(Color(red: 0.78, green: 0.31, blue: 0.20))
            VStack(alignment: .leading, spacing: 4) {
                Text(isZh ? "无法加载健康数据" : "Unable to Load Health Data").font(.headline)
                Text(message).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBG)
    }

    private var loadingCard: some View {
        HStack(spacing: 14) {
            ProgressView().progressViewStyle(.circular)
            Text(isZh ? "正在加载健康数据…" : "Loading health data…").font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBG)
    }

    private var emptyStateCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(isZh ? "暂无健康数据" : "No Health Data Yet").font(.headline)
            Text(isZh ? "下拉刷新或等待数据加载。" : "Pull down to refresh or wait while data loads.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBG)
    }

    private var cardBG: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(Color(.secondarySystemBackground))
            .shadow(color: .black.opacity(0.05), radius: 10, x: 0, y: 6)
    }

    private var backgroundGradient: LinearGradient {
        colorScheme == .dark
        ? LinearGradient(
            colors: [Color(red: 0.07, green: 0.08, blue: 0.10), Color(red: 0.05, green: 0.08, blue: 0.07), Color(red: 0.09, green: 0.06, blue: 0.07)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
        : LinearGradient(
            colors: [Color(red: 0.97, green: 0.98, blue: 1.00), Color(red: 0.90, green: 0.95, blue: 0.93), Color(red: 0.98, green: 0.93, blue: 0.91)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

// MARK: - Metric Status

private enum MetricStatus {
    case normal, abnormal, unknown

    var normalGreen: Color  { Color(red: 0.10, green: 0.62, blue: 0.40) }
    var abnormalAmber: Color { Color(red: 0.88, green: 0.44, blue: 0.08) }

    func iconBg(accent: Color) -> Color {
        switch self {
        case .normal:   return normalGreen.opacity(0.13)
        case .abnormal: return abnormalAmber.opacity(0.13)
        case .unknown:  return accent.opacity(0.12)
        }
    }

    func iconFg(accent: Color) -> Color {
        switch self {
        case .normal:   return normalGreen
        case .abnormal: return abnormalAmber
        case .unknown:  return accent
        }
    }

    var badge: (icon: String, color: Color)? {
        switch self {
        case .normal:   return ("checkmark.circle.fill", Color(red: 0.10, green: 0.62, blue: 0.40))
        case .abnormal: return ("exclamationmark.circle.fill", Color(red: 0.88, green: 0.44, blue: 0.08))
        case .unknown:  return nil
        }
    }

    var valueColor: Color {
        switch self {
        case .normal:   return Color(red: 0.04, green: 0.26, blue: 0.15)
        case .abnormal: return Color(red: 0.50, green: 0.20, blue: 0.02)
        case .unknown:  return Color(red: 0.08, green: 0.12, blue: 0.16)
        }
    }

    func pillFg(accent: Color) -> Color {
        switch self {
        case .normal:   return Color(red: 0.07, green: 0.52, blue: 0.33)
        case .abnormal: return Color(red: 0.78, green: 0.36, blue: 0.04)
        case .unknown:  return accent.opacity(0.80)
        }
    }

    func pillBg(accent: Color) -> Color {
        switch self {
        case .normal:   return Color(red: 0.10, green: 0.62, blue: 0.40).opacity(0.10)
        case .abnormal: return Color(red: 0.88, green: 0.44, blue: 0.08).opacity(0.10)
        case .unknown:  return accent.opacity(0.08)
        }
    }

    func shadowColor(accent: Color) -> Color {
        switch self {
        case .normal:   return Color(red: 0.10, green: 0.62, blue: 0.40).opacity(0.18)
        case .abnormal: return Color(red: 0.88, green: 0.44, blue: 0.08).opacity(0.18)
        case .unknown:  return Color.black.opacity(0.05)
        }
    }

    func borderColor(accent: Color) -> Color {
        switch self {
        case .normal:   return Color(red: 0.10, green: 0.62, blue: 0.40).opacity(0.22)
        case .abnormal: return Color(red: 0.88, green: 0.44, blue: 0.08).opacity(0.22)
        case .unknown:  return Color.white.opacity(0.80)
        }
    }
}

// MARK: - Metric Status Parser

private struct MetricStatusParser {
    static func evaluate(value: String, range: String, metricId: String) -> MetricStatus {
        guard let val = parseValue(value, metricId: metricId),
              let (lower, upper) = parseRange(range) else { return .unknown }
        switch (lower, upper) {
        case (let l?, let u?):
            if val >= l && val <= u { return .normal }
            if val > u {
                // Metrics where exceeding the upper bound is a positive sign, not a problem
                let higherIsBetter: Set<String> = [
                    // Activity & movement
                    "steps", "active-e", "walk-dist", "cycle-dist", "swim-dist",
                    "flights", "daylight", "physical-effort",
                    "walk-speed", "run-speed", "run-power", "run-stride",
                    "6mwt", "walk-steady", "stair-up", "stair-dn",
                    // Heart & fitness
                    "hrv", "vo2", "cardio-rec",
                    // Sleep stages (more REM/deep/core is better; total capped at ~9h so kept too)
                    "sleep-total", "sleep-rem", "sleep-deep", "sleep-core",
                    // Nutrition
                    "water", "water-today", "protein", "fiber",
                    // Body composition
                    "lean",
                    // Mindfulness
                    "mindful",
                ]
                return higherIsBetter.contains(metricId) ? .normal : .abnormal
            }
            return .abnormal
        case (let l?, nil):    return val >= l ? .normal : .abnormal
        case (nil, let u?):    return val <= u ? .normal : .abnormal
        case (nil, nil):       return .unknown
        }
    }

    private static func parseValue(_ str: String, metricId: String) -> Double? {
        let s = str.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, s != "—", s != "--", s.lowercased() != "no data" else { return nil }
        let cleaned = s.replacingOccurrences(of: ",", with: "")

        // "7h 23m" or "7h" → hours
        if cleaned.contains("h") {
            let parts = cleaned.components(separatedBy: "h")
            if let h = Double(parts[0].trimmingCharacters(in: .whitespaces)) {
                var total = h
                if parts.count > 1, let mStr = parts[1].trimmingCharacters(in: .whitespaces)
                    .components(separatedBy: "m").first,
                   let m = Double(mStr.trimmingCharacters(in: .whitespaces)) {
                    total += m / 60.0
                }
                return total
            }
        }

        // "45m" (minutes only, no hours) → convert to hours so sleep stage comparisons work
        if cleaned.hasSuffix("m"), let mins = Double(String(cleaned.dropLast()).trimmingCharacters(in: .whitespaces)) {
            return mins / 60.0
        }

        // "120/80 mmHg" → pick systolic or diastolic by ID
        if cleaned.contains("/") {
            let parts = cleaned.components(separatedBy: "/")
            let part = metricId == "dia-bp" ? (parts.last ?? cleaned) : (parts.first ?? cleaned)
            return extractFirstNumber(from: part)
        }

        return extractFirstNumber(from: cleaned)
    }

    private static func parseRange(_ range: String) -> (Double?, Double?)? {
        let s = range.replacingOccurrences(of: ",", with: "")

        if s.contains("≥") {
            let stripped = s.replacingOccurrences(of: "≥", with: "")
            if let val = extractFirstNumber(from: stripped) { return (val, nil) }
        }
        if s.contains("≤") {
            let stripped = s.replacingOccurrences(of: "≤", with: "")
            if let val = extractFirstNumber(from: stripped) { return (nil, val) }
        }

        // Try en-dash split first, then hyphen
        for sep in ["–", "-"] {
            let parts = s.components(separatedBy: sep)
            if parts.count == 2,
               let lo = extractFirstNumber(from: parts[0]),
               let hi = extractFirstNumber(from: parts[1]) {
                return (lo, hi)
            }
        }
        return nil
    }

    private static func extractFirstNumber(from str: String) -> Double? {
        let s = str.trimmingCharacters(in: .whitespaces)
        let isNegative = s.hasPrefix("-")
        var numStr = isNegative ? "-" : ""
        var foundDigit = false
        var foundDot = false
        let chars = isNegative ? s.dropFirst() : s[s.startIndex...]
        for c in chars {
            if c.isNumber {
                numStr.append(c); foundDigit = true
            } else if c == "." && foundDigit && !foundDot {
                numStr.append(c); foundDot = true
            } else if foundDigit { break }
        }
        return foundDigit ? Double(numStr) : nil
    }
}

// MARK: - Metric Card

private struct MetricCardView: View {
    let metric: HealthMetric
    let accentColor: Color
    let normalRange: String?

    @AppStorage("appLanguage") private var language: String = "en"
    @Environment(\.colorScheme) private var colorScheme
    private var isZh: Bool { language == "zh" }

    private var localizedTitle: String {
        guard isZh else { return metric.title }
        switch metric.id {
        // Activity
        case "steps":          return "步数"
        case "walk-dist":      return "步行距离"
        case "active-e":       return "活动热量"
        case "basal-e":        return "静息热量"
        case "exercise":       return "运动时间"
        case "stand":          return "站立时间"
        case "flights":        return "爬楼层数"
        case "cycle-dist":     return "骑行距离"
        case "swim-dist":      return "游泳距离"
        case "swim-strokes":   return "游泳划水"
        case "physical-effort":return "运动强度"
        case "daylight":       return "户外时间"
        // Mobility
        case "walk-speed":     return "步行速度"
        case "step-len":       return "步幅长度"
        case "walk-asym":      return "步态不对称"
        case "double-sup":     return "双支撑时间"
        case "stair-up":       return "上楼速度"
        case "stair-dn":       return "下楼速度"
        case "walk-steady":    return "步行稳定性"
        case "6mwt":           return "六分钟步行"
        case "run-speed":      return "跑步速度"
        case "run-power":      return "跑步功率"
        case "run-stride":     return "跑步步幅"
        case "vert-osc":       return "垂直振幅"
        case "gct":            return "触地时间"
        // Heart
        case "hr":             return "心率"
        case "rhr":            return "静息心率"
        case "whr":            return "步行平均心率"
        case "hrv":            return "心率变异性"
        case "vo2":            return "心肺适能"
        case "spo2":           return "血氧饱和度"
        case "resp":           return "呼吸频率"
        case "sys-bp":         return "收缩压"
        case "dia-bp":         return "舒张压"
        case "temp":           return "体温"
        case "cardio-rec":     return "心率恢复"
        case "wrist-temp":     return "腕温偏差"
        // Body
        case "weight":         return "体重"
        case "height":         return "身高"
        case "bmi":            return "体质指数"
        case "fat":            return "体脂率"
        case "lean":           return "瘦体重"
        // Sleep
        case "sleep-total":    return "总睡眠时长"
        case "sleep-bed":      return "卧床时间"
        case "sleep-rem":      return "快速眼动"
        case "sleep-core":     return "核心睡眠"
        case "sleep-deep":     return "深睡眠"
        // Nutrition
        case "diet-e":         return "膳食热量"
        case "water", "water-today": return "饮水量"
        case "protein":        return "蛋白质"
        case "carbs":          return "碳水化合物"
        case "nfat":           return "总脂肪"
        case "fiber":          return "膳食纤维"
        case "diet-sugar":     return "糖"
        case "sat-fat":        return "饱和脂肪"
        case "sodium":         return "钠"
        case "cholesterol":    return "胆固醇"
        // Mindfulness
        case "mindful":        return "正念时间"
        default:               return metric.title
        }
    }

    private var localizedSubtitle: String {
        // Show relative time for "Latest" metrics when we have a timestamp
        if metric.subtitle == "Latest", let date = metric.lastUpdated {
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .abbreviated
            if isZh { formatter.locale = Locale(identifier: "zh-Hans") }
            return formatter.localizedString(for: date, relativeTo: Date())
        }
        guard isZh else { return metric.subtitle }
        switch metric.subtitle {
        case "Today":       return "今日"
        case "Latest":      return "最新"
        case "Last night":  return "昨晚"
        case "VO₂ Max":     return "VO₂ 最大值"
        case "deviation from baseline": return "偏离基准值"
        default:            return metric.subtitle
        }
    }

    // Use metric's own normalRange (from CustomHealthStore) as fallback for custom entries
    private var effectiveRange: String? { metric.normalRange ?? normalRange }

    private var status: MetricStatus {
        guard let range = effectiveRange else { return .unknown }
        return MetricStatusParser.evaluate(value: metric.value, range: range, metricId: metric.id)
    }

    var body: some View {
        let s = status
        VStack(alignment: .leading, spacing: 0) {

            // Top: icon + badge/chevron
            HStack(alignment: .top) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(s.iconBg(accent: accentColor))
                        .frame(width: 38, height: 38)
                    Image(systemName: metric.systemImage)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(s.iconFg(accent: accentColor))
                        .symbolEffect(.bounce, value: metric.value)
                }
                Spacer()
                if let badge = s.badge {
                    Image(systemName: badge.icon)
                        .font(.system(size: 19))
                        .foregroundStyle(badge.color)
                        .symbolRenderingMode(.hierarchical)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 4)
                }
            }

            Spacer(minLength: 10)

            // Middle: title, value, subtitle
            VStack(alignment: .leading, spacing: 3) {
                Text(localizedTitle)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(s == .unknown ? Color.secondary : s.iconFg(accent: accentColor).opacity(0.75))
                    .lineLimit(1)

                Text(metric.value)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(s.valueColor)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                    .animation(.spring, value: metric.value)

                Text(localizedSubtitle)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            // Sparkline: hourly data for today
            if metric.intradayPoints.count >= 2 {
                let sparkColor = s == .unknown ? accentColor : s.iconFg(accent: accentColor)
                Chart(metric.intradayPoints, id: \.date) { point in
                    AreaMark(x: .value("Time", point.date), y: .value("Val", point.value))
                        .foregroundStyle(LinearGradient(colors: [sparkColor.opacity(0.3), sparkColor.opacity(0.05)],
                                                        startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.catmullRom)
                    LineMark(x: .value("Time", point.date), y: .value("Val", point.value))
                        .foregroundStyle(sparkColor)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                        .interpolationMethod(.catmullRom)
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartXScale(domain: Calendar.current.startOfDay(for: Date())...Date())
                .frame(height: 32)
                .padding(.top, 6)
            }

            Spacer(minLength: metric.intradayPoints.count >= 2 ? 4 : 10)

            // Bottom: status pill
            if let range = effectiveRange {
                let isCustom = metric.customEntryId != nil
                HStack(spacing: 4) {
                    if s != .unknown {
                        Image(systemName: s == .normal ? "checkmark" : "exclamationmark")
                            .font(.system(size: 7, weight: .black))
                    } else if isCustom {
                        Image(systemName: "info.circle")
                            .font(.system(size: 7, weight: .black))
                    }
                    Text(s == .normal ? "\(isZh ? "正常" : "Normal") · \(range)"
                         : s == .abnormal ? "\(isZh ? "需关注" : "Review") · \(range)"
                         : isCustom ? "\(isZh ? "参考" : "Rec"): \(range)"
                         : range)
                        .font(.system(size: 9, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundStyle(s.pillFg(accent: accentColor))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule(style: .continuous).fill(s.pillBg(accent: accentColor)))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 148, alignment: .topLeading)
        .background(cardBackground(for: s))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(s.borderColor(accent: accentColor), lineWidth: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(LinearGradient(colors: [.white.opacity(0.8), .clear], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5)
                .blendMode(.overlay)
        )
        .shadow(color: s.shadowColor(accent: accentColor).opacity(0.8), radius: 18, x: 0, y: 8)
    }

    @ViewBuilder
    private func cardBackground(for s: MetricStatus) -> some View {
        let isDark = colorScheme == .dark
        switch s {
        case .normal:
            LinearGradient(
                colors: isDark 
                    ? [Color(red: 0.10, green: 0.16, blue: 0.12), Color(red: 0.08, green: 0.12, blue: 0.09)]
                    : [Color(red: 0.90, green: 0.98, blue: 0.93), Color(red: 0.84, green: 0.96, blue: 0.89)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        case .abnormal:
            LinearGradient(
                colors: isDark 
                    ? [Color(red: 0.18, green: 0.12, blue: 0.08), Color(red: 0.14, green: 0.09, blue: 0.06)]
                    : [Color(red: 1.00, green: 0.96, blue: 0.88), Color(red: 1.00, green: 0.92, blue: 0.83)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        case .unknown:
            LinearGradient(
                colors: isDark 
                    ? [Color(white: 0.14), Color(white: 0.11)]
                    : [Color.white.opacity(0.96), Color.white.opacity(0.90)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        }
    }
}
