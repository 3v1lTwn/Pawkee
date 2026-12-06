import PawkeeCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct StudioView: View {
    @Environment(PawkeeStore.self) private var store
    @State private var selectedStyle: PetCharacterStyle = .photorealistic
    @State private var petName: String = "My Pet"
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showFileImporter = false
    @State private var copiedPrompt = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Style", selection: $selectedStyle) {
                        ForEach(PetCharacterStyle.allCases, id: \.self) { style in
                            Text(style.displayName).tag(style)
                        }
                    }

                    TextField("Pet Name", text: $petName)

                    HStack(spacing: 10) {
                        Button {
                            copyPromptToClipboard()
                        } label: {
                            Label(copiedPrompt ? "Copied!" : "Copy 4×3 Prompt", systemImage: copiedPrompt ? "checkmark" : "doc.on.doc")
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
                        Label("Import 4×3 Sprite Sheet from Photos", systemImage: "photo.on.rectangle.angled")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)

                    Button {
                        showFileImporter = true
                    } label: {
                        Label("Import Image or .pawkee / .macpet File", systemImage: "folder.badge.plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    if store.isImporting {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Slicing 12 poses on-device with Apple Vision...")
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
                    Text("Create Your Animated Pet (100% Free & Offline)")
                } footer: {
                    Text("Zero API keys. Copy the prompt, drop your pet's photo into Gemini / ChatGPT / Claude, then import the 4×3 sprite sheet here.")
                }

                Section("My Pets") {
                    ForEach(store.profiles) { profile in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.name)
                                    .font(.headline)
                                Text(profile.isBuiltIn ? "Built-in Cat" : "\(max(1, profile.poseFileNames?.count ?? 0)) animated poses")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if store.settings.selectedPetID == profile.id {
                                Text("Active")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(Color.accentColor.opacity(0.18), in: Capsule())
                                    .foregroundStyle(Color.accentColor)
                            } else {
                                Button("Select") {
                                    store.selectPet(profile.id)
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            if !profile.isBuiltIn {
                                Button(role: .destructive) {
                                    store.deletePet(profile.id)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Pawkee Studio")
            .onChange(of: selectedPhotoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        await store.importSpriteSheet(data: data, name: petName)
                    }
                    selectedPhotoItem = nil
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.image, .json, .data],
                allowsMultipleSelection: false
            ) { result in
                guard case .success(let urls) = result, let url = urls.first else { return }
                let secured = url.startAccessingSecurityScopedResource()
                defer { if secured { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url) else { return }
                let ext = url.pathExtension.lowercased()
                Task {
                    if ext == "pawkee" || ext == "macpet" || ext == "winpet" || ext == "browserpet" || ext == "json" {
                        await store.importArchive(data: data)
                    } else {
                        await store.importSpriteSheet(data: data, name: petName)
                    }
                }
            }
        }
    }

    private func copyPromptToClipboard() {
        let prompt = SpriteSheetPromptBuilder.prompt(style: selectedStyle, layout: .grid4x3)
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
