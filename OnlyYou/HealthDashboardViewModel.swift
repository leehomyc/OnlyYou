import Combine
import Foundation

struct IntradayPoint: Equatable {
    let date: Date
    let value: Double
}

struct HealthMetric: Identifiable, Equatable {
    let id: String
    let title: String
    var value: String
    let subtitle: String
    let systemImage: String
    var isEditable: Bool = false
    var customEntryId: UUID? = nil
    var normalRange: String? = nil
    var lastUpdated: Date? = nil
    var intradayPoints: [IntradayPoint] = []
}

struct HealthSection: Identifiable, Equatable {
    let id: String
    let title: String
    let systemImage: String
    let metrics: [HealthMetric]
}

enum HealthDashboardState: Equatable {
    case unavailable, notConnected, connecting, connected
}

@MainActor
final class HealthDashboardViewModel: ObservableObject {
    @Published private(set) var state: HealthDashboardState
    @Published private(set) var sections: [HealthSection] = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastUpdated: Date?
    @Published var errorMessage: String?

    private let service: HealthKitService
    private var cancellables = Set<AnyCancellable>()

    init(service: HealthKitService = HealthKitService()) {
        self.service = service
        self.state = service.isHealthDataAvailable ? .notConnected : .unavailable

        // Recompute nutrition whenever custom log entries change (e.g. after Scan & Log)
        CustomHealthStore.shared.$entries
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.recomputeNutritionFromLog() }
            }
            .store(in: &cancellables)
    }

    var canRefresh: Bool { state == .connected && !isLoading }

    /// Recomputes only the nutrition metrics from today's custom log entries.
    /// Fast path — no HealthKit fetch. Called on tab appear and when log entries change.
    func recomputeNutritionFromLog() {
        guard let idx = sections.firstIndex(where: { $0.id == "nutrition" }) else { return }
        let cal = Calendar.current
        let todayEntries = CustomHealthStore.shared.entries.filter { cal.isDateInToday($0.date) }

        // Sum water
        let totalWaterML = todayEntries
            .filter {
                let cat = $0.category.lowercased()
                let t   = $0.title.lowercased()
                return cat == "water" || t.contains("water") || t.contains("hydrat")
            }
            .map { parseWaterML($0.value) }
            .reduce(0, +)

        // Identify all titles that serve as parents to ANY other entry today to find structural 'leaves'
        var parentTitles: Set<String> = []
        for e in todayEntries {
            let pt = e.parentTitle?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            if !pt.isEmpty { parentTitles.insert(pt) }
        }

        // Sum nutrition metrics from today's Food/Nutrition/Diet entries only.
        var addCal = 0.0, addPro = 0.0, addCarb = 0.0, addFat = 0.0, addFiber = 0.0
        var addSugar = 0.0, addSatFat = 0.0, addSodium = 0.0, addChol = 0.0
        
        for e in todayEntries {
            let cat = e.category.lowercased()
            guard cat == "food" || cat == "nutrition" || cat == "diet" else { continue }
            
            let t = e.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let v = firstNumericValue(e.value)
            let lowerValue = e.value.lowercased()
            let isParent = parentTitles.contains(t)
            
            if isCalorieTitle(t) {
                // Always sum explicit calorie nodes (they are the precise calorie records)
                addCal += v
            } else if !isParent && (lowerValue.contains("kcal") || lowerValue.contains("cal") || lowerValue.contains("千卡") || lowerValue.contains("大卡")) {
                // If it's a LEAF node (no children) AND has calorie units, gracefully sum its inline value (e.g. quick logs)
                addCal += v
            }
            
            if isProteinTitle(t)           { addPro += v }
            else if isCarbTitle(t)         { addCarb += v }
            else if isSaturatedFatTitle(t) { addSatFat += v }
            else if isFatTitle(t)          { addFat += v }
            else if isFiberTitle(t)        { addFiber += v }
            else if isSugarTitle(t)        { addSugar += v }
            else if isSodiumTitle(t)       { addSodium += v }
            else if isCholesterolTitle(t)  { addChol += v }
        }

        let s = sections[idx]
        // Keep only the 6 canonical metrics; remove ALL custom entries (food names, macros, water)
        // since they've all been summed into the canonical values above.
        let updated: [HealthMetric] = s.metrics.compactMap { m -> HealthMetric? in
            if m.id.hasPrefix("custom-") { return nil }
            var copy = m
            switch m.id {
            case "diet-e":      copy.value = "\(Int(addCal)) kcal"
            case "protein":     copy.value = addPro   > 0 ? String(format: "%.1f g", addPro)   : "0 g"
            case "carbs":       copy.value = addCarb  > 0 ? String(format: "%.1f g", addCarb)  : "0 g"
            case "nfat":        copy.value = addFat   > 0 ? String(format: "%.1f g", addFat)   : "0 g"
            case "fiber":       copy.value = addFiber > 0 ? String(format: "%.1f g", addFiber) : "0 g"
            case "diet-sugar":  copy.value = addSugar > 0 ? String(format: "%.1f g", addSugar) : "0 g"
            case "sat-fat":     copy.value = addSatFat > 0 ? String(format: "%.1f g", addSatFat) : "0 g"
            case "sodium":      copy.value = addSodium > 0 ? "\(Int(addSodium.rounded())) mg" : "0 mg"
            case "cholesterol": copy.value = addChol > 0 ? "\(Int(addChol.rounded())) mg" : "0 mg"
            case "water-today": copy.value = totalWaterML > 0 ? "\(Int(totalWaterML)) mL" : "0 mL"
            default: break
            }
            return copy
        }
        sections[idx] = HealthSection(id: s.id, title: s.title, systemImage: s.systemImage, metrics: updated)
    }

    func prepare() async {
        guard service.isHealthDataAvailable else { state = .unavailable; return }
        await connectAndLoad()
    }

    func refresh() { Task { await refreshIfConnected() } }

    func refreshIfConnected() async {
        if state == .connected { await loadMetrics() } else { await connectAndLoad() }
    }

    private func connectAndLoad() async {
        guard service.isHealthDataAvailable else { state = .unavailable; return }
        errorMessage = nil
        isLoading = true
        state = .connecting
        do {
            try await service.requestAuthorization()
            state = .connected
            service.observeSleepChanges { [weak self] in
                Task { @MainActor [weak self] in self?.refresh() }
            }
            await loadMetrics()
        } catch {
            isLoading = false
            state = .notConnected
            errorMessage = error.dashboardMessage
        }
    }

    private func loadMetrics() async {
        guard service.isHealthDataAvailable else { state = .unavailable; return }
        errorMessage = nil
        isLoading = true
        do {
            var fetched = try await service.fetchDashboardSections()
            let customSections = CustomHealthStore.shared.dashboardSections()

            // Food / water / nutrition log items should flow into the nutrition totals only.
            // Do not merge rolling 30-day custom food sections into today's nutrition dashboard.
            let nutritionMergeIds: Set<String> = ["custom-food", "custom-water", "custom-nutrition", "custom-diet"]
            let remaining = customSections.filter { !nutritionMergeIds.contains($0.id) }

            if !remaining.isEmpty { fetched.append(contentsOf: remaining) }

            // Consolidate all water metrics in nutrition into one "Water" card
            if let idx = fetched.firstIndex(where: { $0.id == "nutrition" }) {
                let s = fetched[idx]
                let waterParts = s.metrics.filter { isWaterMetric($0) }
                let rest       = s.metrics.filter { !isWaterMetric($0) }
                if !waterParts.isEmpty {
                    let totalML = waterParts.map { parseWaterML($0.value) }.reduce(0, +)
                    let display = totalML > 0 ? "\(Int(totalML)) mL" : "0 mL"
                    let water = HealthMetric(id: "water-today", title: "Water", value: display,
                                             subtitle: "Today", systemImage: "drop.fill",
                                             normalRange: "2,000–3,000 mL/day")
                    fetched[idx] = HealthSection(id: s.id, title: s.title, systemImage: s.systemImage,
                                                 metrics: rest + [water])
                }
            }

            sections = fetched
            // Override nutrition metrics with today-only log totals (resets daily, ignores HealthKit).
            recomputeNutritionFromLog()
            lastUpdated = Date()
            isLoading = false
            HealthMemoryStore.shared.saveSnapshot(sections: sections)
        } catch {
            isLoading = false
            errorMessage = error.dashboardMessage
        }
    }
}

/// Extracts the first numeric value from a string like "218 kcal", "35.5 g", "No data" → 0
private func firstNumericValue(_ str: String) -> Double {
    guard !str.lowercased().contains("no data") else { return 0 }
    var numStr = ""; var found = false; var dot = false
    for c in str {
        if c.isNumber { numStr.append(c); found = true }
        else if c == "." && found && !dot { numStr.append(c); dot = true }
        else if found { break }
    }
    return found ? (Double(numStr) ?? 0) : 0
}

// MARK: - Multilingual nutrition keyword helpers
// Uses exact title matching so food names (e.g. "Protein Shake", "蛋白质奶昔")
// are never miscounted as macro grams.

private func isCalorieTitle(_ t: String) -> Bool {
    t == "calories" || t == "calorie" || t == "energy" || t == "dietary energy"
    || t == "热量" || t == "卡路里" || t == "能量"
}
private func isProteinTitle(_ t: String) -> Bool {
    t == "protein" || t == "dietary protein" || t == "蛋白质" || t == "蛋白"
}
private func isCarbTitle(_ t: String) -> Bool {
    t == "carbs" || t == "carb" || t == "carbohydrates" || t == "carbohydrate"
    || t == "total carbohydrates" || t == "total carbs"
    || t == "碳水化合物" || t == "碳水"
}
private func isFatTitle(_ t: String) -> Bool {
    t == "fat" || t == "total fat" || t == "dietary fat" || t == "dietary fat total"
    || t == "脂肪" || t == "总脂肪"
}
private func isFiberTitle(_ t: String) -> Bool {
    t == "fiber" || t == "fibre" || t == "dietary fiber" || t == "dietary fibre"
    || t == "total fiber" || t == "膳食纤维" || t == "纤维"
}
private func isSugarTitle(_ t: String) -> Bool {
    t == "sugar" || t == "total sugar" || t == "added sugar" || t == "糖" || t == "总糖"
}
private func isSaturatedFatTitle(_ t: String) -> Bool {
    t == "saturated fat" || t == "sat fat" || t == "dietary saturated fat" || t == "饱和脂肪"
}
private func isSodiumTitle(_ t: String) -> Bool {
    t == "sodium" || t == "钠"
}
private func isCholesterolTitle(_ t: String) -> Bool {
    t == "cholesterol" || t == "胆固醇"
}

private func isWaterMetric(_ m: HealthMetric) -> Bool {
    let t = m.title.lowercased()
    return m.id == "water" || t.contains("water") || t.contains("hydrat")
}

private func parseWaterML(_ value: String) -> Double {
    let v = value.lowercased()
    guard !v.contains("no data") else { return 0 }
    var numStr = ""; var found = false; var dot = false
    for c in v {
        if c.isNumber { numStr.append(c); found = true }
        else if c == "." && found && !dot { numStr.append(c); dot = true }
        else if found { break }
    }
    guard found, let num = Double(numStr) else {
        if v.contains("glass") || v.contains("cup") { return 240 }
        if v.contains("bottle") { return 500 }
        return 0
    }
    if v.contains(" l") && !v.contains("ml") { return num * 1000 }
    if v.contains("oz") { return num * 29.6 }
    return num  // assume mL
}

private extension Error {
    var dashboardMessage: String {
        if let e = self as? LocalizedError, let d = e.errorDescription { return d }
        return localizedDescription
    }
}
