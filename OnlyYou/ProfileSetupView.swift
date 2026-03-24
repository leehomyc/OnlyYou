import SwiftUI

struct ProfileSetupView: View {
    @Binding var profile: UserProfile
    let onDone: () -> Void

    @State private var hasDOB: Bool
    @State private var dobDate: Date
    @State private var showAvatarPicker = false

    @AppStorage("appTheme") private var themeName: String = "teal"
    private var teal: Color { AppTheme(rawValue: themeName)?.color ?? AppTheme.teal.color }

    static let genders = ["Male", "Female", "Non-binary", "Other", "Prefer not to say"]
    static let ethnicities = [
        "Asian", "Black or African American", "Hispanic or Latino",
        "Middle Eastern or North African", "Native American or Alaska Native",
        "Native Hawaiian or Pacific Islander", "White or Caucasian",
        "Mixed / Multiracial", "Prefer not to say"
    ]

    init(profile: Binding<UserProfile>, onDone: @escaping () -> Void) {
        _profile = profile
        self.onDone = onDone
        _hasDOB = State(initialValue: profile.wrappedValue.dateOfBirth != nil)
        let fallback = Calendar.current.date(byAdding: .year, value: -30, to: Date()) ?? Date()
        _dobDate = State(initialValue: profile.wrappedValue.dateOfBirth ?? fallback)
    }

    var body: some View {
        NavigationStack {
            Form {
                // Hero header
                Section {
                    HStack(spacing: 14) {
                        Button { showAvatarPicker = true } label: {
                            ZStack(alignment: .bottomTrailing) {
                                ProfileAvatarView(size: 64, emoji: profile.avatarEmoji)
                                ZStack {
                                    Circle().fill(teal).frame(width: 22, height: 22)
                                    Image(systemName: "pencil")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                                .offset(x: 3, y: 3)
                            }
                        }
                        .buttonStyle(.plain)

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Personal Profile")
                                .font(.headline)
                            Text("Tap avatar to change. Basic info plus persistent context for every AI chat.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 6)
                }

                Section("Basic Information") {
                    TextField("Full Name", text: $profile.name)

                    Toggle("Include Date of Birth", isOn: $hasDOB)
                        .onChange(of: hasDOB) { on in
                            profile.dateOfBirth = on ? dobDate : nil
                        }
                    if hasDOB {
                        DatePicker("Date of Birth", selection: $dobDate, in: dobRange, displayedComponents: .date)
                        .onChange(of: dobDate) { d in
                            if hasDOB { profile.dateOfBirth = d }
                        }
                    }

                    Picker("Gender", selection: $profile.gender) {
                        Text("Not specified").tag("")
                        ForEach(Self.genders, id: \.self) { Text($0).tag($0) }
                    }

                    Picker("Ethnicity", selection: $profile.ethnicity) {
                        Text("Not specified").tag("")
                        ForEach(Self.ethnicities, id: \.self) { Text($0).tag($0) }
                    }

                    TextField("City", text: $profile.city)
                        .autocorrectionDisabled()

                    TextField("Country", text: $profile.country)
                        .autocorrectionDisabled()
                }

                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Write anything the AI should always remember about you.")
                            .font(.subheadline.weight(.medium))

                        ZStack(alignment: .topLeading) {
                            if profile.userContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Text("Examples: I have HIV. I take Biktarvy daily. I did Botox 2 months ago. I use NAD+ infusions. Avoid shellfish. Goal: improve sleep and reduce body fat.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.top, 8)
                            }

                            TextEditor(text: $profile.userContext)
                                .frame(minHeight: 160)
                                .scrollContentBackground(.hidden)
                        }
                    }
                } header: {
                    Text("User Context")
                } footer: {
                    Text("This stays on your device, persists across chats, and is added to every AI prompt. Include medical history, medications, procedures, supplements, allergies, contraindications, and goals.")
                        .font(.caption)
                }
            }
            .navigationTitle("Personal Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        if hasDOB { profile.dateOfBirth = dobDate }
                        onDone()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(teal)
                }
            }
            .sheet(isPresented: $showAvatarPicker) {
                AvatarPickerSheet(selectedEmoji: $profile.avatarEmoji)
            }
        }
    }

    private var dobRange: ClosedRange<Date> {
        let min = Calendar.current.date(byAdding: .year, value: -120, to: Date()) ?? Date()
        let max = Calendar.current.date(byAdding: .year, value: -1, to: Date()) ?? Date()
        return min...max
    }

}

// MARK: - Profile Avatar View (reusable across the app)

struct ProfileAvatarView: View {
    let size: CGFloat
    let emoji: String

    @AppStorage("appTheme") private var themeName: String = "teal"
    @ObservedObject private var imageStore = ProfileImageStore.shared
    private var teal: Color { AppTheme(rawValue: themeName)?.color ?? AppTheme.teal.color }

    var body: some View {
        ZStack {
            if let img = imageStore.avatar {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else if !emoji.isEmpty {
                Circle()
                    .fill(teal.opacity(0.12))
                    .frame(width: size, height: size)
                Text(emoji)
                    .font(.system(size: size * 0.55))
            } else {
                Circle()
                    .fill(teal.opacity(0.12))
                    .frame(width: size, height: size)
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(teal)
            }
        }
        .frame(width: size, height: size)
    }
}

struct UserChatAvatarView: View {
    let size: CGFloat
    let emoji: String

    @ObservedObject private var imageStore = ProfileImageStore.shared

    private var hasCustomAvatar: Bool {
        imageStore.avatar != nil || !emoji.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        Group {
            if hasCustomAvatar {
                ProfileAvatarView(size: size, emoji: emoji)
            }
        }
    }
}

struct AssistantChatAvatarView: View {
    let size: CGFloat

    @AppStorage("appTheme") private var themeName: String = "teal"
    @ObservedObject private var personality = AIPersonalityStore.shared
    private var teal: Color { AppTheme(rawValue: themeName)?.color ?? AppTheme.teal.color }

    var body: some View {
        ZStack {
            if let assetName = personality.avatar.assetName,
               let img = UIImage(named: assetName) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                Circle()
                    .fill(teal.opacity(0.12))
                    .frame(width: size, height: size)
                Image(systemName: "heart.text.square.fill")
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(teal)
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Avatar Picker Sheet

private struct AvatarPickerSheet: View {
    @Binding var selectedEmoji: String
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var imageStore = ProfileImageStore.shared

    @AppStorage("appTheme") private var themeName: String = "teal"
    private var teal: Color { AppTheme(rawValue: themeName)?.color ?? AppTheme.teal.color }

    @State private var showCamera  = false
    @State private var showLibrary = false

    private let avatars: [[String]] = [
        ["😊", "😎", "🤩", "🥰", "🧐", "🤓", "🥳", "😇"],
        ["💪", "🏃", "🧘", "🏊", "🚴", "🌿", "⚡", "🔥"],
        ["🦁", "🐼", "🦊", "🐯", "🐸", "🦋", "🐬", "🌟"]
    ]

    var body: some View {
        NavigationStack {
            List {
                // Photo options
                Section("Photo") {
                    HStack(spacing: 10) {
                        photoButton("Camera", icon: "camera.fill") { showCamera = true }
                        photoButton("Library", icon: "photo.fill") { showLibrary = true }
                        if imageStore.avatar != nil {
                            photoButton("Remove", icon: "trash", destructive: true) {
                                imageStore.clear()
                                dismiss()
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                // Emoji avatar grid
                Section("Cartoon Avatar") {
                    VStack(spacing: 10) {
                        ForEach(avatars, id: \.self) { row in
                            HStack(spacing: 10) {
                                ForEach(row, id: \.self) { emoji in
                                    Button {
                                        selectedEmoji = emoji
                                        imageStore.clear()
                                        dismiss()
                                    } label: {
                                        ZStack {
                                            Circle()
                                                .fill(selectedEmoji == emoji
                                                      ? teal.opacity(0.18)
                                                      : Color(.systemGray6))
                                                .overlay(
                                                    Circle().strokeBorder(
                                                        selectedEmoji == emoji ? teal : .clear,
                                                        lineWidth: 2)
                                                )
                                            Text(emoji)
                                                .font(.system(size: 26))
                                        }
                                        .frame(width: 48, height: 48)
                                    }
                                    .buttonStyle(.plain)
                                }
                                Spacer()
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
            }
            .navigationTitle("Choose Avatar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !selectedEmoji.isEmpty || imageStore.avatar != nil {
                        Button(role: .destructive) {
                            selectedEmoji = ""
                            imageStore.clear()
                            dismiss()
                        } label: {
                            Text("Reset")
                                .foregroundStyle(.red)
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.foregroundStyle(teal)
                }
            }
            .sheet(isPresented: $showLibrary) {
                AvatarImagePicker(sourceType: .photoLibrary) { image in
                    imageStore.save(image)
                    selectedEmoji = ""
                    dismiss()
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                AvatarImagePicker(sourceType: .camera) { image in
                    imageStore.save(image)
                    selectedEmoji = ""
                    dismiss()
                }
                .ignoresSafeArea()
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private func photoButton(_ label: String, icon: String,
                              destructive: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 22))
                    .foregroundStyle(destructive ? .red : teal)
                Text(label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(destructive ? .red : teal)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(destructive ? Color.red.opacity(0.08) : teal.opacity(0.08))
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Avatar Image Picker

private struct AvatarImagePicker: UIViewControllerRepresentable {
    let sourceType: UIImagePickerController.SourceType
    let onPick: (UIImage) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = sourceType
        picker.delegate = context.coordinator
        picker.allowsEditing = true
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onPick: (UIImage) -> Void
        init(onPick: @escaping (UIImage) -> Void) { self.onPick = onPick }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            let img = info[.editedImage] as? UIImage ?? info[.originalImage] as? UIImage
            if let img { onPick(img) }
            picker.dismiss(animated: true)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            picker.dismiss(animated: true)
        }
    }
}
