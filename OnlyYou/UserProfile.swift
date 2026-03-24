import Foundation
import UIKit

struct UserProfile: Codable, Equatable {
    var name: String = ""
    var dateOfBirth: Date?
    var gender: String = ""
    var ethnicity: String = ""
    var city: String = ""
    var country: String = ""
    var userContext: String = ""
    var avatarEmoji: String = ""

    var age: Int? {
        guard let dob = dateOfBirth else { return nil }
        return Calendar.current.dateComponents([.year], from: dob, to: Date()).year
    }

    /// Compact profile summary included in every AI prompt
    var summary: String {
        var parts: [String] = []
        if !name.isEmpty { parts.append("Name: \(name)") }
        if let a = age { parts.append("Age: \(a) years old") }
        if !gender.isEmpty { parts.append("Gender: \(gender)") }
        if !ethnicity.isEmpty { parts.append("Ethnicity: \(ethnicity)") }
        let locationParts = [city, country].filter { !$0.isEmpty }
        if !locationParts.isEmpty { parts.append("Location: \(locationParts.joined(separator: ", "))") }
        let trimmedContext = promptReadyUserContext
        if !trimmedContext.isEmpty {
            parts.append("Persistent User Context:\n\(trimmedContext)")
        }
        return parts.isEmpty ? "No profile provided." : parts.joined(separator: "\n")
    }

    var promptReadyUserContext: String {
        userContext.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    enum CodingKeys: String, CodingKey {
        case name
        case dateOfBirth
        case gender
        case ethnicity
        case city
        case country
        case userContext
        case avatarEmoji
        case heightCm
        case activityLevel
        case healthGoals
        case medicalConditions
        case medications
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        dateOfBirth = try container.decodeIfPresent(Date.self, forKey: .dateOfBirth)
        gender = try container.decodeIfPresent(String.self, forKey: .gender) ?? ""
        ethnicity = try container.decodeIfPresent(String.self, forKey: .ethnicity) ?? ""
        city = try container.decodeIfPresent(String.self, forKey: .city) ?? ""
        country = try container.decodeIfPresent(String.self, forKey: .country) ?? ""
        avatarEmoji = try container.decodeIfPresent(String.self, forKey: .avatarEmoji) ?? ""

        var contextBlocks: [String] = []
        let storedContext = try container.decodeIfPresent(String.self, forKey: .userContext)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !storedContext.isEmpty {
            contextBlocks.append(storedContext)
        }

        if let legacyHeight = try container.decodeIfPresent(Double.self, forKey: .heightCm) {
            contextBlocks.append(String(format: "Height: %.0f cm", legacyHeight))
        }

        let legacyActivity = try container.decodeIfPresent(String.self, forKey: .activityLevel)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !legacyActivity.isEmpty {
            contextBlocks.append("Typical activity level: \(legacyActivity)")
        }

        let legacyGoals = try container.decodeIfPresent([String].self, forKey: .healthGoals) ?? []
        if !legacyGoals.isEmpty {
            contextBlocks.append("Health goals: \(legacyGoals.joined(separator: ", "))")
        }

        let legacyConditions = try container.decodeIfPresent(String.self, forKey: .medicalConditions)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !legacyConditions.isEmpty {
            contextBlocks.append("Medical conditions: \(legacyConditions)")
        }

        let legacyMedications = try container.decodeIfPresent(String.self, forKey: .medications)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !legacyMedications.isEmpty {
            contextBlocks.append("Medications: \(legacyMedications)")
        }

        userContext = contextBlocks.joined(separator: "\n")
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(dateOfBirth, forKey: .dateOfBirth)
        try container.encode(gender, forKey: .gender)
        try container.encode(ethnicity, forKey: .ethnicity)
        try container.encode(city, forKey: .city)
        try container.encode(country, forKey: .country)
        try container.encode(userContext, forKey: .userContext)
        try container.encode(avatarEmoji, forKey: .avatarEmoji)
    }
}

final class UserProfileStore: ObservableObject {
    @Published var profile: UserProfile {
        didSet { save() }
    }

    private let udKey = "userProfile_v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: "userProfile_v1"),
           let decoded = try? JSONDecoder().decode(UserProfile.self, from: data) {
            profile = decoded
        } else {
            // Migrate from legacy userName key
            var p = UserProfile()
            p.name = UserDefaults.standard.string(forKey: "userName") ?? ""
            profile = p
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(profile) {
            UserDefaults.standard.set(data, forKey: udKey)
        }
    }
}

// MARK: - Profile Image Store

final class ProfileImageStore: ObservableObject {
    static let shared = ProfileImageStore()
    @Published var avatar: UIImage?

    private var fileURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)
            .first?.appendingPathComponent("profile_avatar.jpg")
    }

    private init() { load() }

    func save(_ image: UIImage) {
        // Resize to max 400px to keep storage small
        let size = CGSize(width: 400, height: 400)
        let renderer = UIGraphicsImageRenderer(size: size)
        let square = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        avatar = square
        if let data = square.jpegData(compressionQuality: 0.8), let url = fileURL {
            try? data.write(to: url, options: .atomic)
        }
    }

    func clear() {
        avatar = nil
        if let url = fileURL { try? FileManager.default.removeItem(at: url) }
    }

    private func load() {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return }
        avatar = UIImage(data: data)
    }
}
