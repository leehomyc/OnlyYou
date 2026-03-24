import SwiftUI

struct TodayView: View {
    @EnvironmentObject private var dashboardVM: HealthDashboardViewModel
    @ObservedObject private var store = CustomHealthStore.shared

    @State private var editingEntry: CustomHealthEntry? = nil
    @State private var editTitle = ""
    @State private var editValue = ""
    @State private var entryToDelete: CustomHealthEntry? = nil

    private let teal = Color(red: 0.11, green: 0.45, blue: 0.42)

    private var todayEntries: [CustomHealthEntry] {
        let cal = Calendar.current
        return store.entries
            .filter { cal.isDateInToday($0.date) && $0.category.lowercased() != "lab results" }
            .sorted { $0.date < $1.date }
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ZStack {
                backgroundGradient.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        headerCard
                        healthHighlightsCard
                        timelineSection
                    }
                    .padding(16)
                    .padding(.bottom, 28)
                }
            }
            .navigationTitle("Today")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $editingEntry) { entry in
                editSheet(entry)
            }
            .alert(
                "Delete \"\(entryToDelete?.title ?? "")\"?",
                isPresented: Binding(
                    get: { entryToDelete != nil },
                    set: { if !$0 { entryToDelete = nil } }
                )
            ) {
                Button("Delete", role: .destructive) {
                    if let id = entryToDelete?.id {
                        CustomHealthStore.shared.remove(id: id)
                        dashboardVM.refresh()
                    }
                    entryToDelete = nil
                }
                Button("Cancel", role: .cancel) { entryToDelete = nil }
            } message: {
                Text("This entry will be removed from Today and from dashboard history.")
            }
        }
    }

    // MARK: - Header

    private var headerCard: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: 46, height: 46)
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(Date.now, format: .dateTime.weekday(.wide).month(.wide).day())
                    .font(.headline).foregroundStyle(.white)
                Text("Your complete activity log for today")
                    .font(.caption).foregroundStyle(.white.opacity(0.78))
            }
            Spacer()
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(
                    colors: [teal, Color(red: 0.08, green: 0.27, blue: 0.37)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
        )
    }

    // MARK: - Health Highlights

    private struct Highlight: Identifiable {
        let id = UUID()
        let icon: String
        let title: String
        let value: String
        let color: Color
    }

    private var highlights: [Highlight] {
        var result: [Highlight] = []
        for section in dashboardVM.sections {
            for metric in section.metrics {
                guard metric.value != "No data", metric.value != "—", !metric.value.isEmpty else { continue }
                switch metric.id {
                case "steps":       result.append(Highlight(icon: "figure.walk",         title: "Steps",      value: metric.value, color: Color(red: 0.10, green: 0.55, blue: 0.48)))
                case "active-e":    result.append(Highlight(icon: "flame.fill",           title: "Active",     value: metric.value, color: Color(red: 0.85, green: 0.36, blue: 0.16)))
                case "exercise":    result.append(Highlight(icon: "figure.run",           title: "Exercise",   value: metric.value, color: Color(red: 0.10, green: 0.55, blue: 0.48)))
                case "sleep-total": result.append(Highlight(icon: "bed.double.fill",      title: "Sleep",      value: metric.value, color: Color(red: 0.24, green: 0.33, blue: 0.72)))
                case "rhr":         result.append(Highlight(icon: "heart.fill",           title: "Resting HR", value: metric.value, color: Color(red: 0.85, green: 0.20, blue: 0.30)))
                case "hrv":         result.append(Highlight(icon: "waveform.path.ecg",    title: "HRV",        value: metric.value, color: Color(red: 0.85, green: 0.20, blue: 0.30)))
                case "water":       result.append(Highlight(icon: "drop.fill",            title: "Water",      value: metric.value, color: Color(red: 0.10, green: 0.45, blue: 0.80)))
                case "diet-e":      result.append(Highlight(icon: "flame",                title: "Calories",   value: metric.value, color: Color(red: 0.22, green: 0.60, blue: 0.25)))
                case "spo2":        result.append(Highlight(icon: "drop.fill",            title: "SpO₂",       value: metric.value, color: Color(red: 0.10, green: 0.45, blue: 0.80)))
                default: break
                }
            }
        }
        return Array(result.prefix(6))
    }

    private var healthHighlightsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 13, weight: .semibold))
                Text("Health Highlights")
                    .font(.subheadline.weight(.semibold))
                Text("· from Apple Health")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .foregroundStyle(teal)

            if highlights.isEmpty {
                Text("Loading health data…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                let cols = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]
                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(highlights) { h in
                        VStack(spacing: 5) {
                            Image(systemName: h.icon)
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(h.color)
                            Text(h.value)
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .foregroundStyle(Color(red: 0.08, green: 0.12, blue: 0.16))
                                .minimumScaleFactor(0.65)
                                .lineLimit(1)
                            Text(h.title)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(.vertical, 9)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(h.color.opacity(0.07))
                        )
                    }
                }
            }
        }
        .padding(16)
        .background(cardBG)
    }

    // MARK: - Timeline

    private var timelineSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Section header
            HStack(spacing: 7) {
                Image(systemName: "clock.fill")
                    .font(.system(size: 13, weight: .semibold))
                Text("Today's Log")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if !todayEntries.isEmpty {
                    Text("\(todayEntries.count) \(todayEntries.count == 1 ? "entry" : "entries")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(teal)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            if todayEntries.isEmpty {
                emptyTimelineContent
            } else {
                Divider().padding(.horizontal, 16)
                ForEach(Array(todayEntries.enumerated()), id: \.element.id) { idx, entry in
                    timelineRow(entry, isLast: idx == todayEntries.count - 1)
                }
            }
        }
        .background(cardBG)
    }

    private var emptyTimelineContent: some View {
        VStack(spacing: 8) {
            Image(systemName: "tray")
                .font(.system(size: 30))
                .foregroundStyle(.tertiary)
            Text("Nothing logged yet today")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text("Type what you ate or did in the Scan & Log tab, or scan a photo")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 20)
    }

    private func timelineRow(_ entry: CustomHealthEntry, isLast: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {

            // Time label
            Text(entry.date.formatted(.dateTime.hour().minute()))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 46, alignment: .trailing)
                .padding(.top, 13)

            // Spine: dot + connecting line
            VStack(spacing: 0) {
                Spacer().frame(height: 16)
                Circle()
                    .fill(categoryColor(entry.category))
                    .frame(width: 9, height: 9)
                if !isLast {
                    Rectangle()
                        .fill(Color.gray.opacity(0.18))
                        .frame(width: 1.5)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 24)

            // Row content
            HStack(spacing: 10) {
                // Category icon
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(categoryColor(entry.category).opacity(0.10))
                        .frame(width: 36, height: 36)
                    Image(systemName: categoryIcon(entry.category))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(categoryColor(entry.category))
                }

                // Text
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color(red: 0.08, green: 0.12, blue: 0.16))
                    HStack(spacing: 5) {
                        Text(entry.value)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("·")
                            .font(.caption)
                            .foregroundStyle(.quaternary)
                        Text(entry.category)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }

                Spacer()

                // Action buttons
                HStack(spacing: 4) {
                    Button {
                        editTitle = entry.title
                        editValue = entry.value
                        editingEntry = entry
                    } label: {
                        Image(systemName: "pencil.circle")
                            .font(.system(size: 19))
                            .foregroundStyle(.quaternary)
                    }

                    Button {
                        entryToDelete = entry
                    } label: {
                        Image(systemName: "trash.circle")
                            .font(.system(size: 19))
                            .foregroundStyle(.quaternary)
                    }
                }
                .padding(.trailing, 4)
            }
            .padding(.vertical, 10)
            .padding(.trailing, 14)
        }
        .padding(.leading, 10)
        .frame(minHeight: 54)
    }

    // MARK: - Edit Sheet

    private func editSheet(_ entry: CustomHealthEntry) -> some View {
        NavigationStack {
            Form {
                Section("Item Name") {
                    TextField("Name", text: $editTitle)
                }
                Section("Amount / Value") {
                    TextField("e.g. 500 mg, 45 min, 2 servings", text: $editValue)
                }
            }
            .navigationTitle("Edit Entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { editingEntry = nil }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        let newTitle = editTitle.trimmingCharacters(in: .whitespaces)
                        let newValue = editValue.trimmingCharacters(in: .whitespaces)
                        guard !newTitle.isEmpty else { editingEntry = nil; return }
                        var updated = entry
                        updated.title = newTitle
                        updated.value = newValue.isEmpty ? entry.value : newValue
                        CustomHealthStore.shared.update(updated)
                        dashboardVM.refresh()
                        editingEntry = nil
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(teal)
                }
            }
        }
        .presentationDetents([.height(260)])
    }

    // MARK: - Helpers

    private func categoryColor(_ cat: String) -> Color {
        switch cat.lowercased() {
        case "water":                    return Color(red: 0.10, green: 0.45, blue: 0.80)
        case "food":                     return Color(red: 0.22, green: 0.60, blue: 0.25)
        case "exercise":                 return Color(red: 0.10, green: 0.55, blue: 0.48)
        case "supplements":              return Color(red: 0.14, green: 0.52, blue: 0.78)
        case "wellness":                 return Color(red: 0.10, green: 0.62, blue: 0.55)
        case "injections":               return Color(red: 0.78, green: 0.38, blue: 0.10)
        case "lab results":              return Color(red: 0.65, green: 0.18, blue: 0.22)
        case "medications", "medication": return Color(red: 0.55, green: 0.25, blue: 0.60)
        case "skincare":                 return Color(red: 0.88, green: 0.38, blue: 0.55)
        case "recovery":                 return Color(red: 0.24, green: 0.33, blue: 0.72)
        default:                         return Color(red: 0.55, green: 0.28, blue: 0.78)
        }
    }

    private func categoryIcon(_ cat: String) -> String {
        let lower = cat.lowercased()
        switch lower {
        case "water":                    return "drop.fill"
        case "food":                     return "fork.knife"
        case "exercise":                 return "figure.run"
        case "supplements":              return "pills.fill"
        case "wellness":                 return "cross.fill"
        case "injections":               return "syringe.fill"
        case "lab results":              return "cross.case.fill"
        case "medications", "medication": return "pill.fill"
        case "skincare":                 return "sparkles"
        case "recovery":                 return "bed.double.fill"
        default:
            if lower.contains("vitamin") || lower.contains("supplement") { return "pills.fill" }
            if lower.contains("inject") { return "syringe.fill" }
            if lower.contains("water") { return "drop.fill" }
            if lower.contains("lab") || lower.contains("blood") { return "cross.case.fill" }
            return "heart.circle.fill"
        }
    }

    private var cardBG: some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(Color.white.opacity(0.82))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.white.opacity(0.65), lineWidth: 1))
            .shadow(color: .black.opacity(0.04), radius: 10, x: 0, y: 5)
    }

    private var backgroundGradient: LinearGradient {
        LinearGradient(
            colors: [Color(red: 0.97, green: 0.98, blue: 1.00),
                     Color(red: 0.90, green: 0.95, blue: 0.93),
                     Color(red: 0.98, green: 0.93, blue: 0.91)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }
}
