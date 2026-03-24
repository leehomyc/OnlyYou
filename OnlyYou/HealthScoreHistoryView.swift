import SwiftUI
import Charts

// MARK: - Section Metadata

private struct SectionMeta: Identifiable, Hashable {
    let id: String
    let label: String
    let labelZh: String
    let icon: String
}

private let allSectionMeta: [SectionMeta] = [
    SectionMeta(id: "activity",           label: "Activity",    labelZh: "活动",  icon: "figure.run"),
    SectionMeta(id: "heart",              label: "Heart",       labelZh: "心脏",  icon: "heart.fill"),
    SectionMeta(id: "body",               label: "Body",        labelZh: "体型",  icon: "figure.arms.open"),
    SectionMeta(id: "sleep",              label: "Sleep",       labelZh: "睡眠",  icon: "bed.double.fill"),
    SectionMeta(id: "nutrition",          label: "Nutrition",   labelZh: "营养",  icon: "fork.knife"),
    SectionMeta(id: "mindfulness",        label: "Mindfulness", labelZh: "正念",  icon: "brain.head.profile"),
    SectionMeta(id: "custom-supplements", label: "Supplements", labelZh: "补剂",  icon: "pills.fill"),
]

private enum ScoreChartRange: String, CaseIterable {
    case day = "1D"
    case week = "1W"
    case month = "1M"
    case year = "1Y"
    case all = "All"

    var days: Int? {
        switch self {
        case .day: return 1
        case .week: return 7
        case .month: return 30
        case .year: return 365
        case .all: return nil
        }
    }
}

private enum DateAxisMode {
    case exact([Date])
    case stride(Calendar.Component, Int)
}

private struct DateAxisConfig {
    let mode: DateAxisMode
    let format: Date.FormatStyle
}

private func filteredScorePoints(_ points: [(Date, Int)], range: ScoreChartRange) -> [(Date, Int)] {
    guard let days = range.days else { return points }
    let cal = Calendar.current
    let cutoff = cal.date(byAdding: .day, value: -(days - 1), to: cal.startOfDay(for: Date())) ?? Date()
    return points.filter { $0.0 >= cutoff }
}

private func uniqueChartDates(_ dates: [Date]) -> [Date] {
    let cal = Calendar.current
    var seen = Set<Date>()
    return dates.filter { date in
        let day = cal.startOfDay(for: date)
        guard !seen.contains(day) else { return false }
        seen.insert(day)
        return true
    }
}

private func shouldDrawTrendLine(for dates: [Date], range: ScoreChartRange) -> Bool {
    if range == .day {
        return false
    }
    return uniqueChartDates(dates).count > 1
}

private func chartDateDomain(for dates: [Date], range: ScoreChartRange) -> ClosedRange<Date> {
    let cal = Calendar.current
    let now = Date()

    if let days = range.days {
        let start = cal.date(byAdding: .day, value: -(days - 1), to: cal.startOfDay(for: now)) ?? now
        let end = now
        return start...end
    }

    guard let minDate = dates.min(), let maxDate = dates.max() else {
        let start = cal.date(byAdding: .day, value: -30, to: cal.startOfDay(for: now)) ?? now
        return start...now
    }

    let startDay = cal.startOfDay(for: minDate)
    let endDay = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: maxDate)) ?? maxDate
    if cal.isDate(startDay, inSameDayAs: endDay) {
        let start = cal.date(byAdding: .day, value: -1, to: startDay) ?? startDay.addingTimeInterval(-86_400)
        let end = cal.date(byAdding: .day, value: 1, to: endDay) ?? endDay.addingTimeInterval(86_400)
        return start...end
    }

    let span = endDay.timeIntervalSince(startDay)
    let padding = max(span * 0.06, 12 * 60 * 60)
    return startDay.addingTimeInterval(-padding)...endDay.addingTimeInterval(padding)
}

private func chartAxisConfig(for dates: [Date], range: ScoreChartRange) -> DateAxisConfig {
    let uniqueDates = uniqueChartDates(dates)
    if range == .all, uniqueDates.count <= 1 {
        return DateAxisConfig(
            mode: .exact(uniqueDates),
            format: .dateTime.month(.abbreviated).day().year(.twoDigits)
        )
    }

    switch range {
    case .day:
        return DateAxisConfig(mode: .exact(uniqueDates), format: .dateTime.month(.abbreviated).day())
    case .week:
        return DateAxisConfig(mode: .stride(.day, 1), format: .dateTime.month(.abbreviated).day())
    case .month:
        return DateAxisConfig(mode: .stride(.day, 7), format: .dateTime.month(.abbreviated).day())
    case .year:
        return DateAxisConfig(mode: .stride(.month, 2), format: .dateTime.month(.abbreviated))
    case .all:
        guard let first = uniqueDates.first, let last = uniqueDates.last else {
            return DateAxisConfig(mode: .exact([]), format: .dateTime.month(.abbreviated).day())
        }

        let spanDays = Calendar.current.dateComponents([.day], from: first, to: last).day ?? 0
        if spanDays <= 10 {
            return DateAxisConfig(mode: .stride(.day, 1), format: .dateTime.month(.abbreviated).day())
        }
        if spanDays <= 60 {
            return DateAxisConfig(mode: .stride(.day, 7), format: .dateTime.month(.abbreviated).day())
        }
        if spanDays <= 420 {
            return DateAxisConfig(mode: .stride(.month, 2), format: .dateTime.month(.abbreviated))
        }
        return DateAxisConfig(mode: .stride(.month, 3), format: .dateTime.month(.abbreviated).year(.twoDigits))
    }
}

// MARK: - Main View

struct HealthScoreHistoryView: View {
    @ObservedObject private var scoreStore = HealthScoreStore.shared
    @EnvironmentObject private var profileStore: UserProfileStore
    @EnvironmentObject private var dashboardVM: HealthDashboardViewModel

    @AppStorage("appTheme")    private var themeName: String = AppTheme.teal.rawValue
    @AppStorage("appLanguage") private var language: String = "en"
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss)    private var dismiss

    @State private var analysisText: String = ""
    @State private var isLoadingAnalysis = false
    @State private var analysisError: String?
    @State private var selectedRange: ScoreChartRange = .month
    @State private var selectedSection: SectionMeta?

    private var isZh: Bool { language == "zh" }
    private var isDark: Bool { colorScheme == .dark }
    private var teal: Color { (AppTheme(rawValue: themeName) ?? .teal).color }

    var body: some View {
        NavigationStack {
            ZStack {
                backgroundGradient.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if scoreStore.scoreHistory.isEmpty {
                            emptyStateCard
                        } else {
                            overallChartCard
                            sectionScoreListCard
                        }
                    }
                    .padding(16)
                    .padding(.bottom, 32)
                }
            }
            .navigationTitle(isZh ? "评分历史" : "Score History")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isZh ? "完成" : "Done") { dismiss() }
                }
            }
            .navigationDestination(item: $selectedSection) { meta in
                SectionScoreDetailView(meta: meta)
                    .environmentObject(profileStore)
                    .environmentObject(dashboardVM)
            }
            .task(id: selectedRange) { await fetchAnalysis() }
        }
    }

    // MARK: - Empty State

    private var emptyStateCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.system(size: 40))
                .foregroundStyle(teal.opacity(0.6))
            Text(isZh ? "暂无评分历史" : "No Score History Yet")
                .font(.headline)
            Text(isZh
                 ? "生成 AI 报告后，每次报告的评分将自动记录在此。"
                 : "Generate an AI Report to start recording daily health scores here.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(32)
        .background(cardBG)
    }

    // MARK: - Overall Chart + Inline AI Analysis

    private var overallChartCard: some View {
        let allPoints = scoreStore.scoreHistory.compactMap { d -> (Date, Int)? in
            guard let o = d.overall else { return nil }
            return (d.date, o)
        }
        let points = filteredScorePoints(allPoints, range: selectedRange)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "heart.text.square.fill").foregroundStyle(teal)
                Text(isZh ? "综合健康评分" : "Overall Health Score")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if let latest = points.last?.1 ?? scoreStore.overallScore { scoreChip(latest) }
            }

            Picker(isZh ? "时间范围" : "Range", selection: $selectedRange) {
                ForEach(ScoreChartRange.allCases, id: \.self) { range in
                    Text(range.rawValue).tag(range)
                }
            }
            .pickerStyle(.segmented)
            .tint(teal)

            if !points.isEmpty {
                scoreChart(points: points, color: teal, range: selectedRange).frame(height: 140)
            } else {
                Text(isZh ? "这个时间范围内暂无评分记录" : "No score data in this range yet")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(scoreStore.trendDescription(days: selectedRange.days ?? 30))
                .font(.caption).foregroundStyle(.secondary)

            Divider()

            // AI analysis — no suggestions, just analysis
            HStack {
                Image(systemName: "sparkles").foregroundStyle(teal)
                Text(isZh ? "AI 趋势分析" : "AI Trend Analysis")
                    .font(.caption.weight(.semibold))
                Spacer()
                if isLoadingAnalysis {
                    ProgressView().tint(teal).scaleEffect(0.8)
                } else if analysisText.isEmpty {
                    Button(isZh ? "生成分析" : "Generate") { Task { await fetchAnalysis() } }
                        .font(.caption.weight(.semibold)).foregroundStyle(teal)
                } else {
                    Button(isZh ? "刷新" : "Refresh") { Task { await fetchAnalysis() } }
                        .font(.caption).foregroundStyle(teal)
                }
            }

            if let err = analysisError {
                Text(err).font(.caption).foregroundStyle(.red)
            } else if !analysisText.isEmpty {
                if let attr = try? AttributedString(markdown: analysisText) {
                    Text(attr).font(.subheadline).lineSpacing(2)
                } else {
                    Text(analysisText).font(.subheadline).lineSpacing(2)
                }
            } else if !isLoadingAnalysis {
                Text(isZh
                     ? "点击生成分析，获取 AI 驱动的趋势洞察与建议。"
                     : "Tap Generate for AI-powered trend insights and suggestions.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(cardBG)
    }

    // MARK: - Section Score List (tappable)

    @ViewBuilder
    private var sectionScoreListCard: some View {
        let sectionsWithData = allSectionMeta.filter { meta in
            scoreStore.scoreHistory.contains { $0.sections[meta.id] != nil }
        }
        if !sectionsWithData.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(isZh ? "各项评分" : "Section Scores")
                    .font(.subheadline.weight(.semibold))
                    .padding(.bottom, 8)

                ForEach(Array(sectionsWithData.enumerated()), id: \.element.id) { idx, meta in
                    Button { selectedSection = meta } label: {
                        HStack(spacing: 10) {
                            Image(systemName: meta.icon)
                                .font(.system(size: 14))
                                .foregroundStyle(sectionColor(meta.id))
                                .frame(width: 22)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(isZh ? meta.labelZh : meta.label)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                Text(scoreStore.trendDescription(for: meta.id))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }

                            Spacer()

                            if let latest = scoreStore.scoreHistory.last?.sections[meta.id] {
                                scoreChip(latest)
                            }

                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if idx < sectionsWithData.count - 1 {
                        Divider().padding(.leading, 32)
                    }
                }
            }
            .padding(16)
            .background(cardBG)
        }
    }

    // MARK: - Fetch

    private func fetchAnalysis() async {
        guard GeminiService.isConfigured, !scoreStore.scoreHistory.isEmpty else { return }
        isLoadingAnalysis = true
        analysisError = nil
        let history = filteredHistory(for: selectedRange)
        do {
            analysisText = try await GeminiService.generateScoreTrendAnalysis(
                history: history,
                profile: profileStore.profile,
                language: language,
                selectedWindowLabel: selectedRange.rawValue
            )
        } catch {
            analysisError = error.localizedDescription
        }
        isLoadingAnalysis = false
    }

    private func filteredHistory(for range: ScoreChartRange) -> [DailyHealthScore] {
        guard let days = range.days else { return scoreStore.scoreHistory }
        let cal = Calendar.current
        let cutoff = cal.date(byAdding: .day, value: -(days - 1), to: cal.startOfDay(for: Date())) ?? Date()
        return scoreStore.scoreHistory.filter { $0.date >= cutoff }
    }

    // MARK: - Shared Helpers

    fileprivate func scoreChart(points: [(Date, Int)], color: Color, range: ScoreChartRange) -> some View {
        let dates = points.map(\.0)
        let domain = chartDateDomain(for: dates, range: range)
        let axisConfig = chartAxisConfig(for: dates, range: range)
        let drawLine = shouldDrawTrendLine(for: dates, range: range)

        return Chart {
            if drawLine, let firstDate = dates.first, let lastDate = dates.last {
                RectangleMark(
                    xStart: .value("Start", firstDate),
                    xEnd:   .value("End", lastDate),
                    yStart: .value("Lo", 7),
                    yEnd:   .value("Hi", 10)
                )
                .foregroundStyle(Color(red: 0.10, green: 0.62, blue: 0.40).opacity(0.07))
            }
            ForEach(points, id: \.0) { date, score in
                if drawLine {
                    LineMark(x: .value("Date", date), y: .value("Score", score))
                        .foregroundStyle(color)
                        .interpolationMethod(.linear)
                }
                PointMark(x: .value("Date", date), y: .value("Score", score))
                    .foregroundStyle(color).symbolSize(points.count == 1 ? 60 : 22)
            }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: 0...10)
        .chartYAxis {
            AxisMarks(values: [0, 5, 10]) { val in
                AxisGridLine()
                AxisValueLabel {
                    if let d = val.as(Int.self) { Text("\(d)").font(.system(size: 9)) }
                }
            }
        }
        .chartXAxis {
            switch axisConfig.mode {
            case .exact(let values):
                AxisMarks(values: values) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: axisConfig.format).font(.system(size: 9))
                }
            case .stride(let component, let count):
                AxisMarks(values: .stride(by: component, count: count)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: axisConfig.format).font(.system(size: 9))
                }
            }
        }
    }

    fileprivate func scoreChip(_ score: Int) -> some View {
        Text("\(score)/10")
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(scoreColor(score)))
    }

    fileprivate func scoreColor(_ score: Int) -> Color {
        switch score {
        case 8...10: return Color(red: 0.10, green: 0.62, blue: 0.40)
        case 6...7:  return Color(red: 0.80, green: 0.45, blue: 0.05)
        default:     return Color(red: 0.78, green: 0.20, blue: 0.20)
        }
    }

    fileprivate func sectionColor(_ id: String) -> Color {
        switch id {
        case "activity":    return Color(red: 0.20, green: 0.60, blue: 0.30)
        case "heart":       return Color(red: 0.85, green: 0.22, blue: 0.25)
        case "body":        return Color(red: 0.20, green: 0.45, blue: 0.80)
        case "sleep":       return Color(red: 0.36, green: 0.20, blue: 0.70)
        case "nutrition":   return Color(red: 0.80, green: 0.50, blue: 0.10)
        case "mindfulness": return Color(red: 0.20, green: 0.55, blue: 0.65)
        default:            return teal
        }
    }

    fileprivate var cardBG: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(isDark ? Color(white: 0.15) : Color.white.opacity(0.88))
            .overlay(RoundedRectangle(cornerRadius: 20)
                .stroke(isDark ? Color.white.opacity(0.10) : Color.white.opacity(0.65), lineWidth: 1))
            .shadow(color: .black.opacity(isDark ? 0.25 : 0.05), radius: 8, x: 0, y: 5)
    }

    fileprivate var backgroundGradient: LinearGradient {
        isDark
        ? LinearGradient(colors: [Color(red: 0.07, green: 0.07, blue: 0.10),
                                   Color(red: 0.05, green: 0.09, blue: 0.07)],
                         startPoint: .topLeading, endPoint: .bottomTrailing)
        : LinearGradient(colors: [Color(red: 0.97, green: 0.98, blue: 1.00),
                                   Color(red: 0.90, green: 0.95, blue: 0.93)],
                         startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

// MARK: - Section Score Detail View

private struct SectionScoreDetailView: View {
    let meta: SectionMeta

    @ObservedObject private var scoreStore = HealthScoreStore.shared
    @EnvironmentObject private var profileStore: UserProfileStore
    @EnvironmentObject private var dashboardVM: HealthDashboardViewModel
    @Environment(\.dismiss) private var dismiss

    @AppStorage("appTheme")    private var themeName: String = AppTheme.teal.rawValue
    @AppStorage("appLanguage") private var language: String = "en"
    @Environment(\.colorScheme) private var colorScheme

    @State private var analysisText: String = ""
    @State private var isLoadingAnalysis = false
    @State private var analysisError: String?
    @State private var selectedRange: ScoreChartRange = .month

    private var isZh: Bool { language == "zh" }
    private var isDark: Bool { colorScheme == .dark }
    private var teal: Color { (AppTheme(rawValue: themeName) ?? .teal).color }

    private var allPoints: [(Date, Int)] {
        scoreStore.scoreHistory.compactMap { d -> (Date, Int)? in
            guard let s = d.sections[meta.id] else { return nil }
            return (d.date, s)
        }
    }

    private var points: [(Date, Int)] {
        filteredScorePoints(allPoints, range: selectedRange)
    }

    var body: some View {
        ZStack {
            backgroundGradient.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    chartCard
                    aiCard
                }
                .padding(16)
                .padding(.bottom, 32)
            }
        }
        .navigationTitle(isZh ? meta.labelZh : meta.label)
        .navigationBarTitleDisplayMode(.large)
        .task(id: selectedRange) { await fetchAnalysis() }
    }

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: meta.icon).foregroundStyle(sectionColor(meta.id))
                Text(isZh ? meta.labelZh : meta.label)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if let latest = points.last?.1 { scoreChip(latest) }
            }

            Picker(isZh ? "时间范围" : "Range", selection: $selectedRange) {
                ForEach(ScoreChartRange.allCases, id: \.self) { range in
                    Text(range.rawValue).tag(range)
                }
            }
            .pickerStyle(.segmented)
            .tint(teal)

            if !points.isEmpty {
                scoreChart(points: points, color: sectionColor(meta.id), range: selectedRange).frame(height: 180)
            } else {
                Text(isZh ? "这个时间范围内暂无评分记录" : "No score data in this range yet")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Text(scoreStore.trendDescription(for: meta.id, days: selectedRange.days ?? 30))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .background(cardBG)
    }

    private var aiCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "sparkles").foregroundStyle(teal)
                Text(isZh ? "AI 分析" : "AI Analysis")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if isLoadingAnalysis {
                    ProgressView().tint(teal)
                } else if !analysisText.isEmpty {
                    Button(isZh ? "刷新" : "Refresh") { Task { await fetchAnalysis() } }
                        .font(.caption).foregroundStyle(teal)
                }
            }

            if let err = analysisError {
                Text(err).font(.caption).foregroundStyle(.red)
            } else if !analysisText.isEmpty {
                if let attr = try? AttributedString(markdown: analysisText) {
                    Text(attr).font(.subheadline).lineSpacing(2)
                } else {
                    Text(analysisText).font(.subheadline).lineSpacing(2)
                }
            } else if isLoadingAnalysis {
                HStack(spacing: 8) {
                    ProgressView().tint(teal)
                    Text(isZh ? "正在生成分析…" : "Generating analysis…")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text(isZh ? "点击刷新以获取 AI 分析" : "Tap Refresh to generate AI analysis")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(cardBG)
    }

    private func fetchAnalysis() async {
        guard GeminiService.isConfigured, !scoreStore.scoreHistory.isEmpty else { return }
        isLoadingAnalysis = true
        analysisError = nil
        let history = filteredHistory(for: selectedRange)
        do {
            analysisText = try await GeminiService.generateSectionScoreAnalysis(
                sectionID: meta.id,
                sectionLabel: isZh ? meta.labelZh : meta.label,
                sections: dashboardVM.sections,
                history: history,
                profile: profileStore.profile,
                language: language,
                selectedWindowLabel: selectedRange.rawValue
            )
        } catch {
            analysisError = error.localizedDescription
        }
        isLoadingAnalysis = false
    }

    private func filteredHistory(for range: ScoreChartRange) -> [DailyHealthScore] {
        guard let days = range.days else { return scoreStore.scoreHistory }
        let cal = Calendar.current
        let cutoff = cal.date(byAdding: .day, value: -(days - 1), to: cal.startOfDay(for: Date())) ?? Date()
        return scoreStore.scoreHistory.filter { $0.date >= cutoff }
    }

    // Helpers (same as parent)
    private func scoreChart(points: [(Date, Int)], color: Color, range: ScoreChartRange) -> some View {
        let dates = points.map(\.0)
        let domain = chartDateDomain(for: dates, range: range)
        let axisConfig = chartAxisConfig(for: dates, range: range)
        let drawLine = shouldDrawTrendLine(for: dates, range: range)

        return Chart {
            if drawLine, let firstDate = dates.first, let lastDate = dates.last {
                RectangleMark(
                    xStart: .value("Start", firstDate),
                    xEnd:   .value("End", lastDate),
                    yStart: .value("Lo", 7),
                    yEnd:   .value("Hi", 10)
                )
                .foregroundStyle(Color(red: 0.10, green: 0.62, blue: 0.40).opacity(0.07))
            }
            ForEach(points, id: \.0) { date, score in
                if drawLine {
                    LineMark(x: .value("Date", date), y: .value("Score", score))
                        .foregroundStyle(color)
                        .interpolationMethod(.linear)
                }
                PointMark(x: .value("Date", date), y: .value("Score", score))
                    .foregroundStyle(color).symbolSize(points.count == 1 ? 60 : 22)
            }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: 0...10)
        .chartYAxis {
            AxisMarks(values: [0, 5, 10]) { val in
                AxisGridLine()
                AxisValueLabel {
                    if let d = val.as(Int.self) { Text("\(d)").font(.system(size: 9)) }
                }
            }
        }
        .chartXAxis {
            switch axisConfig.mode {
            case .exact(let values):
                AxisMarks(values: values) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: axisConfig.format).font(.system(size: 9))
                }
            case .stride(let component, let count):
                AxisMarks(values: .stride(by: component, count: count)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: axisConfig.format).font(.system(size: 9))
                }
            }
        }
    }

    private func scoreChip(_ score: Int) -> some View {
        Text("\(score)/10")
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(scoreColor(score)))
    }

    private func scoreColor(_ score: Int) -> Color {
        switch score {
        case 8...10: return Color(red: 0.10, green: 0.62, blue: 0.40)
        case 6...7:  return Color(red: 0.80, green: 0.45, blue: 0.05)
        default:     return Color(red: 0.78, green: 0.20, blue: 0.20)
        }
    }

    private func sectionColor(_ id: String) -> Color {
        switch id {
        case "activity":    return Color(red: 0.20, green: 0.60, blue: 0.30)
        case "heart":       return Color(red: 0.85, green: 0.22, blue: 0.25)
        case "body":        return Color(red: 0.20, green: 0.45, blue: 0.80)
        case "sleep":       return Color(red: 0.36, green: 0.20, blue: 0.70)
        case "nutrition":   return Color(red: 0.80, green: 0.50, blue: 0.10)
        case "mindfulness": return Color(red: 0.20, green: 0.55, blue: 0.65)
        default:            return teal
        }
    }

    private var cardBG: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(isDark ? Color(white: 0.15) : Color.white.opacity(0.88))
            .overlay(RoundedRectangle(cornerRadius: 20)
                .stroke(isDark ? Color.white.opacity(0.10) : Color.white.opacity(0.65), lineWidth: 1))
            .shadow(color: .black.opacity(isDark ? 0.25 : 0.05), radius: 8, x: 0, y: 5)
    }

    private var backgroundGradient: LinearGradient {
        isDark
        ? LinearGradient(colors: [Color(red: 0.07, green: 0.07, blue: 0.10),
                                   Color(red: 0.05, green: 0.09, blue: 0.07)],
                         startPoint: .topLeading, endPoint: .bottomTrailing)
        : LinearGradient(colors: [Color(red: 0.97, green: 0.98, blue: 1.00),
                                   Color(red: 0.90, green: 0.95, blue: 0.93)],
                         startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
