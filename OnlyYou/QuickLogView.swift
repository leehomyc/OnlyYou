import SwiftUI

// MARK: - Template Model

private struct QuickTemplate: Identifiable {
    let id = UUID()
    let icon: String
    let title: String
    let defaultValue: String
    let category: String
    let normalRange: String?
}

private struct TemplateGroup {
    let name: String
    let icon: String
    let color: Color
    let templates: [QuickTemplate]
}

private let templateGroups: [TemplateGroup] = [
    TemplateGroup(name: "Water", icon: "drop.fill", color: Color(red: 0.10, green: 0.45, blue: 0.80), templates: [
        QuickTemplate(icon: "drop.fill",           title: "Glass of Water",  defaultValue: "250 mL",               category: "Water",       normalRange: "2,000–3,000 mL/day"),
        QuickTemplate(icon: "drop.fill",           title: "Water Bottle",    defaultValue: "500 mL",               category: "Water",       normalRange: "2,000–3,000 mL/day"),
        QuickTemplate(icon: "drop.fill",           title: "Large Water",     defaultValue: "750 mL",               category: "Water",       normalRange: "2,000–3,000 mL/day"),
        QuickTemplate(icon: "cup.and.saucer.fill", title: "Coffee",          defaultValue: "1 cup (240 mL)",       category: "Water",       normalRange: nil),
        QuickTemplate(icon: "leaf",                title: "Tea",             defaultValue: "1 cup (240 mL)",       category: "Water",       normalRange: nil),
    ]),
    TemplateGroup(name: "Food", icon: "fork.knife", color: Color(red: 0.22, green: 0.60, blue: 0.25), templates: [
        QuickTemplate(icon: "apple.logo",          title: "Apple",           defaultValue: "1 medium (95 kcal)",   category: "Food",        normalRange: nil),
        QuickTemplate(icon: "leaf.fill",           title: "Banana",          defaultValue: "1 medium (105 kcal)", category: "Food",        normalRange: nil),
        QuickTemplate(icon: "fork.knife",          title: "Salad",           defaultValue: "1 serving",            category: "Food",        normalRange: nil),
        QuickTemplate(icon: "p.circle.fill",       title: "Protein Shake",   defaultValue: "1 serving (25g protein)", category: "Food",   normalRange: nil),
        QuickTemplate(icon: "circle.grid.2x2.fill", title: "Snack",          defaultValue: "1 serving",            category: "Food",        normalRange: nil),
        QuickTemplate(icon: "photo",               title: "Meal",            defaultValue: "1 serving",            category: "Food",        normalRange: nil),
    ]),
    TemplateGroup(name: "Exercise", icon: "figure.run", color: Color(red: 0.10, green: 0.55, blue: 0.48), templates: [
        QuickTemplate(icon: "figure.walk",         title: "Walk",            defaultValue: "30 min",               category: "Exercise",    normalRange: "≥30 min/day"),
        QuickTemplate(icon: "figure.run",          title: "Run",             defaultValue: "30 min",               category: "Exercise",    normalRange: "≥30 min/day"),
        QuickTemplate(icon: "figure.pool.swim",    title: "Swim",            defaultValue: "30 min",               category: "Exercise",    normalRange: nil),
        QuickTemplate(icon: "figure.tennis",       title: "Tennis",          defaultValue: "1 hr",                 category: "Exercise",    normalRange: nil),
        QuickTemplate(icon: "dumbbell.fill",       title: "Gym",             defaultValue: "1 hr",                 category: "Exercise",    normalRange: nil),
        QuickTemplate(icon: "bicycle",             title: "Cycling",         defaultValue: "30 min",               category: "Exercise",    normalRange: nil),
        QuickTemplate(icon: "figure.yoga",         title: "Yoga",            defaultValue: "30 min",               category: "Exercise",    normalRange: nil),
        QuickTemplate(icon: "figure.hiking",       title: "Hiking",          defaultValue: "1 hr",                 category: "Exercise",    normalRange: nil),
    ]),
    TemplateGroup(name: "Supplements", icon: "pills.fill", color: Color(red: 0.14, green: 0.52, blue: 0.78), templates: [
        QuickTemplate(icon: "pills.fill",          title: "Vitamin D3",      defaultValue: "2000 IU",              category: "Supplements", normalRange: "600–4,000 IU/day"),
        QuickTemplate(icon: "pills.fill",          title: "Vitamin C",       defaultValue: "500 mg",               category: "Supplements", normalRange: "65–2,000 mg/day"),
        QuickTemplate(icon: "pills.fill",          title: "Magnesium",       defaultValue: "400 mg",               category: "Supplements", normalRange: "310–420 mg/day"),
        QuickTemplate(icon: "pills.fill",          title: "Omega-3",         defaultValue: "1000 mg",              category: "Supplements", normalRange: "250–2,000 mg/day"),
        QuickTemplate(icon: "pills.fill",          title: "Vitamin B12",     defaultValue: "1000 mcg",             category: "Supplements", normalRange: "2.4–1,000 mcg/day"),
        QuickTemplate(icon: "pills.fill",          title: "Zinc",            defaultValue: "25 mg",                category: "Supplements", normalRange: "8–40 mg/day"),
    ]),
]

// MARK: - ViewModel

@MainActor
final class QuickLogViewModel: ObservableObject {
    @Published var manualCategory = "Supplements"
    @Published var manualTitle = ""
    @Published var manualValue = ""
    @Published var toastMessage: String? = nil

    let categories = ["Supplements", "Water", "Food", "Exercise", "Wellness", "Injections", "Medications", "Lab Results", "Other"]

    fileprivate func logTemplate(_ template: QuickTemplate, onLogged: @escaping () -> Void) {
        save(category: template.category, title: template.title,
             value: template.defaultValue, normalRange: template.normalRange)
        showToast("Logged \(template.title)")
        onLogged()
    }

    func logManual(onLogged: @escaping () -> Void) {
        let t = manualTitle.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        let v = manualValue.trimmingCharacters(in: .whitespaces)
        save(category: manualCategory, title: t,
             value: v.isEmpty ? "Logged" : v, normalRange: nil)
        manualTitle = ""
        manualValue = ""
        showToast("Logged \(t)")
        onLogged()
    }

    private func save(category: String, title: String, value: String, normalRange: String?) {
        CustomHealthStore.shared.add(CustomHealthEntry(
            category: category, title: title, value: value,
            notes: nil, normalRange: normalRange))
    }

    private func showToast(_ message: String) {
        toastMessage = message
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if toastMessage == message { toastMessage = nil }
        }
    }
}

// MARK: - View

struct QuickLogView: View {
    @EnvironmentObject private var dashboardVM: HealthDashboardViewModel
    @StateObject private var vm = QuickLogViewModel()
    @FocusState private var titleFocused: Bool
    @FocusState private var valueFocused: Bool

    @AppStorage("appTheme") private var themeName: String = "teal"
    private var teal: Color { AppTheme(rawValue: themeName)?.color ?? AppTheme.teal.color }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                backgroundGradient.ignoresSafeArea()
                    .onTapGesture { titleFocused = false; valueFocused = false }

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        headerCard

                        ForEach(templateGroups, id: \.name) { group in
                            quickGroupCard(group)
                        }

                        manualEntryCard

                        Color.clear.frame(height: 20)
                    }
                    .padding(16)
                }
                .scrollDismissesKeyboard(.interactively)

                // Toast overlay
                if let msg = vm.toastMessage {
                    toastView(msg)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .padding(.bottom, 28)
                        .zIndex(10)
                }
            }
            .navigationTitle("Quick Log")
            .navigationBarTitleDisplayMode(.inline)
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: vm.toastMessage)
        }
    }

    // MARK: - Header

    private var headerCard: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: 46, height: 46)
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Quick Log")
                    .font(.headline).foregroundStyle(.white)
                Text("Tap to instantly record food, water, exercise & more")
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

    // MARK: - Quick Group Card

    private func quickGroupCard(_ group: TemplateGroup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: group.icon)
                    .font(.system(size: 13, weight: .semibold))
                Text(group.name)
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(group.color)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Divider().padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(group.templates) { template in
                        quickButton(template, color: group.color)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.white.opacity(0.82))
                .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.white.opacity(0.65), lineWidth: 1))
                .shadow(color: .black.opacity(0.04), radius: 10, x: 0, y: 5)
        )
    }

    private func quickButton(_ template: QuickTemplate, color: Color) -> some View {
        Button {
            vm.logTemplate(template) { dashboardVM.refresh() }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(color.opacity(0.11))
                        .frame(width: 54, height: 54)
                    Image(systemName: template.icon)
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(color)
                }
                Text(template.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(red: 0.08, green: 0.12, blue: 0.16))
                    .lineLimit(1)
                Text(template.defaultValue)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(width: 78)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Manual Entry

    private var manualEntryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 13, weight: .semibold))
                Text("Manual Entry")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(teal)

            Divider()

            HStack {
                Text("Category")
                    .font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: $vm.manualCategory) {
                    ForEach(vm.categories, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .tint(teal)
            }

            Divider()

            HStack(spacing: 12) {
                Text("Item")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(width: 56, alignment: .leading)
                TextField("e.g. Green Tea, Creatine, Botox…", text: $vm.manualTitle)
                    .font(.subheadline)
                    .focused($titleFocused)
            }

            Divider()

            HStack(spacing: 12) {
                Text("Amount")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(width: 56, alignment: .leading)
                TextField("e.g. 500 mg, 30 min, 1 serving", text: $vm.manualValue)
                    .font(.subheadline)
                    .focused($valueFocused)
            }

            Divider()

            Button {
                titleFocused = false
                valueFocused = false
                vm.logManual { dashboardVM.refresh() }
            } label: {
                Label("Log Entry", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(vm.manualTitle.trimmingCharacters(in: .whitespaces).isEmpty
                                  ? Color.gray.opacity(0.28) : teal)
                    )
            }
            .disabled(vm.manualTitle.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.white.opacity(0.82))
                .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.white.opacity(0.65), lineWidth: 1))
                .shadow(color: .black.opacity(0.04), radius: 10, x: 0, y: 5)
        )
    }

    // MARK: - Toast

    private func toastView(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(teal)
            Text(message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color(red: 0.08, green: 0.12, blue: 0.16))
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 13)
        .background(
            Capsule()
                .fill(Color.white.opacity(0.97))
                .shadow(color: .black.opacity(0.13), radius: 16, x: 0, y: 8)
        )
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
