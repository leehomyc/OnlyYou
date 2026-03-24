import Foundation

struct HealthSnapshot: Codable {
    let date: Date
    let sections: [SectionSnapshot]

    struct SectionSnapshot: Codable {
        let id: String
        let title: String
        let metrics: [MetricSnapshot]
    }

    struct MetricSnapshot: Codable {
        let title: String
        let value: String
    }

    var shortDateString: String {
        date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
    }
}

final class HealthMemoryStore {
    static let shared = HealthMemoryStore()

    private var snapshots: [HealthSnapshot] = []

    private var fileURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("health_memory.json")
    }

    private init() { load() }

    /// Call after dashboard data loads to persist a dated snapshot
    func saveSnapshot(sections: [HealthSection]) {
        let snapshot = HealthSnapshot(
            date: Date(),
            sections: sections.map { s in
                HealthSnapshot.SectionSnapshot(
                    id: s.id,
                    title: s.title,
                    metrics: s.metrics.map { HealthSnapshot.MetricSnapshot(title: $0.title, value: $0.value) }
                )
            }
        )
        let cal = Calendar.current
        // Replace any existing snapshot from today
        snapshots.removeAll { cal.isDate($0.date, inSameDayAs: snapshot.date) }
        snapshots.append(snapshot)
        snapshots.sort { $0.date < $1.date }
        persist()
    }

    /// Returns (date, rawValueString) pairs for a specific metric title across all snapshots
    func history(forMetricTitle title: String) -> [(date: Date, value: String)] {
        snapshots.compactMap { snap -> (Date, String)? in
            for section in snap.sections {
                if let m = section.metrics.first(where: { $0.title == title }) {
                    return (snap.date, m.value)
                }
            }
            return nil
        }
    }

    /// Returns formatted history for a single metric — used in per-metric AI analysis
    func formattedMetricHistory(title: String) -> String {
        let hist = history(forMetricTitle: title)
        guard !hist.isEmpty else { return "" }
        let df = DateFormatter(); df.dateStyle = .medium; df.timeStyle = .none
        return hist.map { "\(df.string(from: $0.date)): \($0.value)" }.joined(separator: "\n")
    }

    /// Returns formatted past health data for AI context (up to 7 most recent prior days)
    func formattedHistory() -> String {
        let cal = Calendar.current
        let past = snapshots.filter { !cal.isDateInToday($0.date) }
        guard !past.isEmpty else {
            return "No prior health history recorded yet — this appears to be the first session."
        }
        let recent = Array(past.suffix(7))
        return recent.map { snap in
            let lines = snap.sections.map { s in
                let metrics = s.metrics.map { "  • \($0.title): \($0.value)" }.joined(separator: "\n")
                return "[\(s.title)]\n\(metrics)"
            }.joined(separator: "\n")
            return "### \(snap.shortDateString)\n\(lines)"
        }.joined(separator: "\n\n")
    }

    /// Returns rich multi-timeframe health history for AI context:
    /// recent 7 days in full detail + representative snapshots from ~1 month, ~3 months, ~6 months, ~1 year, and earliest.
    func formattedHistoryMultiTimeframe() -> String {
        let cal = Calendar.current
        let now = Date()
        let past = snapshots.filter { !cal.isDateInToday($0.date) }.sorted { $0.date < $1.date }
        guard !past.isEmpty else {
            return "No prior health history recorded yet — this appears to be the first session."
        }

        var sections: [(header: String, snap: HealthSnapshot)] = []

        // 1. Recent 7 days — all available, newest first
        let sevenDaysAgo = cal.date(byAdding: .day, value: -7, to: now) ?? now
        let recent = past.filter { $0.date >= sevenDaysAgo }.reversed()
        for snap in recent {
            sections.append(("### \(snap.shortDateString)", snap))
        }

        // 2. Milestone snapshots — pick closest within ±14 days of each target
        let milestones: [(label: String, daysBack: Int)] = [
            ("~1 Month Ago", 30),
            ("~3 Months Ago", 90),
            ("~6 Months Ago", 180),
            ("~1 Year Ago", 365),
            ("~2 Years Ago", 730),
            ("~5 Years Ago", 1825)
        ]
        for m in milestones {
            let target = cal.date(byAdding: .day, value: -m.daysBack, to: now) ?? now
            let window: TimeInterval = 14 * 86400
            if let snap = past.filter({ abs($0.date.timeIntervalSince(target)) <= window })
                               .min(by: { abs($0.date.timeIntervalSince(target)) < abs($1.date.timeIntervalSince(target)) }) {
                // Avoid duplicating a snapshot already included in recent 7 days
                if snap.date < sevenDaysAgo {
                    sections.append(("## \(m.label) — \(snap.shortDateString)", snap))
                }
            }
        }

        // 3. Earliest available (if not already covered)
        if let earliest = past.first, earliest.date < sevenDaysAgo {
            let alreadyIncluded = sections.contains { $0.snap.date == earliest.date }
            if !alreadyIncluded {
                sections.append(("## Earliest Available — \(earliest.shortDateString)", earliest))
            }
        }

        return sections.map { header, snap in
            let body = snap.sections.map { s in
                let metrics = s.metrics.map { "  • \($0.title): \($0.value)" }.joined(separator: "\n")
                return "[\(s.title)]\n\(metrics)"
            }.joined(separator: "\n")
            return "\(header)\n\(body)"
        }.joined(separator: "\n\n")
    }

    private func load() {
        guard let url = fileURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([HealthSnapshot].self, from: data) else { return }
        snapshots = decoded
    }

    private func persist() {
        guard let url = fileURL,
              let data = try? JSONEncoder().encode(snapshots) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
