import Foundation
import Combine

// MARK: - Quick Log Suggestion (display model, used throughout app)

struct QuickLogSuggestion: Identifiable {
    let id: UUID
    let emoji: String
    let title: String
    let nutritionSummary: String   // Short human-readable line e.g. "~95 kcal • 25g carbs"
    let entries: [CustomHealthEntry]
    var isDeletable: Bool = true
}

// MARK: - Quick Log Item (Codable stored model)

struct QuickLogItem: Identifiable, Codable {
    let id: UUID
    let emoji: String
    let title: String
    let nutritionSummary: String
    let templateEntries: [CustomHealthEntry]
    let addedAt: Date

    func toSuggestion() -> QuickLogSuggestion {
        QuickLogSuggestion(id: id, emoji: emoji, title: title,
                           nutritionSummary: nutritionSummary, entries: templateEntries)
    }
}

// MARK: - Quick Log Store

final class QuickLogStore: ObservableObject {
    static let shared = QuickLogStore()

    @Published private(set) var savedItems: [QuickLogItem] = []

    private let defaultsKey = "quickLogSavedItems"

    // Water 250 mL — always first, never deletable
    static let waterID   = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static var waterSuggestion: QuickLogSuggestion {
        QuickLogSuggestion(
            id: waterID,
            emoji: "💧",
            title: "Water",
            nutritionSummary: "250 mL",
            entries: [CustomHealthEntry(category: "Water", title: "Water",
                                        value: "250 mL", source: "quicklog",
                                        normalRange: "2000-3000 mL")],
            isDeletable: false
        )
    }

    private init() { load() }

    var displayItems: [QuickLogSuggestion] {
        [QuickLogStore.waterSuggestion] + savedItems.map { $0.toSuggestion() }
    }

    func contains(title: String) -> Bool {
        savedItems.contains { $0.title.lowercased() == title.lowercased() }
    }

    func add(title: String, emoji: String, nutritionSummary: String, entries: [CustomHealthEntry]) {
        guard !contains(title: title) else { return }
        let item = QuickLogItem(id: UUID(), emoji: emoji, title: title,
                                nutritionSummary: nutritionSummary,
                                templateEntries: entries, addedAt: Date())
        savedItems.append(item)
        save()
    }

    func remove(id: UUID) {
        savedItems.removeAll { $0.id == id }
        save()
    }

    // MARK: - Helpers for building display metadata

    static func emojiFor(category: String, title: String) -> String {
        let c = category.lowercased()
        let t = title.lowercased()
        if c.contains("water") || t == "water"             { return "💧" }
        if t.contains("coffee")                            { return "☕" }
        if t.contains("tea")                               { return "🍵" }
        if t.contains("fish oil") || t.contains("omega")  { return "🐟" }
        if t.contains("multivitamin") || t.contains("vitamin") { return "💊" }
        if t.contains("protein shake") || t.contains("whey") { return "🥤" }
        if t.contains("apple")                            { return "🍎" }
        if t.contains("banana")                           { return "🍌" }
        if t.contains("egg")                              { return "🥚" }
        if t.contains("salad")                            { return "🥗" }
        if t.contains("rice") || t.contains("noodle")    { return "🍚" }
        if c.contains("food") || c.contains("diet") || c.contains("nutrition") { return "🍽️" }
        if c.contains("supplement")                       { return "💊" }
        if c.contains("inject") || c.contains("peptide")  { return "💉" }
        if c.contains("wellness")                         { return "✨" }
        if c.contains("exercise") || c.contains("workout") { return "🏃" }
        if c.contains("medication")                       { return "💊" }
        return "📌"
    }

    /// Builds a short nutrition summary string from a set of entries.
    static func nutritionSummary(from entries: [CustomHealthEntry]) -> String {
        let calEntry = entries.first {
            let t = $0.title.lowercased()
            return t == "calories" || t == "energy" || t == "热量" || t == "卡路里"
        }
        var parts: [String] = []
        if let cal = calEntry { parts.append(cal.value) }
        for macro in ["protein", "carbs", "fat"] {
            if let e = entries.first(where: { $0.title.lowercased().hasPrefix(macro) }),
               !e.value.isEmpty {
                parts.append("\(e.value) \(macro.prefix(4))")
            }
        }
        if parts.isEmpty, let first = entries.first, !first.value.isEmpty {
            return first.value
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Persistence

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let items = try? JSONDecoder().decode([QuickLogItem].self, from: data) else { return }
        savedItems = items
    }

    private func save() {
        if let data = try? JSONEncoder().encode(savedItems) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }
}
