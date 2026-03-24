import Foundation

// MARK: - Persisted Message

struct PersistedChatMessage: Codable {
    let role: String   // "user" | "assistant"
    let text: String
    let date: Date

    init(role: String, text: String) {
        self.role = role
        self.text = text
        self.date = Date()
    }
}

// MARK: - Store

final class DailyChatStore {
    static let shared = DailyChatStore()

    private let fm = FileManager.default

    private var docsURL: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private func fileURL(for date: Date = Date()) -> URL {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        return docsURL.appendingPathComponent("health_chat_\(fmt.string(from: date)).json")
    }

    func loadTodayMessages() -> [PersistedChatMessage] {
        guard let data = try? Data(contentsOf: fileURL()),
              let msgs = try? JSONDecoder().decode([PersistedChatMessage].self, from: data)
        else { return [] }
        return msgs
    }

    func append(_ message: PersistedChatMessage) {
        var msgs = loadTodayMessages()
        msgs.append(message)
        if let data = try? JSONEncoder().encode(msgs) {
            try? data.write(to: fileURL(), options: .atomic)
        }
    }

    // Today's CustomHealthStore entries formatted for AI context
    static func formattedTodayLog() -> String {
        let cal = Calendar.current
        let entries = CustomHealthStore.shared.entries
            .filter { cal.isDateInToday($0.date) }
            .sorted { $0.date < $1.date }
        guard !entries.isEmpty else { return "Nothing logged today yet." }
        let timeFmt = DateFormatter()
        timeFmt.dateFormat = "h:mm a"
        let grouped = groupedEntries(entries)
        var lines = ["Today's log:"]
        for group in grouped {
            let roots = hierarchyRoots(for: group)
            let header = preferredHeader(from: roots)?.entry ?? group.first!
            lines.append("  \(timeFmt.string(from: header.date)) – \(header.category): \(header.title) \(header.value)")
            if let headerNode = preferredHeader(from: roots) {
                appendHierarchyLines(from: headerNode, into: &lines, indentLevel: 2, skipCurrentEntry: true)
                for sibling in roots where sibling.entry.id != headerNode.entry.id {
                    appendHierarchyLines(from: sibling, into: &lines, indentLevel: 2, skipCurrentEntry: false)
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    // Multi-day log history for AI report trend analysis
    static func formattedLogHistory(daysBack: Int = 2) -> String {
        let cal = Calendar.current
        let datefmt = DateFormatter()
        datefmt.dateFormat = "MMM d"
        var lines: [String] = []
        for i in 0..<daysBack {
            guard let date = cal.date(byAdding: .day, value: -i, to: Date()) else { continue }
            let entries = CustomHealthStore.shared.entries
                .filter { cal.isDate($0.date, inSameDayAs: date) }
            guard !entries.isEmpty else { continue }
            let day = i == 0 ? "Today" : datefmt.string(from: date)
            let summary = entries.map { "\($0.title) \($0.value)" }.joined(separator: ", ")
            lines.append("\(day): \(summary)")
        }
        return lines.isEmpty ? "No recent log history." : lines.joined(separator: "\n")
    }

    func cleanup() {
        guard let files = try? fm.contentsOfDirectory(at: docsURL, includingPropertiesForKeys: nil) else { return }
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        for file in files where file.lastPathComponent.hasPrefix("health_chat_") {
            if let attrs = try? fm.attributesOfItem(atPath: file.path),
               let mod = attrs[.modificationDate] as? Date, mod < cutoff {
                try? fm.removeItem(at: file)
            }
        }
    }
}

private struct DailyLogHierarchyNode {
    let entry: CustomHealthEntry
    var children: [DailyLogHierarchyNode]
}

private func groupedEntries(_ entries: [CustomHealthEntry]) -> [[CustomHealthEntry]] {
    var grouped: [String: [CustomHealthEntry]] = [:]
    var order: [String] = []

    for entry in entries {
        let key = entry.groupID?.uuidString ?? entry.id.uuidString
        if grouped[key] == nil { order.append(key) }
        grouped[key, default: []].append(entry)
    }

    return order.compactMap { key in
        grouped[key]?.sorted {
            if $0.date == $1.date { return $0.id.uuidString < $1.id.uuidString }
            return $0.date < $1.date
        }
    }
}

private func hierarchyRoots(for entries: [CustomHealthEntry]) -> [DailyLogHierarchyNode] {
    let titleIndex = Dictionary(grouping: entries, by: { normalizedDailyLogText($0.title) })
    let childGroups = Dictionary(grouping: entries.filter { entry in
        guard let parentTitle = entry.parentTitle else { return false }
        return titleIndex[normalizedDailyLogText(parentTitle)] != nil
    }, by: { normalizedDailyLogText($0.parentTitle ?? "") })

    func buildNode(_ entry: CustomHealthEntry, visited: inout Set<UUID>) -> DailyLogHierarchyNode {
        guard !visited.contains(entry.id) else {
            return DailyLogHierarchyNode(entry: entry, children: [])
        }
        visited.insert(entry.id)
        let children = (childGroups[normalizedDailyLogText(entry.title)] ?? []).map {
            buildNode($0, visited: &visited)
        }
        return DailyLogHierarchyNode(entry: entry, children: children)
    }

    let roots = entries.filter { entry in
        guard let parentTitle = entry.parentTitle else { return true }
        return titleIndex[normalizedDailyLogText(parentTitle)] == nil
    }

    var visited = Set<UUID>()
    return roots.map { buildNode($0, visited: &visited) }
}

private func preferredHeader(from roots: [DailyLogHierarchyNode]) -> DailyLogHierarchyNode? {
    roots.first {
        let type = normalizedDailyNodeType($0.entry)
        return type == "meal" || type == "product" || type == "event" || type == "food_item"
    } ?? roots.first
}

private func appendHierarchyLines(
    from node: DailyLogHierarchyNode,
    into lines: inout [String],
    indentLevel: Int,
    skipCurrentEntry: Bool
) {
    if !skipCurrentEntry {
        let indentation = String(repeating: "  ", count: indentLevel)
        var line = "\(indentation)\(node.entry.category): \(node.entry.title) \(node.entry.value)"
        if let notes = node.entry.notes, !notes.isEmpty { line += " (\(notes))" }
        lines.append(line)
    }

    for child in node.children {
        appendHierarchyLines(from: child, into: &lines, indentLevel: indentLevel + 1, skipCurrentEntry: false)
    }
}

private func normalizedDailyNodeType(_ entry: CustomHealthEntry) -> String {
    if let explicit = entry.nodeType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
       !explicit.isEmpty {
        return explicit
    }

    let title = normalizedDailyLogText(entry.title)
    if dailyFoodNutritionKeys.contains(title) {
        return "nutrition"
    }
    if entry.parentTitle != nil {
        return "food_item"
    }
    if dailyMealLabels.contains(title) {
        return "meal"
    }
    return "food_item"
}

private let dailyMealLabels: Set<String> = [
    "meal", "breakfast", "lunch", "dinner", "snack", "早餐", "午餐", "晚餐", "加餐", "餐食"
]

private let dailyFoodNutritionKeys: Set<String> = [
    "calories", "energy", "dietary energy", "热量", "卡路里", "能量",
    "protein", "dietary protein", "蛋白质", "蛋白",
    "carbs", "carbohydrates", "carbohydrate", "碳水", "碳水化合物",
    "fat", "total fat", "脂肪", "总脂肪",
    "fiber", "fibre", "膳食纤维", "纤维",
    "sugar", "total sugar", "糖",
    "saturated fat", "sat fat", "饱和脂肪",
    "sodium", "钠",
    "cholesterol", "胆固醇",
    "vitamin c", "维生素c", "维生素 c",
    "vitamin a", "维生素a", "维生素 a",
    "vitamin d", "vitamin d3", "维生素d", "维生素 d",
    "vitamin b6", "维生素b6", "维生素 b6",
    "vitamin b12", "维生素b12", "维生素 b12",
    "potassium", "钾",
    "calcium", "钙",
    "iron", "铁",
    "magnesium", "镁",
    "water", "饮水", "饮水量", "水"
]

private func normalizedDailyLogText(_ text: String) -> String {
    text.lowercased()
        .components(separatedBy: CharacterSet.alphanumerics.inverted)
        .filter { !$0.isEmpty }
        .joined(separator: " ")
}
