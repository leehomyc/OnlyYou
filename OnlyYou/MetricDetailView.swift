import SwiftUI
import Charts

// MARK: - History Chart Data

private struct MetricPoint: Identifiable {
    let id = UUID()
    let date: Date
    let numericValue: Double
    let rawValue: String
}

private func parseNumericValue(_ raw: String) -> Double? {
    let s = raw.trimmingCharacters(in: .whitespaces)
    guard s != "No data", s != "—" else { return nil }
    // "7h 30m" → hours
    if s.contains("h") {
        let parts = s.components(separatedBy: "h")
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
    // "45m" (minutes only, no hours) → hours; guards against false matches like "bpm"
    if s.hasSuffix("m"), let mins = Double(String(s.dropLast()).trimmingCharacters(in: .whitespaces)) {
        return mins / 60.0
    }
    // Extract first number (handles "75.3 kg", "+0.32 °C", "95%", etc.)
    var numStr = ""
    var foundDigit = false, foundDot = false
    let isNeg = s.hasPrefix("-") || s.hasPrefix("−")
    let chars = (isNeg ? String(s.dropFirst()) : s)
    for c in chars {
        if c.isNumber { numStr.append(c); foundDigit = true }
        else if c == "." && foundDigit && !foundDot { numStr.append(c); foundDot = true }
        else if foundDigit { break }
    }
    guard foundDigit, let v = Double(numStr) else { return nil }
    return isNeg ? -v : v
}

// MARK: - Metric Analysis Cache

private enum MetricAnalysisCache {
    private struct Entry: Codable {
        let text: String
        let suggestions: [String]
    }
    private static let key = "metricAnalysisCache_v1"

    static func get(title: String, value: String) -> (text: String, suggestions: [String])? {
        guard let data = UserDefaults.standard.data(forKey: key),
              let dict = try? JSONDecoder().decode([String: Entry].self, from: data),
              let entry = dict[cacheKey(title, value)] else { return nil }
        return (entry.text, entry.suggestions)
    }

    static func set(title: String, value: String, text: String, suggestions: [String]) {
        var dict: [String: Entry]
        if let data = UserDefaults.standard.data(forKey: key),
           let existing = try? JSONDecoder().decode([String: Entry].self, from: data) {
            dict = existing
        } else {
            dict = [:]
        }
        dict[cacheKey(title, value)] = Entry(text: text, suggestions: suggestions)
        if let data = try? JSONEncoder().encode(dict) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private static func cacheKey(_ title: String, _ value: String) -> String {
        "\(title.lowercased())|\(value)"
    }
}

// MARK: - ViewModel

@MainActor
final class MetricChatViewModel: ObservableObject {
    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var isLoading = false
    @Published var chatInput: String = ""
    @Published var error: String?

    private let maxConversationTurns = 24
    private var conversationHistory: [ConversationTurn] = []
    private var storedSections: [HealthSection] = []

    func startChat(metric: HealthMetric, section: HealthSection,
                   sections: [HealthSection], profile: UserProfile?) {
        storedSections = sections
        guard !isLoading, messages.isEmpty else { return }

        if let prompt = GeminiService.configurationPromptIfNeeded() {
            messages = [ChatMessage(role: .assistant, text: prompt.text)]
            return
        }

        // Cache hit — reuse analysis when the metric value hasn't changed
        if let cached = MetricAnalysisCache.get(title: metric.title, value: metric.value) {
            messages.append(ChatMessage(role: .assistant, text: cached.text,
                                        suggestions: cached.suggestions))
            appendConversationTurn(ConversationTurn(role: "model", text: cached.text))
            return
        }

        Task {
            isLoading = true
            let history = HealthMemoryStore.shared.formattedHistoryMultiTimeframe()
            let metricHistory = HealthMemoryStore.shared.formattedMetricHistory(title: metric.title)
            do {
                let response = try await GeminiService.analyzeMetric(
                    metric, section: section, allSections: sections,
                    profile: profile, healthHistory: history, metricHistory: metricHistory
                )
                messages.append(ChatMessage(role: .assistant, text: response.text,
                                            suggestions: response.suggestions))
                appendConversationTurn(ConversationTurn(role: "model", text: response.text))
                // Save so next open with same value is instant
                MetricAnalysisCache.set(title: metric.title, value: metric.value,
                                        text: response.text, suggestions: response.suggestions)
            } catch {
                self.error = error.localizedDescription
            }
            isLoading = false
        }
    }

    func send(text: String, profile: UserProfile?) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !isLoading else { return }
        chatInput = ""
        error = nil

        messages.append(ChatMessage(role: .user, text: trimmed))

        if let prompt = GeminiService.configurationPromptIfNeeded() {
            messages.append(ChatMessage(role: .assistant, text: prompt.text))
            return
        }

        appendConversationTurn(ConversationTurn(role: "user", text: trimmed))

        let typingID = UUID()
        messages.append(ChatMessage(id: typingID, role: .assistant, text: "", isTyping: true))

        Task {
            isLoading = true
            let history = HealthMemoryStore.shared.formattedHistoryMultiTimeframe()
            do {
                let response = try await GeminiService.chat(
                    history: conversationHistory,
                    sections: storedSections,
                    profile: profile,
                    healthHistory: history
                )
                if let idx = messages.firstIndex(where: { $0.id == typingID }) {
                    messages[idx] = ChatMessage(id: typingID, role: .assistant,
                                                text: response.text, suggestions: response.suggestions)
                }
                appendConversationTurn(ConversationTurn(role: "model", text: response.text))
            } catch {
                messages.removeAll { $0.id == typingID }
                self.error = error.localizedDescription
            }
            isLoading = false
        }
    }

    private func appendConversationTurn(_ turn: ConversationTurn) {
        conversationHistory.append(turn)
        if conversationHistory.count > maxConversationTurns {
            conversationHistory = Array(conversationHistory.suffix(maxConversationTurns))
        }
    }
}

// MARK: - View

struct MetricDetailView: View {
    let metric: HealthMetric
    let section: HealthSection
    let normalRange: String?

    @EnvironmentObject private var dashboardVM: HealthDashboardViewModel
    @EnvironmentObject private var profileStore: UserProfileStore
    @StateObject private var vm = MetricChatViewModel()
    @FocusState private var inputFocused: Bool
    @Environment(\.dismiss) private var dismiss

    @AppStorage("appTheme")    private var themeName: String = "teal"
    @AppStorage("appLanguage") private var language: String = "en"
    @Environment(\.colorScheme) private var colorScheme

    private var teal: Color { AppTheme(rawValue: themeName)?.color ?? AppTheme.teal.color }
    private var isDark: Bool { colorScheme == .dark }
    private var isZh:   Bool { language == "zh" }

    // MARK: - Time Range
    private enum ChartRange: String, CaseIterable {
        case day = "1D", week = "1W", month = "1M", year = "1Y", all = "All"
        var days: Int? {
            switch self {
            case .day:         return 1
            case .week:        return 7
            case .month:       return 30
            case .year:        return 365
            case .all:         return nil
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
    @State private var selectedRange: ChartRange = .month

    /// Live metric value from the dashboard (stays fresh after re-logs).
    private var liveMetric: HealthMetric {
        for s in dashboardVM.sections {
            if let m = s.metrics.first(where: { $0.id == metric.id }) { return m }
        }
        return metric
    }

    private var localizedMetricTitle: String {
        guard isZh else { return metric.title }
        switch metric.id {
        case "steps":           return "步数"
        case "walk-dist":       return "步行距离"
        case "active-e":        return "活动热量"
        case "basal-e":         return "静息热量"
        case "exercise":        return "运动时间"
        case "stand":           return "站立时间"
        case "flights":         return "爬楼层数"
        case "cycle-dist":      return "骑行距离"
        case "swim-dist":       return "游泳距离"
        case "swim-strokes":    return "游泳划水"
        case "physical-effort": return "运动强度"
        case "daylight":        return "户外时间"
        case "walk-speed":      return "步行速度"
        case "step-len":        return "步幅长度"
        case "walk-asym":       return "步态不对称"
        case "double-sup":      return "双支撑时间"
        case "stair-up":        return "上楼速度"
        case "stair-dn":        return "下楼速度"
        case "walk-steady":     return "步行稳定性"
        case "6mwt":            return "六分钟步行"
        case "run-speed":       return "跑步速度"
        case "run-power":       return "跑步功率"
        case "run-stride":      return "跑步步幅"
        case "vert-osc":        return "垂直振幅"
        case "gct":             return "触地时间"
        case "hr":              return "心率"
        case "rhr":             return "静息心率"
        case "whr":             return "步行平均心率"
        case "hrv":             return "心率变异性"
        case "vo2":             return "心肺适能"
        case "spo2":            return "血氧饱和度"
        case "resp":            return "呼吸频率"
        case "sys-bp":          return "收缩压"
        case "dia-bp":          return "舒张压"
        case "temp":            return "体温"
        case "cardio-rec":      return "心率恢复"
        case "wrist-temp":      return "腕温偏差"
        case "weight":          return "体重"
        case "height":          return "身高"
        case "bmi":             return "体质指数"
        case "fat":             return "体脂率"
        case "lean":            return "瘦体重"
        case "sleep-total":     return "总睡眠时长"
        case "sleep-bed":       return "卧床时间"
        case "sleep-rem":       return "快速眼动"
        case "sleep-core":      return "核心睡眠"
        case "sleep-deep":      return "深睡眠"
        case "diet-e":          return "膳食热量"
        case "water", "water-today": return "饮水量"
        case "protein":         return "蛋白质"
        case "carbs":           return "碳水化合物"
        case "nfat":            return "总脂肪"
        case "fiber":           return "膳食纤维"
        case "diet-sugar":      return "糖"
        case "sat-fat":         return "饱和脂肪"
        case "sodium":          return "钠"
        case "cholesterol":     return "胆固醇"
        case "mindful":         return "正念时间"
        default:                return metric.title
        }
    }

    private var localizedSectionTitle: String {
        guard isZh else { return section.title }
        switch section.id {
        case "activity":    return "活动"
        case "heart":       return "心脏"
        case "body":        return "身体组成"
        case "sleep":       return "睡眠"
        case "nutrition":   return "营养"
        case "mindfulness": return "正念"
        default:            return section.title
        }
    }

    private var effectiveRange: String? { metric.normalRange ?? normalRange }

    /// True if this metric is a daily-reset nutrition metric sourced from the custom log
    private var isCustomLogNutrition: Bool {
        let nutritionIDs: Set<String> = ["diet-e", "protein", "carbs", "nfat", "fiber", "water", "water-today"]
        return nutritionIDs.contains(metric.id)
    }

    private var historyPoints: [MetricPoint] {
        let allPoints: [MetricPoint]
        if isCustomLogNutrition {
            allPoints = customLogNutritionHistory()
        } else {
            let raw = HealthMemoryStore.shared.history(forMetricTitle: metric.title).compactMap { item -> MetricPoint? in
                guard let v = parseNumericValue(item.value) else { return nil }
                return MetricPoint(date: item.date, numericValue: v, rawValue: item.value)
            }
            // Remove consecutive identical values — daily snapshots repeat the last known lab/custom value
            // across days even when no new measurement was taken.
            allPoints = raw.reduce(into: [MetricPoint]()) { acc, pt in
                if acc.last?.rawValue != pt.rawValue { acc.append(pt) }
            }
        }
        guard let days = selectedRange.days else { return allPoints }
        let cutoff = Calendar.current.date(
            byAdding: .day,
            value: -(days - 1),
            to: Calendar.current.startOfDay(for: Date())
        ) ?? Date()
        return allPoints.filter { $0.date >= cutoff }
    }

    /// Computes daily totals for a nutrition metric from CustomHealthStore (all available history)
    private func customLogNutritionHistory() -> [MetricPoint] {
        let cal = Calendar.current
        // No cutoff — return all available nutrition history; range filtering happens in historyPoints
        let cutoff = cal.date(byAdding: .year, value: -2, to: cal.startOfDay(for: Date())) ?? Date()
        let foodCats: Set<String> = ["food", "water"]

        // Group entries by day
        var byDay: [Date: Double] = [:]
        for entry in CustomHealthStore.shared.entries {
            guard entry.date >= cutoff,
                  foodCats.contains(entry.category.lowercased()) else { continue }
            let t = entry.title.lowercased()
            let v = parseNumericValue(entry.value) ?? 0
            guard matchesMetric(title: t) && v > 0 else { continue }
            let day = cal.startOfDay(for: entry.date)
            byDay[day, default: 0] += v
        }

        guard !byDay.isEmpty else { return [] }

        return byDay
            .sorted { $0.key < $1.key }
            .map { day, total in
                let formatted = formatNutritionValue(total)
                return MetricPoint(date: day, numericValue: total, rawValue: formatted)
            }
    }

    private func matchesMetric(title: String) -> Bool {
        switch metric.id {
        case "diet-e":  return title.contains("calori") || title.contains("energy")
        case "protein": return title.contains("protein")
        case "carbs":   return title.contains("carb")
        case "nfat":    return title.contains("fat") && !title.contains("saturated")
        case "fiber":   return title.contains("fiber")
        case "water", "water-today": return title.contains("water") || title.contains("hydrat")
        default:        return false
        }
    }

    private func formatNutritionValue(_ v: Double) -> String {
        switch metric.id {
        case "diet-e":               return "\(Int(v)) kcal"
        case "water", "water-today": return "\(Int(v)) mL"
        default:                     return String(format: "%.1f g", v)
        }
    }

    private func uniqueChartDates(from points: [MetricPoint]) -> [Date] {
        let cal = Calendar.current
        var seen = Set<Date>()
        return points.map(\.date).filter { date in
            let day = cal.startOfDay(for: date)
            guard !seen.contains(day) else { return false }
            seen.insert(day)
            return true
        }
    }

    private func shouldDrawTrendLine(for points: [MetricPoint]) -> Bool {
        if selectedRange == .day {
            return false
        }
        return uniqueChartDates(from: points).count > 1
    }

    private func chartDomain(for points: [MetricPoint]) -> ClosedRange<Date> {
        let cal = Calendar.current
        let now = Date()

        if let days = selectedRange.days {
            let start = cal.date(
                byAdding: .day,
                value: -(days - 1),
                to: cal.startOfDay(for: now)
            ) ?? now
            return start...now
        }

        guard let minDate = points.map(\.date).min(), let maxDate = points.map(\.date).max() else {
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

    private func axisConfig(for points: [MetricPoint]) -> DateAxisConfig {
        let dates = uniqueChartDates(from: points)
        if selectedRange == .all, dates.count <= 1 {
            return DateAxisConfig(
                mode: .exact(dates),
                format: .dateTime.month(.abbreviated).day().year(.twoDigits)
            )
        }

        switch selectedRange {
        case .day:
            return DateAxisConfig(mode: .exact(dates), format: .dateTime.month(.abbreviated).day())
        case .week:
            return DateAxisConfig(mode: .stride(.day, 1), format: .dateTime.month(.abbreviated).day())
        case .month:
            return DateAxisConfig(mode: .stride(.day, 7), format: .dateTime.month(.abbreviated).day())
        case .year:
            return DateAxisConfig(mode: .stride(.month, 2), format: .dateTime.month(.abbreviated))
        case .all:
            guard let first = dates.first, let last = dates.last else {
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

    var body: some View {
        NavigationStack {
            ZStack {
                backgroundGradient.ignoresSafeArea()
                    .onTapGesture { inputFocused = false }

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            // Metric header
                            metricHeader

                            // History chart (if any data available)
                            if !historyPoints.isEmpty {
                                historyChartCard
                            }

                            // Loading
                            if vm.isLoading && vm.messages.isEmpty {
                                analysisLoadingCard
                            }

                            // Error
                            if let err = vm.error, vm.messages.isEmpty {
                                errorCard(err)
                            }

                            // Chat messages
                            ForEach(vm.messages) { msg in
                                messageBubble(msg, displayText: msg.text) { suggestion in
                                    vm.send(text: suggestion, profile: profileStore.profile)
                                    scrollToBottom(proxy)
                                }
                            }

                            if let err = vm.error, !vm.messages.isEmpty {
                                Text(err).font(.caption).foregroundStyle(.red).padding(.horizontal, 16)
                            }

                            Color.clear.frame(height: 1).id("bottom")
                        }
                        .padding(16)
                        .padding(.bottom, 80)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: vm.messages.count) { _ in scrollToBottom(proxy) }
                }
            }
            .navigationTitle(localizedMetricTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isZh ? "完成" : "Done") { dismiss() }
                }
                if inputFocused {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(isZh ? "完成" : "Done") { inputFocused = false }
                            .font(.subheadline.weight(.medium))
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { chatInputBar }
            .task {
                vm.startChat(metric: metric, section: section,
                             sections: dashboardVM.sections, profile: profileStore.profile)
            }
        }
    }

    // MARK: - Metric Header

    private var metricHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.2))
                        .frame(width: 52, height: 52)
                    Image(systemName: metric.systemImage)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white)
                        .symbolEffect(.bounce, value: liveMetric.value)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(localizedSectionTitle)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.78))
                    Text(localizedMetricTitle)
                        .font(.headline)
                        .foregroundStyle(.white)
                }
                Spacer()
            }

            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Text(liveMetric.value)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                    .animation(.spring, value: liveMetric.value)
                Spacer()
                if let range = effectiveRange {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(isZh ? "正常范围" : "Normal Range")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.7))
                        Text(range)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .fill(LinearGradient(
                    colors: [teal, Color(red: 0.08, green: 0.27, blue: 0.37)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
                .shadow(color: teal.opacity(0.35), radius: 24, x: 0, y: 12)
        )
    }

    // MARK: - History Chart

    private var historyChartCard: some View {
        let points = historyPoints
        let values = points.map { $0.numericValue }
        let minVal = (values.min() ?? 0)
        let maxVal = (values.max() ?? 1)
        let padding = max((maxVal - minVal) * 0.2, 0.5)
        let yMin = minVal - padding
        let yMax = maxVal + padding
        let xDomain = chartDomain(for: points)
        let axisConfig = axisConfig(for: points)
        let drawLine = shouldDrawTrendLine(for: points)

        // Determine unit suffix for Y axis label
        let unit: String = {
            let v = liveMetric.value
            if v.contains("bpm") { return "bpm" }
            if v.contains("kg") { return "kg" }
            if v.contains("kcal") { return "kcal" }
            if v.contains("%") { return "%" }
            if v.contains("mmHg") { return "mmHg" }
            if v.contains("mg/dL") { return "mg/dL" }
            if v.contains("°C") { return "°C" }
            if v.contains("ms") { return "ms" }
            if v.contains("min") { return "min" }
            if v.contains("h") && v.contains("m") { return "hrs" }
            if v.contains("h") { return "hrs" }
            return ""
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: points.count == 1 ? "chart.dots.scatter" : "chart.line.uptrend.xyaxis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(teal)
                Text(points.count == 1
                    ? (isZh ? "历史 — 1 条记录" : "History — 1 reading")
                    : (isZh ? "趋势 — 最近 \(points.count) 条记录" : "Trend — \(points.count) readings")
                )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(teal)
                Spacer()
                Text(points.last?.rawValue ?? "")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            // Time-range picker
            Picker(isZh ? "时间范围" : "Range", selection: $selectedRange) {
                ForEach(ChartRange.allCases, id: \.self) { range in
                    Text(range.rawValue).tag(range)
                }
            }
            .pickerStyle(.segmented)
            .tint(teal)

            Chart {
                // Normal range band (only meaningful with 2+ points to span)
                if drawLine,
                   let range = effectiveRange,
                   let (lo, hi) = parseRangeBounds(range),
                   let firstDate = points.first?.date,
                   let lastDate = points.last?.date {
                    RectangleMark(
                        xStart: .value("Start", firstDate),
                        xEnd:   .value("End",   lastDate),
                        yStart: .value("Lo", lo),
                        yEnd:   .value("Hi", hi)
                    )
                    .foregroundStyle(Color(red: 0.10, green: 0.62, blue: 0.40).opacity(0.08))
                }

                ForEach(points) { pt in
                    if drawLine {
                        LineMark(
                            x: .value("Date", pt.date),
                            y: .value(metric.title, pt.numericValue)
                        )
                        .foregroundStyle(teal)
                        .interpolationMethod(.linear)
                    }

                    PointMark(
                        x: .value("Date", pt.date),
                        y: .value(metric.title, pt.numericValue)
                    )
                    .foregroundStyle(teal)
                    .symbolSize(points.count == 1 ? 60 : 30)
                    .annotation(position: .top) {
                        if points.count == 1 {
                            Text(pt.rawValue)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(teal)
                        }
                    }
                }
            }
            .chartXScale(domain: xDomain)
            .chartYScale(domain: yMin...yMax)
            .chartYAxis {
                AxisMarks(position: .leading) { val in
                    AxisGridLine()
                    AxisValueLabel {
                        if let d = val.as(Double.self) {
                            Text("\(String(format: d.truncatingRemainder(dividingBy: 1) == 0 ? "%.0f" : "%.1f", d))\(unit.isEmpty ? "" : " \(unit)")")
                                .font(.system(size: 9))
                        }
                    }
                }
            }
            .chartXAxis {
                switch axisConfig.mode {
                case .exact(let values):
                    AxisMarks(values: values) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: axisConfig.format)
                            .font(.system(size: 9))
                    }
                case .stride(let component, let count):
                    AxisMarks(values: .stride(by: component, count: count)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: axisConfig.format)
                            .font(.system(size: 9))
                    }
                }
            }
            .frame(height: 140)
        }
        .padding(16)
        .background(cardBG)
    }

    /// Parse "7–56 U/L" or "60–100 bpm" into (lower, upper) for the chart range band
    private func parseRangeBounds(_ range: String) -> (Double, Double)? {
        let s = range.replacingOccurrences(of: ",", with: "")
        for sep in ["–", "-"] {
            let parts = s.components(separatedBy: sep)
            if parts.count == 2 {
                func firstNum(_ str: String) -> Double? {
                    var n = ""; var found = false; var dot = false
                    let neg = str.trimmingCharacters(in: .whitespaces).hasPrefix("-")
                    for c in (neg ? String(str.trimmingCharacters(in: .whitespaces).dropFirst()) : str) {
                        if c.isNumber { n.append(c); found = true }
                        else if c == "." && found && !dot { n.append(c); dot = true }
                        else if found { break }
                    }
                    return found ? (neg ? -(Double(n) ?? 0) : Double(n)) : nil
                }
                if let lo = firstNum(parts[0]), let hi = firstNum(parts[1]) { return (lo, hi) }
            }
        }
        return nil
    }

    // MARK: - Loading

    private var analysisLoadingCard: some View {
        HStack(spacing: 14) {
            ProgressView().tint(teal)
            VStack(alignment: .leading, spacing: 3) {
                Text(isZh ? "正在分析 \(localizedMetricTitle)…" : "Analysing \(localizedMetricTitle)…")
                    .font(.subheadline.weight(.medium))
                Text(isZh ? "AI 正在检查您的数据与趋势。" : "AI is checking your data and trends.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBG)
    }

    private func errorCard(_ msg: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(msg).font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBG)
    }

    // MARK: - Chat Bubbles

    private func messageBubble(_ msg: ChatMessage, displayText: String, onSuggestion: @escaping (String) -> Void) -> some View {
        VStack(alignment: msg.role == .user ? .trailing : .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 8) {
                if msg.role == .user {
                    Spacer(minLength: 50)
                } else {
                    AssistantChatAvatarView(size: 30)
                }

                if msg.isTyping {
                    typingIndicator
                } else if msg.role == .user {
                    Group {
                        if let attr = try? AttributedString(markdown: displayText) {
                            Text(attr)
                        } else {
                            Text(displayText)
                        }
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(teal)
                            .shadow(color: .black.opacity(0.05), radius: 6, x: 0, y: 3)
                    )
                    .foregroundStyle(.white)
                    .textSelection(.enabled)
                } else {
                    RichTextView(
                        text: displayText,
                        font: .subheadline,
                        color: isDark ? Color.primary : Color(red: 0.14, green: 0.18, blue: 0.22)
                    )
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(isDark ? Color(white: 0.20) : Color.white.opacity(0.92))
                            .shadow(color: .black.opacity(isDark ? 0.3 : 0.05), radius: 6, x: 0, y: 3)
                    )
                }

                if msg.role == .user {
                    UserChatAvatarView(size: 30, emoji: profileStore.profile.avatarEmoji)
                } else {
                    Spacer(minLength: 50)
                }
            }

            if msg.role == .assistant && !msg.suggestions.isEmpty && !msg.isTyping {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(msg.suggestions, id: \.self) { s in
                        Button { onSuggestion(s) } label: {
                            HStack(spacing: 6) {
                                Text(s).font(.caption.weight(.medium)).multilineTextAlignment(.leading)
                                Spacer()
                                Image(systemName: "arrow.up.circle.fill").font(.caption)
                            }
                            .foregroundStyle(teal)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(teal.opacity(0.07))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(teal.opacity(0.22), lineWidth: 1))
                            )
                        }
                    }
                }
                .padding(.leading, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: msg.role == .user ? .trailing : .leading)
    }

    private var typingIndicator: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(Color.secondary.opacity(0.5))
                    .frame(width: 7, height: 7)
                    .animation(.easeInOut(duration: 0.5).repeatForever().delay(Double(i) * 0.15),
                               value: vm.isLoading)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(isDark ? Color(white: 0.20) : Color.white.opacity(0.92))
                .shadow(color: .black.opacity(isDark ? 0.3 : 0.05), radius: 6, x: 0, y: 3)
        )
    }

    // MARK: - Chat Input

    private var chatInputBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                TextField(isZh ? "询问 \(localizedMetricTitle)…" : "Ask about \(localizedMetricTitle)…",
                          text: $vm.chatInput, axis: .vertical)
                    .font(.subheadline)
                    .lineLimit(1...4)
                    .focused($inputFocused)
                    .submitLabel(.send)
                    .onSubmit { if canSend { vm.send(text: vm.chatInput, profile: profileStore.profile) } }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(isDark ? Color(white: 0.18) : Color.white.opacity(0.95))
                            .overlay(RoundedRectangle(cornerRadius: 22)
                                .stroke(isDark ? Color.white.opacity(0.12) : Color.gray.opacity(0.18), lineWidth: 1))
                    )

                Button { vm.send(text: vm.chatInput, profile: profileStore.profile) } label: {
                    Image(systemName: vm.isLoading ? "ellipsis.circle.fill" : "arrow.up.circle.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(canSend ? teal : Color.gray.opacity(0.4))
                }
                .disabled(!canSend)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.ultraThinMaterial)
        }
    }

    private var canSend: Bool {
        !vm.chatInput.trimmingCharacters(in: .whitespaces).isEmpty && !vm.isLoading
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo("bottom") }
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
        ? LinearGradient(
            colors: [Color(red: 0.07, green: 0.07, blue: 0.10),
                     Color(red: 0.05, green: 0.09, blue: 0.07),
                     Color(red: 0.09, green: 0.06, blue: 0.06)],
            startPoint: .topLeading, endPoint: .bottomTrailing
          )
        : LinearGradient(
            colors: [Color(red: 0.97, green: 0.98, blue: 1.00),
                     Color(red: 0.90, green: 0.95, blue: 0.93),
                     Color(red: 0.98, green: 0.93, blue: 0.91)],
            startPoint: .topLeading, endPoint: .bottomTrailing
          )
    }
}
