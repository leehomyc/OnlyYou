import Foundation

struct CustomHealthEntry: Codable, Identifiable, Equatable {
    let id: UUID
    let date: Date
    var groupID: UUID?
    var category: String   // e.g. "Wellness", "Supplements", "Lab Results", "Injections"
    var title: String      // e.g. "NAD+ Injection", "Botox", "ALT", "Vitamin D3"
    var value: String      // e.g. "500mg", "20 units", "25 U/L"
    var notes: String?
    var source: String     // "photo_scan" | "manual"
    var normalRange: String?  // e.g. "7–56 U/L", "20–50 ng/mL"
    var parentTitle: String?
    var nodeType: String?

    init(id: UUID = UUID(), date: Date = Date(), groupID: UUID? = nil, category: String, title: String,
         value: String, notes: String? = nil, source: String = "photo_scan",
         normalRange: String? = nil, parentTitle: String? = nil, nodeType: String? = nil) {
        self.id = id; self.date = date; self.groupID = groupID; self.category = category
        self.title = title; self.value = value; self.notes = notes
        self.source = source; self.normalRange = normalRange
        self.parentTitle = parentTitle; self.nodeType = nodeType
    }
}

final class CustomHealthStore: ObservableObject {
    static let shared = CustomHealthStore()

    @Published private(set) var entries: [CustomHealthEntry] = []

    private var fileURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("custom_health.json")
    }

    private init() { load() }

    @discardableResult
    func add(_ entry: CustomHealthEntry) -> Bool {
        guard !containsDuplicate(of: entry) else { return false }
        entries.insert(entry, at: 0)
        persist()
        self.scheduleNormalization()
        return true
    }

    func remove(id: UUID) {
        entries.removeAll { $0.id == id }
        persist()
    }

    func update(_ entry: CustomHealthEntry) {
        if let idx = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[idx] = entry
            persist()
        }
    }

    /// Groups recent entries into HealthSection format for the dashboard.
    /// Titles are kept as stored — AI normalization (scheduleNormalization) keeps them canonical.
    func dashboardSections() -> [HealthSection] {
        let cal = Calendar.current
        let cutoff = cal.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        let recent = entries.filter { $0.date >= cutoff }
        guard !recent.isEmpty else { return [] }

        var grouped: [String: [CustomHealthEntry]] = [:]
        for entry in recent { grouped[entry.category, default: []].append(entry) }

        return grouped.map { category, items in
            // Group by exact title — AI normalization ensures similar entries share the same title
            var byTitle: [String: [CustomHealthEntry]] = [:]
            for entry in items { byTitle[entry.title, default: []].append(entry) }

            let metrics = byTitle.map { title, titleEntries -> HealthMetric in
                let rep = titleEntries.sorted { $0.date > $1.date }.first!
                let dateStr = rep.date.formatted(.dateTime.month(.abbreviated).day())
                var m = HealthMetric(id: "custom-\(rep.id)", title: title,
                                     value: rep.value, subtitle: dateStr,
                                     systemImage: iconFor(category: category))
                m.isEditable = true
                m.customEntryId = rep.id
                m.normalRange = rep.normalRange ?? inferredRange(for: rep)
                return m
            }.sorted { $0.title < $1.title }

            return HealthSection(id: "custom-\(category.lowercased())",
                                  title: category,
                                  systemImage: iconFor(category: category),
                                  metrics: metrics)
        }.sorted { $0.title < $1.title }
    }

    /// Infers a recommended range from entry title/category when none was stored
    private func inferredRange(for entry: CustomHealthEntry) -> String? {
        let t = entry.title.lowercased()
        let cat = entry.category.lowercased()

        if cat == "water" || t.contains("water") || t.contains("hydrat") { return "2,000–3,000 mL/day" }

        if t.contains("vitamin d3") || t.contains("vitamin d ")  || t == "vitamin d" { return "600–4,000 IU/day" }
        if t.contains("vitamin c")  { return "65–2,000 mg/day" }
        if t.contains("vitamin b12") || t.contains("b-12") || t.contains("methylcobalamin") { return "2.4–1,000 mcg/day" }
        if t.contains("vitamin b6") || t.contains("b-6")   { return "1.3–100 mg/day" }
        if t.contains("vitamin a")  { return "700–3,000 mcg/day" }
        if t.contains("vitamin e")  { return "15–1,000 mg/day" }
        if t.contains("vitamin k")  { return "90–120 mcg/day" }
        if t.contains("vitamin b")  { return "See label for daily value" }
        if t.contains("folate") || t.contains("folic acid") { return "400–1,000 mcg/day" }

        if t.contains("magnesium")  { return "310–420 mg/day" }
        if t.contains("zinc")       { return "8–40 mg/day" }
        if t.contains("iron")       { return "8–45 mg/day" }
        if t.contains("calcium")    { return "1,000–2,500 mg/day" }
        if t.contains("potassium")  { return "2,600–3,400 mg/day" }
        if t.contains("selenium")   { return "55–400 mcg/day" }
        if t.contains("iodine")     { return "150–1,100 mcg/day" }

        if t.contains("omega-3") || t.contains("omega 3") || t.contains("fish oil") { return "250–2,000 mg/day" }
        if t.contains("coq10") || t.contains("coenzyme q") { return "100–300 mg/day" }
        if t.contains("nmn")        { return "250–1,000 mg/day" }
        if t.contains("nad+") || (t.contains("nad") && t.contains("iv")) { return "250–500 mg IV/session" }
        if t.contains("collagen")   { return "2.5–15 g/day" }
        if t.contains("probiotic")  { return "1–10 billion CFU/day" }
        if t.contains("melatonin")  { return "0.5–5 mg/night" }
        if t.contains("ashwagandha") { return "300–600 mg/day" }
        if t.contains("creatine")   { return "3–5 g/day" }
        if t.contains("biotin")     { return "30–300 mcg/day" }
        if t.contains("berberine")  { return "500–1,500 mg/day" }
        if t.contains("curcumin") || t.contains("turmeric") { return "500–2,000 mg/day" }
        if t.contains("glutathione") { return "250–1,000 mg/day" }
        if t.contains("resveratrol") { return "150–500 mg/day" }
        if t.contains("spermidine") { return "1–10 mg/day" }
        if t.contains("protein")    { return "20–40 g/serving" }

        return nil
    }

    private func iconFor(category: String) -> String {
        let lower = category.lowercased()
        switch lower {
        case "wellness": return "cross.fill"
        case "supplements": return "pills.fill"
        case "injections": return "syringe.fill"
        case "water": return "drop.fill"
        case "treatments": return "bandage.fill"
        case "lab results": return "cross.case.fill"
        case "medications", "medication": return "pill.fill"
        case "skincare": return "sparkles"
        case "recovery": return "bed.double.fill"
        case "physical therapy", "therapy": return "figure.strengthtraining.traditional"
        case "nutrition", "diet": return "fork.knife"
        case "fitness", "exercise", "workout": return "figure.run"
        case "mental health", "mindfulness": return "brain.head.profile"
        default:
            // Fuzzy match for common words
            if lower.contains("supplement") || lower.contains("vitamin") { return "pills.fill" }
            if lower.contains("inject") || lower.contains("peptide") { return "syringe.fill" }
            if lower.contains("water") || lower.contains("hydrat") { return "drop.fill" }
            if lower.contains("lab") || lower.contains("blood") || lower.contains("test") { return "cross.case.fill" }
            if lower.contains("sleep") || lower.contains("recover") { return "bed.double.fill" }
            if lower.contains("skin") || lower.contains("topical") { return "sparkles" }
            return "heart.circle.fill"
        }
    }

    // MARK: - AI Title Normalization

    private var normalizationTask: Task<Void, Never>?

    /// Debounced: waits 2 s after the last add() before calling AI, so batch inserts fire only once.
    private func scheduleNormalization() {
        normalizationTask?.cancel()
        normalizationTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.normalizeRecentTitles()
        }
    }

    /// Asks Gemini to group similar titles within each category and renames stored entries
    /// to their canonical form (e.g. "鱼油" + "鱼肝油" → "Fish Oil / Omega-3").
    func normalizeRecentTitles() async {
        let cal = Calendar.current
        let cutoff = cal.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        let recent = entries.filter {
            $0.date >= cutoff && !["food", "water", "nutrition", "diet"].contains($0.category.lowercased())
        }
        guard !recent.isEmpty else { return }

        guard let mapping = try? await GeminiService.normalizeCustomEntryTitles(recent),
              !mapping.isEmpty else { return }

        await MainActor.run {
            for (id, canonical) in mapping {
                guard let idx = entries.firstIndex(where: { $0.id == id }) else { continue }
                entries[idx].title = canonical
            }
            persist()
        }
    }

    private func containsDuplicate(of candidate: CustomHealthEntry) -> Bool {
        let calendar = Calendar.current
        return entries.contains { existing in
            guard calendar.isDate(existing.date, inSameDayAs: candidate.date) else { return false }
            guard normalizedLogText(existing.category) == normalizedLogText(candidate.category),
                  normalizedLogText(existing.title) == normalizedLogText(candidate.title),
                  normalizedLogText(existing.value) == normalizedLogText(candidate.value),
                  normalizedLogText(existing.parentTitle ?? "") == normalizedLogText(candidate.parentTitle ?? ""),
                  normalizedLogText(existing.nodeType ?? "") == normalizedLogText(candidate.nodeType ?? "")
            else { return false }

            // Quicklog entries are intentional re-logs — only block rapid double-taps (≤5 s)
            if candidate.source == "quicklog" {
                return abs(existing.date.timeIntervalSince(candidate.date)) <= 5
            }
            // For chat/scan entries prevent accidental double-logging within 20 minutes
            if calendar.isDateInToday(candidate.date) {
                return abs(existing.date.timeIntervalSince(candidate.date)) <= 20 * 60
            }
            return true
        }
    }

    private func normalizedLogText(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private func load() {
        guard let url = fileURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([CustomHealthEntry].self, from: data) else { return }
        entries = decoded
    }

    private func persist() {
        guard let url = fileURL,
              let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
