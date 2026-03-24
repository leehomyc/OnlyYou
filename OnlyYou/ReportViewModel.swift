import Foundation
import UIKit

struct ChatMessage: Identifiable {
    let id: UUID
    enum Role { case user, assistant }
    let role: Role
    var text: String
    var suggestions: [String] = []
    var isTyping: Bool = false
    var image: UIImage? = nil

    init(id: UUID = UUID(), role: Role, text: String, suggestions: [String] = [],
         isTyping: Bool = false, image: UIImage? = nil) {
        self.id = id
        self.role = role
        self.text = text
        self.suggestions = suggestions
        self.isTyping = isTyping
        self.image = image
    }
}

@MainActor
final class ReportViewModel: ObservableObject {
    @Published private(set) var reportText: String?
    @Published private(set) var generatedAt: Date?
    @Published private(set) var starterQuestions: [String] = []
    @Published private(set) var isGeneratingReport = false
    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var isChatting = false
    @Published var chatInput: String = ""
    @Published var reportError: String?
    @Published var chatError: String?

    private let maxConversationTurns = 24
    private var conversationHistory: [ConversationTurn] = []

    private static let cacheTextKey      = "cachedReportText"
    private static let cacheDateKey      = "cachedReportDate"
    private static let cacheStartersKey  = "cachedReportStarters"

    init() {
        // Restore cached report — no AI call on launch
        let ud = UserDefaults.standard
        if let text = ud.string(forKey: Self.cacheTextKey), !text.isEmpty {
            reportText       = text
            generatedAt      = ud.object(forKey: Self.cacheDateKey) as? Date
            starterQuestions = ud.stringArray(forKey: Self.cacheStartersKey) ?? []
            if !starterQuestions.isEmpty {
                messages.append(ChatMessage(role: .assistant, text: "", suggestions: starterQuestions))
            }
        }
    }

    // MARK: - Report

    func regenerate(sections: [HealthSection], profile: UserProfile) {
        guard !isGeneratingReport else { return }
        reportText = nil
        generatedAt = nil
        starterQuestions = []
        messages = []
        conversationHistory = []
        Task { await doGenerate(sections: sections, profile: profile) }
    }

    private func doGenerate(sections: [HealthSection], profile: UserProfile) async {
        if let prompt = GeminiService.configurationPromptIfNeeded() {
            reportError = prompt.text
            messages = [ChatMessage(role: .assistant, text: prompt.text)]
            return
        }

        isGeneratingReport = true
        reportError = nil
        let history = HealthMemoryStore.shared.formattedHistoryMultiTimeframe()
        do {
            let result = try await GeminiService.generateReport(
                sections: sections,
                profile: profile,
                history: history
            )
            let trimmedReport = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedReport.isEmpty else {
                reportError = "The AI model returned no report text."
                isGeneratingReport = false
                return
            }

            reportText = trimmedReport
            generatedAt = Date()
            starterQuestions = result.starterQuestions
            HealthScoreStore.shared.update(from: trimmedReport)
            messages.append(ChatMessage(role: .assistant, text: "", suggestions: result.starterQuestions))

            // Persist cache
            let ud = UserDefaults.standard
            ud.set(trimmedReport, forKey: Self.cacheTextKey)
            ud.set(generatedAt,   forKey: Self.cacheDateKey)
            ud.set(result.starterQuestions, forKey: Self.cacheStartersKey)
        } catch {
            reportError = error.localizedDescription
        }
        isGeneratingReport = false
    }

    // MARK: - Chat

    func send(text: String, sections: [HealthSection], profile: UserProfile) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !isChatting else { return }
        chatInput = ""
        chatError = nil

        messages.append(ChatMessage(role: .user, text: trimmed))

        if let prompt = GeminiService.configurationPromptIfNeeded() {
            messages.append(ChatMessage(role: .assistant, text: prompt.text))
            return
        }

        appendConversationTurn(ConversationTurn(role: "user", text: trimmed))

        let typingID = UUID()
        messages.append(ChatMessage(id: typingID, role: .assistant, text: "", isTyping: true))

        let currentReport = reportText

        Task {
            isChatting = true
            let history = HealthMemoryStore.shared.formattedHistoryMultiTimeframe()
            do {
                let response = try await GeminiService.chat(
                    history: conversationHistory,
                    sections: sections,
                    profile: profile,
                    healthHistory: history,
                    reportText: currentReport
                )
                if let idx = messages.firstIndex(where: { $0.id == typingID }) {
                    messages[idx] = ChatMessage(
                        id: typingID,
                        role: .assistant,
                        text: response.text,
                        suggestions: response.suggestions
                    )
                }
                appendConversationTurn(ConversationTurn(role: "model", text: response.text))
            } catch {
                messages.removeAll { $0.id == typingID }
                chatError = error.localizedDescription
            }
            isChatting = false
        }
    }

    private func appendConversationTurn(_ turn: ConversationTurn) {
        conversationHistory.append(turn)
        if conversationHistory.count > maxConversationTurns {
            conversationHistory = Array(conversationHistory.suffix(maxConversationTurns))
        }
    }
}
