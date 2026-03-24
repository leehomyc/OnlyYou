import SwiftUI
import UIKit

struct ReportView: View {
    @EnvironmentObject private var dashboardVM: HealthDashboardViewModel
    @EnvironmentObject private var profileStore: UserProfileStore
    @StateObject private var vm = ReportViewModel()
    @FocusState private var inputFocused: Bool

    @AppStorage("appTheme")    private var themeName: String = "teal"
    @AppStorage("appLanguage") private var language: String = "en"
    @Environment(\.colorScheme) private var colorScheme
    private var teal: Color { AppTheme(rawValue: themeName)?.color ?? AppTheme.teal.color }
    private var isZh: Bool { language == "zh" }

    var body: some View {
        NavigationStack {
            ZStack {
                backgroundGradient.ignoresSafeArea()
                    .onTapGesture { inputFocused = false }

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {

                            // Report header card
                            reportHeaderCard

                            // Report loading
                            if vm.isGeneratingReport {
                                generatingCard
                            }

                            // Report error
                            if let err = vm.reportError {
                                errorCard(err) { vm.regenerate(sections: dashboardVM.sections, profile: profileStore.profile) }
                            }

                            // No data yet (no health data at all)
                            if !vm.isGeneratingReport && vm.reportText == nil && vm.reportError == nil && dashboardVM.sections.isEmpty {
                                noDataCard
                            }

                            // Never generated yet — prompt user
                            if !vm.isGeneratingReport && vm.reportText == nil && vm.reportError == nil && !dashboardVM.sections.isEmpty {
                                neverGeneratedCard
                            }

                            // Report sections
                            if let text = vm.reportText {
                                ForEach(parseSections(text), id: \.title) { section in
                                    reportSectionCard(section)
                                }
                            }

                            // Chat divider
                            if !vm.messages.isEmpty {
                                chatDivider
                            }

                            // Chat messages
                            ForEach(vm.messages) { msg in
                                messageBubble(msg, displayText: msg.text) { suggestion in
                                    vm.send(text: suggestion, sections: dashboardVM.sections, profile: profileStore.profile)
                                    scrollToBottom(proxy)
                                }
                            }

                            // Chat error
                            if let err = vm.chatError {
                                Text(err)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                                    .padding(.horizontal, 16)
                            }

                            Color.clear.frame(height: 1).id("bottom")
                        }
                        .padding(16)
                        .padding(.bottom, 80)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .refreshable {
                        vm.regenerate(sections: dashboardVM.sections, profile: profileStore.profile)
                    }
                    .onChange(of: vm.messages.count) { _ in scrollToBottom(proxy) }
                    .onChange(of: inputFocused) { focused in if focused { scrollToBottom(proxy) } }
                }
            }
            .navigationTitle(isZh ? "AI 报告" : "AI Report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        vm.regenerate(sections: dashboardVM.sections, profile: profileStore.profile)
                    } label: {
                        if vm.isGeneratingReport {
                            ProgressView().scaleEffect(0.75)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(vm.isGeneratingReport)
                }
                if inputFocused {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Done") { inputFocused = false }
                            .font(.subheadline.weight(.medium))
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if vm.reportText != nil || !vm.messages.isEmpty {
                    chatInputBar
                }
            }
        }
    }

    // MARK: - Report Header

    private var reportHeaderCard: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: 46, height: 46)
                Image(systemName: "sparkles")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(profileStore.profile.name.isEmpty
                    ? (isZh ? "我的 AI 健康报告" : "Your AI Health Report")
                    : (isZh ? "\(profileStore.profile.name)的 AI 健康报告" : "\(profileStore.profile.name)'s AI Health Report")
                )
                    .font(.headline)
                    .foregroundStyle(.white)
                if let date = vm.generatedAt {
                    Text((isZh ? "生成于 " : "Generated ") + date.formatted(.relative(presentation: .named)))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                } else {
                    Text(isZh ? "尚未生成 · 点击 ↻ 生成" : "Not yet generated · Tap ↻ to generate")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.65))
                }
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

    // MARK: - Report Sections

    private func reportSectionCard(_ section: ReportSection) -> some View {
        let color = sectionColor(section.title)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: sectionIcon(section.title))
                    .font(.system(size: 13, weight: .semibold))
                Text(section.title)
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(color)

            RichTextView(text: section.body,
                         font: .subheadline,
                         color: Color.primary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(.secondarySystemBackground))
                .shadow(color: .black.opacity(0.05), radius: 10, x: 0, y: 5)
        )
    }

    // MARK: - Chat

    private var chatDivider: some View {
        HStack(spacing: 10) {
            Rectangle().fill(Color.gray.opacity(0.2)).frame(height: 1)
            HStack(spacing: 5) {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                Text("Chat")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            Rectangle().fill(Color.gray.opacity(0.2)).frame(height: 1)
        }
        .padding(.vertical, 4)
    }

    private func messageBubble(_ msg: ChatMessage, displayText: String, onSuggestion: @escaping (String) -> Void) -> some View {
        VStack(alignment: msg.role == .user ? .trailing : .leading, spacing: 8) {
            // Skip the bubble row entirely when assistant text is empty (just show suggestions below)
            if !displayText.isEmpty || msg.isTyping || msg.role == .user {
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
                    .foregroundStyle(Color.white)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(teal)
                            .shadow(color: .black.opacity(0.05), radius: 6, x: 0, y: 3)
                    )
                } else {
                    RichTextView(text: displayText,
                                 font: .subheadline,
                                 color: Color.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color(.secondarySystemBackground))
                            .shadow(color: .black.opacity(0.05), radius: 6, x: 0, y: 3)
                    )
                }

                if msg.role == .user {
                    UserChatAvatarView(size: 30, emoji: profileStore.profile.avatarEmoji)
                } else {
                    Spacer(minLength: 50)
                }
            }
            } // end skip-empty-bubble

            // Suggestion chips
            if msg.role == .assistant && !msg.suggestions.isEmpty && !msg.isTyping {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(msg.suggestions, id: \.self) { s in
                        Button { onSuggestion(s) } label: {
                            HStack(spacing: 6) {
                                Text(s)
                                    .font(.caption.weight(.medium))
                                    .multilineTextAlignment(.leading)
                                Spacer()
                                Image(systemName: "arrow.up.circle.fill")
                                    .font(.caption)
                            }
                            .foregroundStyle(teal)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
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
                    .animation(.easeInOut(duration: 0.5).repeatForever().delay(Double(i) * 0.15), value: vm.isChatting)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemBackground))
                .shadow(color: .black.opacity(0.05), radius: 6, x: 0, y: 3)
        )
    }

    private var chatInputBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                TextField("Ask about your health…", text: $vm.chatInput, axis: .vertical)
                    .font(.subheadline)
                    .lineLimit(1...4)
                    .focused($inputFocused)
                    .submitLabel(.send)
                    .onSubmit { sendMessage() }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(Color(.secondarySystemBackground))
                            .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.gray.opacity(0.18), lineWidth: 1))
                    )

                Button { sendMessage() } label: {
                    Image(systemName: vm.isChatting ? "ellipsis.circle.fill" : "arrow.up.circle.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(canSend ? teal : Color.gray.opacity(0.4))
                }
                .disabled(!canSend)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial)
        }
    }

    // MARK: - State Cards

    private var generatingCard: some View {
        HStack(spacing: 14) {
            ProgressView().tint(teal)
            VStack(alignment: .leading, spacing: 3) {
                Text(isZh ? "正在生成报告…" : "Generating your report…")
                    .font(.subheadline.weight(.medium))
                Text(isZh ? "AI 正在分析您的健康数据。" : "AI is analysing your health data.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBG)
    }

    private var neverGeneratedCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 32))
                .foregroundStyle(teal.opacity(0.7))
            VStack(spacing: 6) {
                Text(isZh ? "尚未生成报告" : "No Report Yet")
                    .font(.subheadline.weight(.semibold))
                Text(isZh
                     ? "点击右上角 ↻ 按钮，或下拉页面，即可生成您的 AI 健康报告。"
                     : "Tap ↻ in the top-right, or pull down to generate your AI health report.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button {
                vm.regenerate(sections: dashboardVM.sections, profile: profileStore.profile)
            } label: {
                Label(isZh ? "立即生成" : "Generate Report", systemImage: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(teal, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(cardBG)
    }

    private var noDataCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("No health data yet")
                .font(.subheadline.weight(.semibold))
            Text("Go to the Dashboard tab and connect Apple Health first.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBG)
    }

    private func errorCard(_ message: String, retry: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 6) {
                Text(message).font(.caption).foregroundStyle(.secondary)
                Button("Try Again", action: retry).font(.caption.weight(.semibold)).foregroundStyle(teal)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBG)
    }

    // MARK: - Helpers

    private var canSend: Bool {
        !vm.chatInput.trimmingCharacters(in: .whitespaces).isEmpty && !vm.isChatting
    }

    private func sendMessage() {
        guard canSend else { return }
        vm.send(text: vm.chatInput, sections: dashboardVM.sections, profile: profileStore.profile)
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo("bottom") }
        }
    }

    private var backgroundGradient: LinearGradient {
        colorScheme == .dark
        ? LinearGradient(
            colors: [Color(red: 0.07, green: 0.08, blue: 0.10), Color(red: 0.05, green: 0.08, blue: 0.07), Color(red: 0.09, green: 0.06, blue: 0.07)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
        : LinearGradient(
            colors: [Color(red: 0.97, green: 0.98, blue: 1.00), Color(red: 0.90, green: 0.95, blue: 0.93), Color(red: 0.98, green: 0.93, blue: 0.91)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var cardBG: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(Color(.secondarySystemBackground))
            .shadow(color: .black.opacity(0.05), radius: 8, x: 0, y: 5)
    }

    private func sectionColor(_ title: String) -> Color {
        let t = title.lowercased()
        if t.contains("activity") || t.contains("movement") { return Color(red: 0.10, green: 0.55, blue: 0.48) }
        if t.contains("heart")    || t.contains("cardio")   { return Color(red: 0.85, green: 0.20, blue: 0.30) }
        if t.contains("body")     || t.contains("composition") { return Color(red: 0.85, green: 0.47, blue: 0.18) }
        if t.contains("sleep")                               { return Color(red: 0.24, green: 0.33, blue: 0.72) }
        if t.contains("nutrition") || t.contains("hydration") { return Color(red: 0.25, green: 0.62, blue: 0.28) }
        if t.contains("mindful")  || t.contains("recovery") { return Color(red: 0.20, green: 0.62, blue: 0.75) }
        if t.contains("overall")  || t.contains("score")    { return teal }
        if t.contains("recommend")                           { return Color(red: 0.55, green: 0.28, blue: 0.78) }
        return teal
    }

    private func sectionIcon(_ title: String) -> String {
        let t = title.lowercased()
        if t.contains("overall") || t.contains("score")       { return "chart.line.uptrend.xyaxis" }
        if t.contains("activity") || t.contains("movement")   { return "figure.run" }
        if t.contains("heart")   || t.contains("cardio")      { return "heart.fill" }
        if t.contains("body")    || t.contains("composition") { return "figure.arms.open" }
        if t.contains("sleep")                                 { return "bed.double.fill" }
        if t.contains("nutrition") || t.contains("hydration") { return "fork.knife" }
        if t.contains("mindful") || t.contains("recovery")    { return "brain.head.profile" }
        if t.contains("recommend")                             { return "lightbulb.fill" }
        return "sparkles"
    }
}

// MARK: - Rich Text View

private struct CopyableTextModifier: ViewModifier {
    let text: String

    func body(content: Content) -> some View {
        content
            .textSelection(.enabled)
            .contextMenu {
                Button {
                    UIPasteboard.general.string = text
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
            }
    }
}

private extension View {
    func copyableText(_ text: String) -> some View {
        modifier(CopyableTextModifier(text: text))
    }
}

struct RichTextView: View {
    let text: String
    var font: Font = .subheadline
    var color: Color = Color(red: 0.10, green: 0.14, blue: 0.18)

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(parsedLines.enumerated()), id: \.offset) { _, line in
                renderLine(line)
            }
        }
        .copyableText(text)
    }

    @ViewBuilder
    private func renderLine(_ line: RichLine) -> some View {
        switch line.kind {
        case .blank:
            Color.clear.frame(height: 4)
        case .bullet(let depth):
            HStack(alignment: .top, spacing: 6) {
                Text("•")
                    .font(font)
                    .foregroundStyle(color.opacity(0.6))
                    .padding(.leading, CGFloat(depth) * 14)
                richText(line.content)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .subheader:
            richText(line.content)
                .font(font.weight(.semibold))
                .padding(.top, 4)
        case .text:
            richText(line.content)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func richText(_ content: String) -> some View {
        let cleaned = cleanedInlineMarkdownForDisplay(content)
        return inlineBoldText(cleaned, baseFont: font)
            .foregroundStyle(color)
    }

    private enum RichLineKind { case blank, bullet(Int), subheader, text }
    private struct RichLine { let kind: RichLineKind; let content: String }

    private var parsedLines: [RichLine] {
        text.components(separatedBy: "\n").map { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return RichLine(kind: .blank, content: "") }
            let depth = raw.prefix(while: { $0 == " " }).count / 2
            if trimmed.hasPrefix("- ") {
                return RichLine(kind: .bullet(depth), content: String(trimmed.dropFirst(2)))
            }
            if trimmed.hasPrefix("• ") {
                return RichLine(kind: .bullet(depth), content: String(trimmed.dropFirst(2)))
            }
            if trimmed.hasPrefix("### ") {
                return RichLine(kind: .subheader, content: String(trimmed.dropFirst(4)))
            }
            return RichLine(kind: .text, content: trimmed)
        }
    }
}

private func inlineBoldText(_ content: String, baseFont: Font = .subheadline) -> Text {
    guard content.contains("**") else {
        return Text(verbatim: content).font(baseFont)
    }

    var result = Text("")
    var buffer = ""
    var isBold = false
    var index = content.startIndex

    func appendBuffer() {
        guard !buffer.isEmpty else { return }
        let segment = Text(verbatim: buffer)
            .font(baseFont)
            .bold(isBold)
        result = result + segment
        buffer.removeAll(keepingCapacity: true)
    }

    while index < content.endIndex {
        let next = content.index(after: index)
        if content[index] == "*",
           next < content.endIndex,
           content[next] == "*" {
            appendBuffer()
            isBold.toggle()
            index = content.index(index, offsetBy: 2)
        } else {
            buffer.append(content[index])
            index = next
        }
    }

    appendBuffer()
    return result
}

private func cleanedInlineMarkdownForDisplay(_ content: String) -> String {
    guard content.contains("**") else { return content }

    var pieces: [String] = []
    var index = content.startIndex
    var openMarkerIndex: Int?

    while index < content.endIndex {
        let next = content.index(after: index)
        if content[index] == "*",
           next < content.endIndex,
           content[next] == "*" {
            if openMarkerIndex == nil {
                openMarkerIndex = pieces.count
                pieces.append("**")
            } else {
                pieces.append("**")
                openMarkerIndex = nil
            }
            index = content.index(index, offsetBy: 2)
        } else {
            pieces.append(String(content[index]))
            index = next
        }
    }

    if let openMarkerIndex {
        pieces[openMarkerIndex] = ""
    }

    return pieces.joined()
}

private extension Text {
    func bold(_ enabled: Bool) -> Text {
        enabled ? self.bold() : self
    }
}

// MARK: - Section Parser

private struct ReportSection { let title: String; let body: String }

private func parseSections(_ text: String) -> [ReportSection] {
    let normalized = text
        .replacingOccurrences(of: "\r\n", with: "\n")
        .replacingOccurrences(of: "\r", with: "\n")
        .trimmingCharacters(in: .whitespacesAndNewlines)

    guard !normalized.isEmpty else { return [] }

    var sections: [ReportSection] = []
    var currentTitle = ""
    var currentLines: [String] = []

    for line in normalized.components(separatedBy: "\n") {
        if let heading = reportHeading(from: line) {
            let body = currentLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty || !currentTitle.isEmpty {
                if !currentTitle.isEmpty { sections.append(ReportSection(title: currentTitle, body: body)) }
            }
            currentTitle = heading
            currentLines = []
        } else {
            currentLines.append(line)
        }
    }
    let body = currentLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    if !currentTitle.isEmpty, !body.isEmpty { sections.append(ReportSection(title: currentTitle, body: body)) }
    if !sections.isEmpty { return sections }
    return [ReportSection(title: "Report", body: normalized)]
}

private func reportHeading(from line: String) -> String? {
    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.hasPrefix("#") else { return nil }

    let hashCount = trimmed.prefix(while: { $0 == "#" }).count
    guard hashCount >= 2 else { return nil }

    let heading = trimmed.dropFirst(hashCount).trimmingCharacters(in: .whitespaces)
    return heading.isEmpty ? nil : String(heading)
}
