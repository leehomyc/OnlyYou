import SwiftUI
import Security

// MARK: - App Theme

enum AppTheme: String, CaseIterable {
    case teal, blue, indigo, purple, amber, rose, pink

    var color: Color {
        switch self {
        case .teal:   return Color(red: 0.11, green: 0.45, blue: 0.42)
        case .blue:   return Color(red: 0.13, green: 0.41, blue: 0.78)
        case .indigo: return Color(red: 0.27, green: 0.30, blue: 0.76)
        case .purple: return Color(red: 0.55, green: 0.28, blue: 0.78)
        case .amber:  return Color(red: 0.82, green: 0.50, blue: 0.10)
        case .rose:   return Color(red: 0.82, green: 0.20, blue: 0.32)
        case .pink:   return Color(red: 0.93, green: 0.25, blue: 0.62)
        }
    }

    var displayName: String {
        switch self {
        case .teal:   return "Teal"
        case .blue:   return "Ocean"
        case .indigo: return "Indigo"
        case .purple: return "Purple"
        case .amber:  return "Amber"
        case .rose:   return "Rose"
        case .pink:   return "Pink"
        }
    }

    var gradientColors: [Color] {
        switch self {
        case .teal:   return [Color(red: 0.11, green: 0.45, blue: 0.42), Color(red: 0.08, green: 0.27, blue: 0.37)]
        case .blue:   return [Color(red: 0.13, green: 0.41, blue: 0.78), Color(red: 0.08, green: 0.22, blue: 0.55)]
        case .indigo: return [Color(red: 0.27, green: 0.30, blue: 0.76), Color(red: 0.15, green: 0.18, blue: 0.55)]
        case .purple: return [Color(red: 0.55, green: 0.28, blue: 0.78), Color(red: 0.35, green: 0.15, blue: 0.58)]
        case .amber:  return [Color(red: 0.82, green: 0.50, blue: 0.10), Color(red: 0.55, green: 0.30, blue: 0.05)]
        case .rose:   return [Color(red: 0.82, green: 0.20, blue: 0.32), Color(red: 0.55, green: 0.10, blue: 0.22)]
        case .pink:   return [Color(red: 0.93, green: 0.25, blue: 0.62), Color(red: 0.68, green: 0.12, blue: 0.45)]
        }
    }
}

// MARK: - Convenience

extension Color {
    /// Current app theme color — readable from non-view code
    static var appTheme: Color {
        let name = UserDefaults.standard.string(forKey: "appTheme") ?? "teal"
        return AppTheme(rawValue: name)?.color ?? AppTheme.teal.color
    }
}

// MARK: - AI Provider Settings

enum AIProvider: String, CaseIterable, Identifiable {
    case gemini
    case chatgpt
    case claude

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .gemini:  return "Gemini"
        case .chatgpt: return "ChatGPT"
        case .claude:  return "Claude"
        }
    }

    var apiKeyTitle: String {
        switch self {
        case .gemini:  return "Gemini API Key"
        case .chatgpt: return "OpenAI API Key"
        case .claude:  return "Anthropic API Key"
        }
    }

    var apiKeyPlaceholder: String {
        switch self {
        case .gemini:  return "Paste your Gemini API key"
        case .chatgpt: return "Paste your OpenAI API key"
        case .claude:  return "Paste your Anthropic API key"
        }
    }
}

enum KeychainStore {
    private static let service = "OnlyYou.AIProviderKeys"

    static func string(for account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8)
        else { return nil }
        return value
    }

    static func set(_ value: String, for account: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            delete(account)
            return
        }

        let data = Data(trimmed.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let status = SecItemCopyMatching(query as CFDictionary, nil)
        if status == errSecSuccess {
            SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        } else {
            var item = query
            item.merge(attributes) { _, new in new }
            SecItemAdd(item as CFDictionary, nil)
        }
    }

    static func delete(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
