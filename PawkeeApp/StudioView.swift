import PawkeeCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let pawkeeArchive = UTType(exportedAs: "com.3v1ltwn.pawkee.archive", conformingTo: .json)
}

private struct PawkeeArchiveTransferable: Transferable {
    let profile: PetProfile
    let store: PawkeeStore

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .pawkeeArchive) { item in
            guard let url = await item.store.exportArchiveURL(for: item.profile) else {
                throw MacPetArchiveError.missingPetImage
            }
            return SentTransferredFile(url)
        }
    }
}

struct StudioView: View {
    @Environment(PawkeeStore.self) private var store
    @State private var selectedStyle: PetCharacterStyle = .photorealistic
    @State private var selectedLayout: SpriteSheetLayout = .grid4x3
    @State private var petName: String = "My Pet"
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var selectedSinglePhotoItem: PhotosPickerItem?
    @State private var showFileImporter = false
    @State private var copiedPrompt = false
    @State private var renamingPetID: UUID?
    @State private var renameDraft: String = ""
    @State private var previewingProfile: PetProfile?
    @FocusState private var isRenameFocused: Bool

    private static let orderedLayouts: [SpriteSheetLayout] = [.grid4x3, .grid4x2, .grid3x2, .grid2x2]

    private var layoutShortLabel: String {
        "\(selectedLayout.columns)×\(selectedLayout.rows)"
    }

    var body: some View {
        let shortLayout = layoutShortLabel
        NavigationStack {
            List {
                Section {
                    TextField("Pet Name", text: $petName)

                    PhotosPicker(selection: $selectedSinglePhotoItem, matching: .images) {
                        Label("Quick 1-Photo Import", systemImage: "sparkles.rectangle.stack")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                } header: {
                    Text("Instant 2-Second Onboarding")
                } footer: {
                    Text("Pick any single photo of your pet — Apple Vision removes the background locally in seconds.")
                }

                Section {
                    Picker("Style", selection: $selectedStyle) {
                        ForEach(PetCharacterStyle.allCases, id: \.self) { style in
                            Text(style.displayName).tag(style)
                        }
                    }

                    Picker("Grid Layout", selection: $selectedLayout) {
                        ForEach(Self.orderedLayouts) { layout in
                            Text(layout.displayName).tag(layout)
                        }
                    }

                    HStack(spacing: 10) {
                        Button {
                            copyPromptToClipboard()
                        } label: {
                            Label(
                                copiedPrompt ? "Copied!" : "Copy \(layoutShortLabel) Prompt",
                                systemImage: copiedPrompt ? "checkmark" : "doc.on.doc"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)

                        Menu("Open AI") {
                            Link("Gemini", destination: URL(string: "https://gemini.google.com/app")!)
                            Link("ChatGPT", destination: URL(string: "https://chatgpt.com")!)
                            Link("Claude", destination: URL(string: "https://claude.ai")!)
                        }
                        .buttonStyle(.bordered)
                    }

                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        Label("Import \(shortLayout) Sprite Sheet from Photos", systemImage: "photo.on.rectangle.angled")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)

                    Button {
                        showFileImporter = true
                    } label: {
                        Label("Import Image or .pawkee / .macpet / .winpet", systemImage: "folder.badge.plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    if store.isImporting {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(store.statusMessage ?? "Processing on-device with Apple Vision...")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if let msg = store.statusMessage {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(.green)
                    } else if let err = store.errorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("Multi-Pose Sprite Sheet Studio (100% Free & Offline)")
                } footer: {
                    Text("Zero API keys. Copy the \(layoutShortLabel) prompt, drop your pet's photo into Gemini / ChatGPT / Claude, then import the sprite sheet here.")
                }

                Section {
                    ForEach(store.profiles) { profile in
                        petRow(for: profile)
                            .swipeActions(edge: .trailing) {
                                if !profile.isBuiltIn {
                                    Button(role: .destructive) {
                                        if renamingPetID == profile.id {
                                            renamingPetID = nil
                                        }
                                        store.deletePet(profile.id)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }

                                    Button {
                                        beginRename(profile)
                                    } label: {
                                        Label("Rename", systemImage: "pencil")
                                    }
                                    .tint(.orange)
                                }
                            }
                    }
                } header: {
                    Text("My Pets (\(store.activeProfiles.count)/\(PetSettings.maxActivePets) Active)")
                } footer: {
                    Text("Toggle up to \(PetSettings.maxActivePets) pets to play together in the Playground at the same time.")
                }
            }
            .navigationTitle("Pawkee Studio")
            .sheet(item: $previewingProfile) { profile in
                PoseGallerySheet(profile: profile)
                    .environment(store)
            }
            .onChange(of: selectedSinglePhotoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        await store.importSinglePhoto(data: data, name: petName)
                    }
                    selectedSinglePhotoItem = nil
                }
            }
            .onChange(of: selectedPhotoItem) { _, item in
                guard let item else { return }
                let layout = selectedLayout
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        await store.importSpriteSheet(data: data, name: petName, layout: layout)
                    }
                    selectedPhotoItem = nil
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.image, .json, .data, .pawkeeArchive],
                allowsMultipleSelection: false
            ) { result in
                guard case .success(let urls) = result, let url = urls.first else { return }
                let secured = url.startAccessingSecurityScopedResource()
                defer { if secured { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url) else {
                    store.errorMessage = "Could not read the selected file."
                    return
                }
                let ext = url.pathExtension.lowercased()
                let layout = selectedLayout
                Task {
                    if ext == "pawkee" || ext == "macpet" || ext == "winpet" || ext == "browserpet" || ext == "json" {
                        await store.importArchive(data: data)
                    } else {
                        await store.importSpriteSheet(data: data, name: petName, layout: layout)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func petRow(for profile: PetProfile) -> some View {
        HStack(spacing: 12) {
            petThumbnail(for: profile)

            if renamingPetID == profile.id {
                HStack(spacing: 6) {
                    TextField("Pet Name", text: $renameDraft)
                        .textFieldStyle(.roundedBorder)
                        .focused($isRenameFocused)
                        .onSubmit {
                            commitRename(for: profile)
                        }

                    Button {
                        commitRename(for: profile)
                    } label: {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                    .buttonStyle(.plain)

                    Button {
                        renamingPetID = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name)
                        .font(.headline)
                    Text(poseSubtitle(for: profile))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if !profile.isBuiltIn {
                    Button {
                        previewingProfile = profile
                    } label: {
                        Image(systemName: "square.grid.2x2")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Preview Poses")

                    Button {
                        beginRename(profile)
                    } label: {
                        Image(systemName: "pencil")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Rename Pet")

                    ShareLink(
                        item: PawkeeArchiveTransferable(profile: profile, store: store),
                        preview: SharePreview("\(profile.name).pawkee", image: Image(systemName: "pawprint.fill"))
                    ) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Share .pawkee Archive")
                }

                let isActive = store.isPetActive(profile.id)
                let canAddMore = store.activeProfiles.count < PetSettings.maxActivePets
                Button {
                    store.toggleActivePet(profile.id)
                } label: {
                    if isActive {
                        Label("Active", systemImage: "checkmark")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.accentColor.opacity(0.18), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    } else {
                        Text(canAddMore ? "Add" : "Max \(PetSettings.maxActivePets)")
                            .font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(.bordered)
                .tint(isActive ? .accentColor : .secondary)
                .disabled((!isActive && !canAddMore) || (isActive && store.activeProfiles.count <= 1))
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func petThumbnail(for profile: PetProfile) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.secondary.opacity(0.12))
            if profile.isBuiltIn {
                Text(builtInEmoji(for: profile.id))
                    .font(.title2)
            } else if let cg = store.cgImage(for: profile, pose: .idle) {
                Image(decorative: cg, scale: 1.0)
                    .resizable()
                    .scaledToFit()
                    .padding(4)
            } else {
                Image(systemName: "pawprint.fill")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 46, height: 46)
    }

    private func builtInEmoji(for id: UUID) -> String {
        switch id {
        case PetProfile.builtInBiscuitID: return "🐶"
        case PetProfile.builtInPipID: return "🐦"
        default: return "🐱"
        }
    }

    private func poseSubtitle(for profile: PetProfile) -> String {
        if profile.isBuiltIn {
            switch profile.id {
            case PetProfile.builtInBiscuitID: return "Built-in Pup"
            case PetProfile.builtInPipID: return "Built-in Bird"
            default: return "Built-in Cat"
            }
        }
        if let count = profile.poseFileNames?.count, count > 0 {
            return "\(count) animated poses"
        }
        return "Single Photo Cutout"
    }

    private func beginRename(_ profile: PetProfile) {
        renamingPetID = profile.id
        renameDraft = profile.name
        isRenameFocused = true
    }

    private func commitRename(for profile: PetProfile) {
        store.renamePet(id: profile.id, to: renameDraft)
        renamingPetID = nil
        isRenameFocused = false
    }

    private func copyPromptToClipboard() {
        let prompt = SpriteSheetPromptBuilder.prompt(style: selectedStyle, layout: selectedLayout)
        #if os(iOS)
        UIPasteboard.general.string = prompt
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(prompt, forType: .string)
        #endif
        copiedPrompt = true
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            copiedPrompt = false
        }
    }
}

private struct PoseGallerySheet: View {
    @Environment(PawkeeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let profile: PetProfile

    private let columns = [
        GridItem(.adaptive(minimum: 96, maximum: 140), spacing: 12)
    ]

    private var availablePoses: [PetPose] {
        PetPose.allCases.filter { profile.fileName(for: $0) != nil }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if !availablePoses.isEmpty {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(availablePoses) { pose in
                            VStack(spacing: 6) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color.secondary.opacity(0.12))
                                    if let cg = store.cgImage(for: profile, pose: pose) {
                                        Image(decorative: cg, scale: 1.0)
                                            .resizable()
                                            .scaledToFit()
                                            .padding(8)
                                    }
                                }
                                .frame(height: 96)

                                Text(pose.displayName)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding()
                } else if let cg = store.cgImage(for: profile, pose: .idle) {
                    VStack(spacing: 12) {
                        Image(decorative: cg, scale: 1.0)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 220, maxHeight: 220)
                            .padding()
                            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
                        Text("Single-Photo Cutout")
                            .font(.headline)
                        Text("This pet uses a single transparent cutout across all animations.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(24)
                }
            }
            .navigationTitle(profile.name)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if !profile.isBuiltIn {
                    ToolbarItem(placement: .automatic) {
                        ShareLink(
                            item: PawkeeArchiveTransferable(profile: profile, store: store),
                            preview: SharePreview("\(profile.name).pawkee", image: Image(systemName: "pawprint.fill"))
                        ) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }
}
