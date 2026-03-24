import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
    case english = "en"
    case chinese = "zh"
    // Easy to add more languages:
    // case spanish = "es"
    // case french = "fr"

    var id: String { rawValue }
    
    var displayName: String {
        switch self {
        case .english: return "English"
        case .chinese: return "中文"
        }
    }
}

struct SettingsView: View {
    private enum Field: Hashable {
        case customTone
    }

    @AppStorage("appTheme")    private var themeName: String = AppTheme.teal.rawValue
    @AppStorage("darkMode")    private var darkMode: Bool = false
    @AppStorage("appLanguage") private var language: String = AppLanguage.english.rawValue
    @AppStorage(GeminiService.activeProviderStorageKey) private var activeProviderRaw: String = GeminiService.defaultProvider.rawValue
    @EnvironmentObject private var profileStore: UserProfileStore
    @ObservedObject private var personality = AIPersonalityStore.shared

    @State private var showProfile = false
    @State private var apiKeys: [AIProvider: String] = [:]
    @State private var selectedModels: [AIProvider: String] = [:]
    @State private var selectedProviderForConfig: AIProvider = .gemini
    @FocusState private var focusedField: Field?

    private var teal: Color { AppTheme(rawValue: themeName)?.color ?? AppTheme.teal.color }
    private var isZh: Bool { language == AppLanguage.chinese.rawValue }
    private var activeProvider: AIProvider? { GeminiService.activeProvider }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            List {

                // MARK: Profile
                Section {
                    Button { showProfile = true } label: {
                        HStack(spacing: 14) {
                            ProfileAvatarView(size: 46, emoji: profileStore.profile.avatarEmoji)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(profileStore.profile.name.isEmpty
                                     ? (isZh ? "设置健康档案" : "Set Up Profile")
                                     : profileStore.profile.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(profileInfoLine)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.quaternary)
                        }
                    }
                } header: {
                    Text(isZh ? "个人档案" : "Profile")
                }

                // MARK: Theme Color
                Section {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 14) {
                            ForEach(AppTheme.allCases, id: \.rawValue) { theme in
                                Button {
                                    withAnimation(.spring(response: 0.3)) { themeName = theme.rawValue }
                                } label: {
                                    ZStack {
                                        Circle().fill(theme.color)
                                            .frame(width: 36, height: 36)
                                            .shadow(color: theme.color.opacity(themeName == theme.rawValue ? 0.55 : 0.18),
                                                    radius: themeName == theme.rawValue ? 7 : 2)
                                        if themeName == theme.rawValue {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 12, weight: .bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                        }
                        Text(AppTheme(rawValue: themeName)?.displayName ?? "Teal")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text(isZh ? "主题颜色" : "Theme Color")
                }

                // MARK: Appearance
                Section(isZh ? "外观" : "Appearance") {
                    Toggle(isOn: $darkMode) {
                        Label(isZh ? "深色模式" : "Dark Mode",
                              systemImage: darkMode ? "moon.fill" : "moon")
                    }
                    .tint(teal)
                }

                // MARK: Language
                Section(isZh ? "语言" : "Language") {
                    Picker(isZh ? "语言" : "Language", selection: $language) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang.rawValue)
                        }
                    }
                    .pickerStyle(.menu)
                }

                // MARK: AI Personality
                Section {
                    // Avatar picker
                    VStack(alignment: .leading, spacing: 12) {
                        Text(isZh ? "AI 头像" : "AI Avatar")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 16) {
                            ForEach(AIAvatar.allCases, id: \.rawValue) { av in
                                Button {
                                    withAnimation(.spring(response: 0.3)) { personality.avatar = av }
                                } label: {
                                    VStack(spacing: 6) {
                                        ZStack {
                                            if let asset = av.assetName, let img = UIImage(named: asset) {
                                                Image(uiImage: img)
                                                    .resizable()
                                                    .scaledToFill()
                                                    .frame(width: 52, height: 52)
                                                    .clipShape(Circle())
                                            } else {
                                                Circle()
                                                    .fill(teal.opacity(0.12))
                                                    .frame(width: 52, height: 52)
                                                Image(systemName: "heart.text.square.fill")
                                                    .font(.system(size: 22, weight: .semibold))
                                                    .foregroundStyle(teal)
                                            }
                                            if personality.avatar == av {
                                                Circle()
                                                    .stroke(teal, lineWidth: 3)
                                                    .frame(width: 52, height: 52)
                                                Circle()
                                                    .fill(teal)
                                                    .frame(width: 16, height: 16)
                                                    .overlay(Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white))
                                                    .offset(x: 18, y: 18)
                                            }
                                        }
                                        Text(isZh ? av.displayNameZh : av.displayName)
                                            .font(.caption2)
                                            .foregroundStyle(personality.avatar == av ? teal : .secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                        }
                    }
                    .padding(.vertical, 4)

                    // Tone picker
                    VStack(alignment: .leading, spacing: 10) {
                        Text(isZh ? "对话风格" : "Conversation Tone")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            ForEach(AITone.allCases, id: \.rawValue) { t in
                                Button {
                                    withAnimation(.spring(response: 0.3)) { personality.tone = t }
                                } label: {
                                    VStack(spacing: 4) {
                                        Image(systemName: t.icon)
                                            .font(.system(size: 18))
                                            .foregroundStyle(personality.tone == t ? teal : .secondary)
                                        Text(isZh ? t.displayNameZh : t.displayName)
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(personality.tone == t ? teal : .secondary)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(personality.tone == t ? teal.opacity(0.12) : Color.gray.opacity(0.06))
                                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(personality.tone == t ? teal.opacity(0.5) : Color.clear, lineWidth: 1.5))
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.vertical, 4)

                    // Custom tone input
                    if personality.tone == .custom {
                        TextField(isZh ? "描述 AI 的风格，例如：像一位严厉的教练…" : "Describe the tone, e.g. like a strict coach…",
                                  text: $personality.customTonePrompt, axis: .vertical)
                            .font(.subheadline)
                            .lineLimit(2...4)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .focused($focusedField, equals: .customTone)
                    }
                } header: {
                    Text(isZh ? "AI 个性" : "AI Personality")
                } footer: {
                    Text(isZh ? "选择 AI 助手的头像和对话风格。" : "Choose your AI assistant's avatar and conversation style.")
                        .font(.caption)
                }

                // MARK: AI Model
                Section {
                    Picker(isZh ? "提供商" : "Provider", selection: $selectedProviderForConfig) {
                        ForEach(AIProvider.allCases) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }

                    Picker(isZh ? "模型" : "Model", selection: modelBinding(for: selectedProviderForConfig)) {
                        ForEach(GeminiService.availableModels(for: selectedProviderForConfig)) { model in
                            Text(model.displayName).tag(model.id)
                        }
                    }
                    .pickerStyle(.menu)

                    SecureField(selectedProviderForConfig.apiKeyPlaceholder,
                                text: apiKeyBinding(for: selectedProviderForConfig))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)

                    if hasKey(for: selectedProviderForConfig) {
                        Button {
                            activate(selectedProviderForConfig)
                        } label: {
                            Text(activeProvider == selectedProviderForConfig
                                 ? (isZh ? "当前使用中" : "Currently Active")
                                 : (isZh ? "使用 \(selectedProviderForConfig.displayName)" : "Use \(selectedProviderForConfig.displayName)"))
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(teal)
                        .disabled(activeProvider == selectedProviderForConfig)
                    }
                } header: {
                    Text(isZh ? "AI 模型" : "AI Model")
                } footer: {
                    Text(isZh
                         ? "先输入对应提供商的 API Key，再选择模型并设为当前使用。当前模型将用于报告、聊天和图片分析。"
                         : "Enter an API key for a provider, choose its model, then set it active. The active model will be used for reports, chat, and image analysis.")
                        .font(.caption)
                }

                // MARK: About
                Section(isZh ? "关于" : "About") {
                    labeledRow(isZh ? "应用名称" : "App", value: "OnlyYou")
                    labeledRow(isZh ? "版本" : "Version", value: "1.0")
                    labeledRow(isZh ? "AI 引擎" : "AI Engine", value: GeminiService.engineDisplayName)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(isZh ? "设置" : "Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(isZh ? "完成" : "Done") {
                        focusedField = nil
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                loadAIState()
            }
            .onChange(of: personality.tone) { _, tone in
                if tone != .custom {
                    focusedField = nil
                }
            }
            .sheet(isPresented: $showProfile) {
                ProfileSetupView(profile: $profileStore.profile, onDone: { showProfile = false })
            }
        }
    }

    // MARK: - Helpers


    private func labeledRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value).foregroundStyle(.secondary).font(.subheadline)
        }
    }

    private var profileInfoLine: String {
        let p = profileStore.profile
        if p.name.isEmpty { return isZh ? "点击添加健康档案" : "Tap to add your health profile" }
        var parts: [String] = []
        if let age = p.age { parts.append("\(age)\(isZh ? "岁" : "y")") }
        if !p.gender.isEmpty { parts.append(p.gender) }
        if !p.userContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(isZh ? "已保存个人背景" : "Context saved")
        }
        return parts.isEmpty ? (isZh ? "点击编辑" : "Tap to edit") : parts.joined(separator: " · ")
    }

    private func loadAIState() {
        _ = GeminiService.normalizeSelection()
        for provider in AIProvider.allCases {
            apiKeys[provider] = GeminiService.apiKey(for: provider)
            selectedModels[provider] = GeminiService.storedModelID(for: provider)
        }
        if let active = GeminiService.activeProvider {
            activeProviderRaw = active.rawValue
        } else {
            activeProviderRaw = GeminiService.defaultProvider.rawValue
        }
        selectedProviderForConfig = GeminiService.activeProvider ?? .gemini
    }

    private func activate(_ provider: AIProvider) {
        guard let key = apiKeys[provider], !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        // Force save to Keychain immediately, bypassing any pending debounce
        GeminiService.setAPIKey(key, for: provider)
        GeminiService.setSelectedProvider(provider)
        activeProviderRaw = GeminiService.activeProvider?.rawValue ?? provider.rawValue
    }

    private func hasKey(for provider: AIProvider) -> Bool {
        !(apiKeys[provider] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @State private var apiKeySaveTask: Task<Void, Never>? = nil

    private func apiKeyBinding(for provider: AIProvider) -> Binding<String> {
        Binding(
            get: { apiKeys[provider] ?? "" },
            set: { newValue in
                apiKeys[provider] = newValue
                
                apiKeySaveTask?.cancel()
                apiKeySaveTask = Task {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    guard !Task.isCancelled else { return }
                    
                    await MainActor.run {
                        GeminiService.setAPIKey(newValue, for: provider)
                        let normalized = GeminiService.normalizeSelection()
                        if let normalized {
                            activeProviderRaw = normalized.rawValue
                        } else {
                            activeProviderRaw = ""
                        }
                    }
                }
            }
        )
    }

    private func modelBinding(for provider: AIProvider) -> Binding<String> {
        Binding(
            get: { selectedModels[provider] ?? GeminiService.storedModelID(for: provider) },
            set: { newValue in
                selectedModels[provider] = newValue
                GeminiService.setStoredModelID(newValue, for: provider)
            }
        )
    }

}
