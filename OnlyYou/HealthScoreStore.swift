import Foundation

// MARK: - Daily Score

struct DailyHealthScore: Codable, Identifiable {
    var id: String { date.formatted(.iso8601.year().month().day()) }
    let date: Date
    let overall: Int?
    let sections: [String: Int]
}

// MARK: - Store

/// Stores the latest parsed section and overall scores from the AI report,
/// plus a multi-year rolling history of daily scores for trend charting.
final class HealthScoreStore: ObservableObject {
    static let shared = HealthScoreStore()

    @Published var overallScore: Int? = nil
    @Published var sectionScores: [String: Int] = [:]
    @Published var scoreHistory: [DailyHealthScore] = []

    private let udKey = "healthScores_v1"

    private var historyFileURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("health_score_history.json")
    }

    private init() {
        load()
        loadHistory()
    }

    func update(from reportText: String) {
        let (overall, sections) = Self.parse(reportText)
        overallScore = overall
        sectionScores = sections
        recordDailyScore(overall: overall, sections: sections)
        save()
    }

    // MARK: - Daily History

    private func recordDailyScore(overall: Int?, sections: [String: Int]) {
        let cal = Calendar.current
        // Replace any existing entry for today with the latest report
        scoreHistory.removeAll { cal.isDateInToday($0.date) }
        scoreHistory.append(DailyHealthScore(date: Date(), overall: overall, sections: sections))
        // Keep up to ~2 years so week/month/year/all chart ranges stay meaningful.
        let cutoff = cal.date(byAdding: .day, value: -730, to: Date()) ?? Date()
        scoreHistory = scoreHistory
            .filter { $0.date >= cutoff }
            .sorted { $0.date < $1.date }
        saveHistory()
    }

    /// Returns daily overall score trend text: "+2 over 7 days", "Stable", "↓1 this week", etc.
    func trendDescription(for sectionID: String? = nil, days: Int = 14) -> String {
        let recent = scoreHistory.suffix(days)
        guard recent.count >= 2 else { return "Not enough data yet" }
        let values: [Int]
        if let sid = sectionID {
            values = recent.compactMap { $0.sections[sid] }
        } else {
            values = recent.compactMap { $0.overall }
        }
        guard values.count >= 2 else { return "Not enough data yet" }
        let delta = values.last! - values.first!
        let direction = delta > 0 ? "↑" : (delta < 0 ? "↓" : "→")
        if delta == 0 { return "Stable over \(values.count) readings" }
        return "\(direction)\(abs(delta)) pts over last \(values.count) readings"
    }

    // MARK: - Parsing

    /// Parses "## Section Name — X/10" lines from the report.
    static func parse(_ text: String) -> (overall: Int?, sections: [String: Int]) {
        var overall: Int? = nil
        var sections: [String: Int] = [:]
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("#") else { continue }

            let hashCount = trimmed.prefix(while: { $0 == "#" }).count
            guard hashCount >= 2 else { continue }

            let stripped = trimmed.dropFirst(hashCount).trimmingCharacters(in: .whitespaces)
            for sep in [" \u{2014} ", " \u{2013} ", " - "] {
                if let sepRange = stripped.range(of: sep, options: .backwards),
                   let slashRange = stripped.range(of: "/10", options: .backwards),
                   slashRange.lowerBound > sepRange.upperBound {
                    let scoreStr = String(stripped[sepRange.upperBound..<slashRange.lowerBound])
                    guard let score = Int(scoreStr.trimmingCharacters(in: .whitespaces)) else { break }
                    let heading = String(stripped[stripped.startIndex..<sepRange.lowerBound])
                    let id = sectionID(from: heading)
                    if id == "overall" { overall = score }
                    else if !id.isEmpty { sections[id] = score }
                    break
                }
            }
        }
        return (overall, sections)
    }

    static func sectionID(from heading: String) -> String {
        let h = heading.lowercased()
        if h.contains("overall") { return "overall" }
        if h.contains("activity") || h.contains("movement") { return "activity" }
        if h.contains("heart") || h.contains("cardiovascular") { return "heart" }
        if h.contains("body") || h.contains("composition") { return "body" }
        if h.contains("sleep") { return "sleep" }
        if h.contains("nutrition") { return "nutrition" }
        if h.contains("mindfulness") || h.contains("mental") { return "mindfulness" }
        if h.contains("supplement") || h.contains("wellness schedule") { return "custom-supplements" }
        return ""
    }

    // MARK: - Persistence

    private func save() {
        var dict: [String: Int] = sectionScores
        if let o = overallScore { dict["overall"] = o }
        UserDefaults.standard.set(dict, forKey: udKey)
    }

    private func load() {
        guard let dict = UserDefaults.standard.dictionary(forKey: udKey) as? [String: Int] else { return }
        overallScore = dict["overall"]
        sectionScores = dict.filter { $0.key != "overall" }
    }

    private func saveHistory() {
        guard let url = historyFileURL,
              let data = try? JSONEncoder().encode(scoreHistory) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func loadHistory() {
        guard let url = historyFileURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([DailyHealthScore].self, from: data) else { return }
        scoreHistory = decoded
    }
}
