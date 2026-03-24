import SwiftUI
import UIKit

struct PhotoAnalysisView: View {
    let sessionID: Int

    @EnvironmentObject private var dashboardVM: HealthDashboardViewModel
    @EnvironmentObject private var profileStore: UserProfileStore
    @StateObject private var vm = PhotoAnalysisViewModel()

    @State private var showCamera = false
    @State private var showLibrary = false
    @State private var showTodayLog = false
    @State private var showQuickLog = false
    @FocusState private var inputFocused: Bool

    @AppStorage("appTheme")    private var themeName: String = "teal"
    @AppStorage("appLanguage") private var language:  String = "en"
    @Environment(\.colorScheme) private var colorScheme
    private var teal: Color { AppTheme(rawValue: themeName)?.color ?? AppTheme.teal.color }
    private var isZh: Bool { language == "zh" }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ZStack {
                backgroundGradient.ignoresSafeArea()
                messagesView
                    .safeAreaInset(edge: .bottom) {
                        VStack(spacing: 0) {
                            pendingImageStrip
                            inputBar
                        }
                    }
            }
            .navigationTitle(isZh ? "健康助手" : "Health Chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if inputFocused {
                        Button("Done") { inputFocused = false }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(teal)
                    } else {
                        Button {
                            showQuickLog = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "bolt.fill")
                                Text(isZh ? "快捷记录" : "Quick Log")
                                    .font(.caption.weight(.medium))
                            }
                            .foregroundStyle(teal)
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showTodayLog = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "list.bullet.clipboard")
                            Text(isZh ? "今日记录" : "Today's Log")
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(teal)
                    }
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                ImagePickerView(sourceType: .camera) { image in
                    showCamera = false
                    vm.pendingImage = image
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showLibrary) {
                ImagePickerView(sourceType: .photoLibrary) { image in
                    showLibrary = false
                    vm.pendingImage = image
                }
            }
            .sheet(isPresented: $showTodayLog) {
                TodayLogSheet()
                    .environmentObject(dashboardVM)
            }
            .sheet(isPresented: $showQuickLog) {
                QuickLogSheet(
                    isZh: isZh,
                    teal: teal,
                    onLog: { suggestion, count in
                        vm.logQuickSuggestion(suggestion, count: count) {
                            dashboardVM.refresh()
                        }
                    }
                )
            }
            .task(id: sessionID) {
                await vm.startSession(
                    sections: dashboardVM.sections,
                    profile: profileStore.profile,
                    languageCode: language
                )
            }
        }
    }

    // MARK: - Messages

    private var messagesView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    // Date header
                    Text(Date.now, format: .dateTime.weekday(.wide).month(.wide).day()
                        .locale(Locale(identifier: isZh ? "zh_CN" : "en_US")))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.top, 12)
                        .padding(.bottom, 4)

                    ForEach(vm.messages) { msg in
                        if msg.role == .user {
                            userBubble(msg)
                        } else {
                            assistantBubble(msg)
                        }
                    }

                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: vm.messages.count) { _ in scrollToBottom(proxy) }
            .onChange(of: vm.isLoading) { _ in scrollToBottom(proxy) }
            .onChange(of: inputFocused) { focused in if focused { scrollToBottom(proxy) } }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom") }
        }
    }

    // MARK: - User Bubble

    @ViewBuilder
    private func userBubble(_ msg: ChatMessage) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            Spacer(minLength: 48)
            VStack(alignment: .trailing, spacing: 6) {
                if let img = msg.image {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: 220, maxHeight: 160)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                if !msg.text.isEmpty {
                    Text(msg.text)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(teal)
                        )
                        .textSelection(.enabled)
                }
            }

            UserChatAvatarView(size: 30, emoji: profileStore.profile.avatarEmoji)
        }
    }

    // MARK: - Assistant Bubble

    @ViewBuilder
    private func assistantBubble(_ msg: ChatMessage) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            AssistantChatAvatarView(size: 30)

            VStack(alignment: .leading, spacing: 8) {
                if msg.isTyping {
                    typingIndicator
                } else {
                    RichTextView(text: msg.text,
                                 font: .subheadline,
                                 color: Color.primary)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color(.secondarySystemBackground))
                            .shadow(color: .black.opacity(0.05), radius: 6, x: 0, y: 3)
                    )

                    // Suggestion chips
                    if !msg.suggestions.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(msg.suggestions, id: \.self) { suggestion in
                                Button {
                                    vm.send(text: suggestion, image: nil,
                                            sections: dashboardVM.sections,
                                            profile: profileStore.profile,
                                            onDashboardAction: { dashboardVM.refresh() },
                                            onContextSave: replacePersonalContext)
                                } label: {
                                    HStack(spacing: 6) {
                                        Text(suggestion)
                                            .font(.caption.weight(.medium))
                                            .multilineTextAlignment(.leading)
                                        Spacer()
                                        Image(systemName: "arrow.up.circle.fill")
                                            .font(.caption)
                                    }
                                    .foregroundStyle(teal)
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(teal.opacity(0.07))
                                            .overlay(RoundedRectangle(cornerRadius: 12)
                                                .stroke(teal.opacity(0.2), lineWidth: 1))
                                    )
                                }
                            }
                        }
                    }
                }
            }

            Spacer(minLength: 48)
        }
    }

    private var typingIndicator: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(Color.secondary.opacity(0.45))
                    .frame(width: 7, height: 7)
                    .animation(.easeInOut(duration: 0.55).repeatForever().delay(Double(i) * 0.18),
                               value: vm.isLoading)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemBackground))
                .shadow(color: .black.opacity(0.05), radius: 6, x: 0, y: 3)
        )
    }

    // MARK: - Pending Image Strip

    @ViewBuilder
    private var pendingImageStrip: some View {
        if let img = vm.pendingImage {
            HStack(spacing: 12) {
                Image(uiImage: img)
                    .resizable().scaledToFill()
                    .frame(width: 54, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                Text(isZh ? "照片待发送" : "Photo ready to send")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                Spacer()

                Button { vm.clearPendingImage() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(Color.gray.opacity(0.5))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.ultraThinMaterial)
        }
    }

    // MARK: - Input Bar

    private var inputBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                // Photo attachment button
                Menu {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button {
                            showCamera = true
                        } label: {
                            Label(isZh ? "拍照" : "Take Photo", systemImage: "camera")
                        }
                    }

                    Button {
                        showLibrary = true
                    } label: {
                        Label(isZh ? "从相册选择" : "Choose from Library", systemImage: "photo.on.rectangle")
                    }
                } label: {
                    Image(systemName: vm.pendingImage != nil ? "photo.fill" : "photo.on.rectangle")
                        .font(.system(size: 22))
                        .foregroundStyle(vm.pendingImage != nil ? teal : Color.gray.opacity(0.5))
                }

                // Text input
                TextField(isZh ? "记录或询问任何事…" : "Ask or log anything…", text: $vm.chatInput, axis: .vertical)
                    .font(.subheadline)
                    .lineLimit(1...4)
                    .focused($inputFocused)
                    .submitLabel(.send)
                    .onSubmit { sendMessage() }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(Color(.secondarySystemBackground))
                            .overlay(RoundedRectangle(cornerRadius: 22)
                                .stroke(Color.gray.opacity(0.18), lineWidth: 1))
                    )

                // Send button
                Button { sendMessage() } label: {
                    Image(systemName: vm.isLoading ? "ellipsis.circle.fill" : "arrow.up.circle.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(canSend ? teal : Color.gray.opacity(0.3))
                }
                .disabled(!canSend)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.ultraThinMaterial)
        }
    }

    private var canSend: Bool {
        !vm.isLoading && (!vm.chatInput.trimmingCharacters(in: .whitespaces).isEmpty || vm.pendingImage != nil)
    }

    private func sendMessage() {
        guard canSend else { return }
        vm.send(text: vm.chatInput,
                image: vm.pendingImage,
                sections: dashboardVM.sections,
                profile: profileStore.profile,
                onDashboardAction: { dashboardVM.refresh() },
                onContextSave: replacePersonalContext)
    }

    private func replacePersonalContext(_ text: String) -> Bool {
        let cleanedNew = canonicalPersonalContext(text)
        guard !cleanedNew.isEmpty else { return false }

        let cleanedExisting = canonicalPersonalContext(profileStore.profile.userContext)
        guard cleanedNew != cleanedExisting else { return false }

        profileStore.profile.userContext = cleanedNew
        return true
    }

    private func canonicalPersonalContext(_ text: String) -> String {
        var seen = Set<String>()
        let lines = text
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .filter { line in
                let key = normalizeContextLine(line)
                guard !key.isEmpty, !seen.contains(key) else { return false }
                seen.insert(key)
                return true
            }

        return lines.joined(separator: "\n")
    }

    private func normalizeContextLine(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    // MARK: - Background

    private var backgroundGradient: LinearGradient {
        colorScheme == .dark
        ? LinearGradient(
            colors: [Color(red: 0.07, green: 0.08, blue: 0.10),
                     Color(red: 0.09, green: 0.10, blue: 0.13),
                     Color(red: 0.08, green: 0.09, blue: 0.11)],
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

// MARK: - Today's Log Sheet

private struct TodayLogSheet: View {
    @ObservedObject private var store = CustomHealthStore.shared
    @ObservedObject private var quickLogStore = QuickLogStore.shared
    @EnvironmentObject private var dashboardVM: HealthDashboardViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var expandedGroups: Set<String> = []
    @State private var showAddForm   = false
    @State private var editingEntry:  CustomHealthEntry? = nil
    @State private var addingToGroup: LogGroup? = nil

    @AppStorage("appTheme") private var themeName: String = "teal"
    private var teal: Color { AppTheme(rawValue: themeName)?.color ?? AppTheme.teal.color }

    private func allEntries(for group: LogGroup) -> [CustomHealthEntry] {
        let ids = Set(group.allEntryIDs)
        return store.entries.filter { ids.contains($0.id) }
    }

    private func addGroupToQuickLog(_ group: LogGroup) {
        let entries = allEntries(for: group)
        let emoji = QuickLogStore.emojiFor(category: group.headerEntry.category, title: group.header)
        let summary = QuickLogStore.nutritionSummary(from: entries)
        quickLogStore.add(title: group.header, emoji: emoji, nutritionSummary: summary, entries: entries)
    }

    private var logGroups: [LogGroup] {
        let cal = Calendar.current
        let today = store.entries
            .filter { cal.isDateInToday($0.date) && $0.category.lowercased() != "lab results" }
            .sorted { $0.date < $1.date }
        guard !today.isEmpty else { return [] }

        // Group by explicit groupID assigned at log time.
        // Entries with no groupID are each their own standalone row.
        var idMap:   [UUID: [CustomHealthEntry]] = [:]
        var idOrder: [UUID] = []
        var standalone: [CustomHealthEntry] = []

        for entry in today {
            if let gid = entry.groupID {
                if idMap[gid] == nil { idOrder.append(gid) }
                idMap[gid, default: []].append(entry)
            } else {
                standalone.append(entry)
            }
        }

        var all: [(Date, LogGroup)] = []
        for gid in idOrder {
            let entries = idMap[gid]!
            all.append((entries[0].date, LogGroup(entries)))
        }
        for entry in standalone {
            all.append((entry.date, LogGroup([entry])))
        }
        return all.sorted { $0.0 < $1.0 }.map(\.1).reversed()  // newest first
    }

    var body: some View {
        NavigationStack {
            Group {
                if logGroups.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: "tray").font(.system(size: 40)).foregroundStyle(.tertiary)
                        Text("Nothing logged today yet").font(.headline).foregroundStyle(.secondary)
                        Text("Tell the health chat what you ate, drank, or did — or tap + to add manually.")
                            .font(.caption).foregroundStyle(.tertiary).multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                        Button {
                            showAddForm = true
                        } label: {
                            Label("Add Entry", systemImage: "plus.circle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(teal)
                        }
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(logGroups) { group in
                            if group.hasChildren {
                                DisclosureGroup(
                                    isExpanded: Binding(
                                        get: { expandedGroups.contains(group.id) },
                                        set: { on in
                                            if on { expandedGroups.insert(group.id) }
                                            else  { expandedGroups.remove(group.id) }
                                        }
                                    )
                                ) {
                                    ForEach(group.children) { child in
                                        LogNodeView(
                                            node: child,
                                            expandedGroups: $expandedGroups,
                                            onEdit: { editingEntry = $0 },
                                            onDelete: { store.remove(id: $0.entry.id); $0.allEntryIDs.forEach { store.remove(id: $0) }; dashboardVM.refresh() }
                                        )
                                    }
                                    Button {
                                        addingToGroup = group
                                    } label: {
                                        Label("Add detail", systemImage: "plus")
                                            .font(.caption)
                                            .foregroundStyle(teal)
                                    }
                                    .listRowInsets(EdgeInsets(top: 4, leading: 36, bottom: 6, trailing: 16))
                                } label: {
                                    groupRow(group)
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) { deleteGroup(group) } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    let saved = quickLogStore.contains(title: group.header)
                                    Button {
                                        if !saved { addGroupToQuickLog(group) }
                                    } label: {
                                        Label(saved ? "Saved" : "Quick Log",
                                              systemImage: saved ? "checkmark" : "bolt.fill")
                                    }
                                    .tint(saved ? .green : teal)
                                    Button { editingEntry = group.headerEntry } label: {
                                        Label("Edit", systemImage: "pencil")
                                    }
                                    .tint(.blue)
                                }
                            } else {
                                groupRow(group)
                                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                        Button(role: .destructive) { deleteGroup(group) } label: {
                                            Label("Delete", systemImage: "trash")
                                        }
                                    }
                                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                        let saved = quickLogStore.contains(title: group.header)
                                        Button {
                                            if !saved { addGroupToQuickLog(group) }
                                        } label: {
                                            Label(saved ? "Saved" : "Quick Log",
                                                  systemImage: saved ? "checkmark" : "bolt.fill")
                                        }
                                        .tint(saved ? .green : teal)
                                        Button { editingEntry = group.headerEntry } label: {
                                            Label("Edit", systemImage: "pencil")
                                        }
                                        .tint(.blue)
                                    }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Today's Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showAddForm = true } label: {
                        Image(systemName: "plus")
                            .fontWeight(.semibold)
                    }
                    .foregroundStyle(teal)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.foregroundStyle(teal)
                }
            }
            .sheet(isPresented: $showAddForm) {
                EntryFormSheet(mode: .add) { entry in
                    store.add(entry)
                    dashboardVM.refresh()
                }
            }
            .sheet(item: $editingEntry) { entry in
                EntryFormSheet(mode: .edit(entry)) { updated in
                    store.update(updated)
                    dashboardVM.refresh()
                }
            }
            .sheet(item: $addingToGroup) { group in
                EntryFormSheet(mode: .addChild(
                    parentDate: group.time,
                    parentCategory: group.headerEntry.category,
                    parentTitle: group.headerEntry.title,
                    groupID: group.headerEntry.groupID
                )) { entry in
                    store.add(entry)
                    dashboardVM.refresh()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func deleteGroup(_ group: LogGroup) {
        group.allEntryIDs.forEach { store.remove(id: $0) }
        dashboardVM.refresh()
    }

    private func groupRow(_ group: LogGroup) -> some View {
        HStack(spacing: 10) {
            Image(systemName: group.icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(teal)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(group.header)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if !group.headerValue.isEmpty && group.headerValue.lowercased() != "1 serving" {
                        Text(group.headerValue)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if group.hasChildren {
                        Text(group.headerValue.lowercased() == "1 serving" ? "" : "· ")
                            .font(.caption2).foregroundStyle(.tertiary)
                        + Text("\(group.children.count) detail\(group.children.count == 1 ? "" : "s")")
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                }
            }
            Spacer()
            Text(group.time.formatted(.dateTime.hour().minute()))
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Recursive Log Node View

private struct LogNodeView: View {
    let node: LogTreeNode
    @Binding var expandedGroups: Set<String>
    let onEdit: (CustomHealthEntry) -> Void
    let onDelete: (LogTreeNode) -> Void
    
    var body: some View {
        if node.children.isEmpty {
            leafRow
        } else {
            DisclosureGroup(
                isExpanded: Binding(
                    get: { expandedGroups.contains(node.id) },
                    set: { on in
                        if on { expandedGroups.insert(node.id) }
                        else  { expandedGroups.remove(node.id) }
                    }
                )
            ) {
                ForEach(node.children) { child in
                    LogNodeView(
                        node: child,
                        expandedGroups: $expandedGroups,
                        onEdit: onEdit,
                        onDelete: onDelete
                    )
                }
            } label: {
                leafRow
            }
        }
    }
    
    private var leafRow: some View {
        HStack {
            Text(node.entry.title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(node.entry.value)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                onDelete(node)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button { onEdit(node.entry) } label: {
                Label("Edit", systemImage: "pencil")
            }
            .tint(.blue)
        }
    }
}

// MARK: - Log Group Model

private struct LogTreeNode: Identifiable {
    let id: String
    let entry: CustomHealthEntry
    var children: [LogTreeNode]
    
    var allEntryIDs: [UUID] {
        [entry.id] + children.flatMap(\.allEntryIDs)
    }
}

private struct LogGroup: Identifiable {
    let id: String
    let headerEntry: CustomHealthEntry
    let headerValue: String
    let icon: String
    let time: Date
    let children: [LogTreeNode]

    var hasChildren: Bool { !children.isEmpty }
    var header: String { headerEntry.title }
    var allEntryIDs: [UUID] { [headerEntry.id] + children.flatMap(\.allEntryIDs) }

    init(_ entries: [CustomHealthEntry]) {
        var childrenMap: [UUID: [UUID]] = [:]
        var titleToIDMap: [String: UUID] = [:]
        
        for e in entries {
            titleToIDMap[e.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] = e.id
        }
        
        var isChild: Set<UUID> = []
        for e in entries {
            if let pt = e.parentTitle?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               let parentID = titleToIDMap[pt] {
                childrenMap[parentID, default: []].append(e.id)
                isChild.insert(e.id)
            }
        }
        
        let entryDict = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        
        func buildNode(_ entry: CustomHealthEntry) -> LogTreeNode {
            let childIDs = childrenMap[entry.id] ?? []
            let cNodes = childIDs.compactMap { entryDict[$0] }.map { buildNode($0) }
            return LogTreeNode(id: entry.id.uuidString, entry: entry, children: cNodes)
        }
        
        var roots: [LogTreeNode] = []
        for e in entries where !isChild.contains(e.id) {
            roots.append(buildNode(e))
        }
        
        if roots.isEmpty {
            roots.append(buildNode(entries[0]))
        }
        
        let mainRoot: LogTreeNode
        let otherRoots: [LogTreeNode]
        
        if roots.count == 1 {
            mainRoot = roots[0]
            otherRoots = []
        } else {
            if let bestRoot = roots.first(where: {
                $0.entry.nodeType == "meal" || $0.entry.nodeType == "product" || $0.entry.nodeType == "event"
            }) ?? roots.first(where: { !LogGroup.isMacroNutrient($0.entry.title) }) {
                mainRoot = bestRoot
                otherRoots = roots.filter { $0.id != mainRoot.id }
            } else {
                mainRoot = roots[0]
                otherRoots = Array(roots.dropFirst())
            }
        }

        self.id          = mainRoot.id
        self.headerEntry = mainRoot.entry
        self.headerValue = mainRoot.entry.value
        self.icon        = LogGroup.iconFor(mainRoot.entry.category)
        self.time        = entries.min(by: { $0.date < $1.date })?.date ?? mainRoot.entry.date
        self.children    = mainRoot.children + otherRoots
    }

    /// Returns true if the title is a nutritional macro or micro-nutrient name (not a food/product name)
    static func isMacroNutrient(_ title: String) -> Bool {
        let t = title.lowercased().trimmingCharacters(in: .whitespaces)
        let exact: Set<String> = [
            "calories", "energy", "protein", "carbs", "carbohydrates",
            "fat", "fiber", "sugar", "sodium", "cholesterol", "water",
            "热量", "卡路里", "能量", "蛋白质", "蛋白", "碳水", "碳水化合物",
            "脂肪", "膳食纤维", "纤维", "糖", "钠", "胆固醇"
        ]
        if exact.contains(t) { return true }
        if t.hasPrefix("vitamin ") || t.hasPrefix("维生素") { return true }
        if t.hasPrefix("omega") || t.hasPrefix("saturated") ||
           t.hasPrefix("trans fat") || t.hasPrefix("dietary fiber") ||
           t.hasPrefix("total fat") || t.hasPrefix("total carb") { return true }
        let keywords = ["zinc", "magnesium", "iron", "calcium", "potassium", "selenium",
                        "coq10", "nmn", "nad+", "biotin", "folate", "folic",
                        "niacin", "riboflavin", "thiamine", "added sugar",
                        "锌", "镁", "铁", "钙", "钾", "硒", "碘", "叶酸", "生物素", "烟酸", "核黄素", "硫胺素"]
        return keywords.contains { t.contains($0) }
    }

    static func iconFor(_ category: String) -> String {
        let c = category.lowercased()
        if c.contains("food") || c.contains("nutrition") || c.contains("diet") { return "fork.knife" }
        if c.contains("water") || c.contains("hydrat")   { return "drop.fill" }
        if c.contains("supplement") || c.contains("vitamin") { return "pills.fill" }
        if c.contains("inject") || c.contains("peptide") { return "syringe.fill" }
        if c.contains("wellness")                         { return "cross.fill" }
        if c.contains("medication")                       { return "pill.fill" }
        if c.contains("exercise") || c.contains("workout") || c.contains("fitness") { return "figure.run" }
        if c.contains("sleep") || c.contains("recovery") { return "bed.double.fill" }
        if c.contains("skin")                             { return "sparkles" }
        if c.contains("treatment")                        { return "bandage.fill" }
        return "heart.circle.fill"
    }
}

// MARK: - Entry Form Sheet

private struct EntryFormSheet: View {
    enum Mode {
        case add
        case edit(CustomHealthEntry)
        case addChild(parentDate: Date, parentCategory: String, parentTitle: String, groupID: UUID?)
    }

    let mode: Mode
    let onSave: (CustomHealthEntry) -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage("appTheme") private var themeName: String = "teal"
    private var teal: Color { AppTheme(rawValue: themeName)?.color ?? AppTheme.teal.color }

    @State private var category:   String = "Nutrition"
    @State private var title:      String = ""
    @State private var value:      String = ""
    @State private var notes:      String = ""
    @State private var entryDate:  Date   = Date()

    private let categories = [
        "Nutrition", "Water", "Supplements", "Medications",
        "Wellness", "Injections", "Fitness", "Sleep", "Other"
    ]

    private var isEdit: Bool { if case .edit = mode { return true }; return false }
    private var isAddChild: Bool { if case .addChild = mode { return true }; return false }
    private var isValid: Bool { !title.trimmingCharacters(in: .whitespaces).isEmpty }

    init(mode: Mode, onSave: @escaping (CustomHealthEntry) -> Void) {
        self.mode   = mode
        self.onSave = onSave
        switch mode {
        case .edit(let e):
            _category  = State(initialValue: e.category)
            _title     = State(initialValue: e.title)
            _value     = State(initialValue: e.value)
            _notes     = State(initialValue: e.notes ?? "")
            _entryDate = State(initialValue: e.date)
        case .addChild(let parentDate, let parentCategory, _, _):
            _category  = State(initialValue: parentCategory)
            _entryDate = State(initialValue: parentDate)
        case .add:
            break
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Category") {
                    Picker("Category", selection: $category) {
                        ForEach(categories, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.menu)
                }
                Section("Details") {
                    TextField("Name (e.g. Vitamin D3, Lunch)", text: $title)
                    TextField("Amount (e.g. 2000 IU, 500 kcal)", text: $value)
                    TextField("Notes (optional)", text: $notes)
                }
                if !isAddChild {
                    Section("Time") {
                        DatePicker("Time", selection: $entryDate,
                                   displayedComponents: [.date, .hourAndMinute])
                            .datePickerStyle(.compact)
                    }
                }
            }
            .navigationTitle(isEdit ? "Edit Entry" : isAddChild ? "Add Detail" : "New Entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(.secondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { saveAndDismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(isValid ? teal : Color.gray)
                        .disabled(!isValid)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func saveAndDismiss() {
        let trimTitle = title.trimmingCharacters(in: .whitespaces)
        let trimValue = value.trimmingCharacters(in: .whitespaces)
        let trimNotes = notes.trimmingCharacters(in: .whitespaces)
        let entry: CustomHealthEntry
        switch mode {
        case .edit(let existing):
            entry = CustomHealthEntry(
                id:          existing.id,
                date:        entryDate,
                groupID:     existing.groupID,
                category:    category,
                title:       trimTitle,
                value:       trimValue,
                notes:       trimNotes.isEmpty ? nil : trimNotes,
                source:      existing.source,
                normalRange: existing.normalRange
            )
        case .addChild(let parentDate, _, let parentTitle, let groupID):
            // Use the parent's exact timestamp and group so the new entry stays in the same LogGroup tree
            entry = CustomHealthEntry(
                date:        parentDate,
                groupID:     groupID,
                category:    category,
                title:       trimTitle,
                value:       trimValue,
                notes:       trimNotes.isEmpty ? nil : trimNotes,
                source:      "manual",
                parentTitle: parentTitle,
                nodeType:    LogGroup.isMacroNutrient(trimTitle) ? "nutrition" : "detail"
            )
        case .add:
            entry = CustomHealthEntry(
                date:     entryDate,
                category: category,
                title:    trimTitle,
                value:    trimValue,
                notes:    trimNotes.isEmpty ? nil : trimNotes,
                source:   "manual"
            )
        }
        onSave(entry)
        dismiss()
    }
}

// MARK: - Quick Log Sheet

private struct QuickLogSheet: View {
    let isZh: Bool
    let teal: Color
    let onLog: (QuickLogSuggestion, Int) -> Void

    @ObservedObject private var quickLogStore = QuickLogStore.shared
    @Environment(\.dismiss) private var dismiss
    /// Tracks recently-logged IDs for the brief checkmark flash
    @State private var loggedIDs: Set<UUID> = []
    /// Per-item serving count; missing key = 1
    @State private var counts: [UUID: Int] = [:]

    private var items: [QuickLogSuggestion] { quickLogStore.displayItems }

    private func count(for id: UUID) -> Int { counts[id] ?? 1 }

    var body: some View {
        NavigationStack {
            Group {
                if items.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "bolt.slash")
                            .font(.system(size: 40))
                            .foregroundStyle(.secondary)
                        Text(isZh ? "暂无快捷记录" : "No quick log items yet")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text(isZh
                             ? "在今日记录中右滑任意条目即可添加到快捷记录。"
                             : "Swipe right on any item in Today's Log to add it here.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        Section {
                            ForEach(items) { suggestion in
                                suggestionRow(suggestion)
                                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                        if suggestion.isDeletable {
                                            Button(role: .destructive) {
                                                quickLogStore.remove(id: suggestion.id)
                                            } label: {
                                                Label(isZh ? "删除" : "Delete", systemImage: "trash")
                                            }
                                        }
                                    }
                            }
                        } footer: {
                            Text(isZh
                                 ? "在今日记录中右滑条目可添加快捷项目。左滑可删除（水除外）。"
                                 : "Swipe right on Today's Log items to add. Swipe left here to remove (except Water).")
                                .font(.caption)
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle(isZh ? "快捷记录" : "Quick Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isZh ? "完成" : "Done") { dismiss() }
                        .foregroundStyle(teal)
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private func suggestionRow(_ suggestion: QuickLogSuggestion) -> some View {
        let logged = loggedIDs.contains(suggestion.id)
        let n = count(for: suggestion.id)
        HStack(spacing: 12) {
            Text(suggestion.emoji)
                .font(.system(size: 28))
                .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.title)
                    .font(.subheadline.weight(.medium))
                if !suggestion.nutritionSummary.isEmpty {
                    Text(suggestion.nutritionSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            Spacer()

            // Stepper  [ − ][ n ][ + ]  then  [ ✓ log ]
            HStack(spacing: 4) {
                // Minus — hidden at count 1
                if n > 1 {
                    Button {
                        withAnimation(.spring(response: 0.2)) { counts[suggestion.id] = n - 1 }
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(teal)
                            .frame(width: 24, height: 24)
                            .background(teal.opacity(0.1), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .transition(.scale.combined(with: .opacity))
                }

                // Count
                Text("\(n)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(n > 1 ? teal : .secondary)
                    .frame(minWidth: 18)
                    .monospacedDigit()

                // Plus — increments count only
                Button {
                    withAnimation(.spring(response: 0.2)) { counts[suggestion.id] = n + 1 }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(teal)
                        .frame(width: 24, height: 24)
                        .background(teal.opacity(0.1), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(logged)
                .opacity(logged ? 0 : 1)

                // Log button — always present, confirms current count
                Button {
                    guard !logged else { return }
                    withAnimation(.spring(response: 0.3)) { loggedIDs.insert(suggestion.id) }
                    onLog(suggestion, n)
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        withAnimation(.spring(response: 0.3)) {
                            loggedIDs.remove(suggestion.id)
                            counts[suggestion.id] = 1
                        }
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(logged ? Color.green.opacity(0.15) : teal)
                            .frame(width: 32, height: 32)
                        Image(systemName: logged ? "checkmark" : "arrow.up")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(logged ? .green : .white)
                    }
                }
                .buttonStyle(.plain)
            }
            .animation(.spring(response: 0.2), value: n)
            .animation(.spring(response: 0.3), value: logged)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Image Picker

private struct ImagePickerView: UIViewControllerRepresentable {
    let sourceType: UIImagePickerController.SourceType
    let onPick: (UIImage) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = sourceType
        picker.delegate = context.coordinator
        picker.allowsEditing = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(sourceType: sourceType, onPick: onPick) }

    class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let sourceType: UIImagePickerController.SourceType
        let onPick: (UIImage) -> Void
        init(sourceType: UIImagePickerController.SourceType, onPick: @escaping (UIImage) -> Void) {
            self.sourceType = sourceType
            self.onPick = onPick
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                // Auto-save to photo album when using the camera
                if sourceType == .camera {
                    UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
                }
                onPick(image)
            }
            picker.dismiss(animated: true)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            picker.dismiss(animated: true)
        }
    }
}
