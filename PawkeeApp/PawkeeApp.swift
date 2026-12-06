import PawkeeCore
import SwiftUI

@main
struct PawkeeApp: App {
    @State private var store = PawkeeStore()

    var body: some Scene {
        #if os(macOS)
        WindowGroup {
            RootTabView()
                .environment(store)
                .onOpenURL { url in
                    handleIncomingURL(url)
                }
        }
        .defaultSize(width: 920, height: 640)

        MenuBarExtra("Pawkee", systemImage: "pawprint.fill") {
            let activeNames = store.activeProfiles.map(\.name).joined(separator: ", ")
            Text("Active: \(activeNames)")
            Divider()
            Button("Throw Ball 🎾") {
                store.selectedTab = .playground
                store.pendingToySpawn = .ball
            }
            Button("Drop Treat 🦴") {
                store.selectedTab = .playground
                store.pendingToySpawn = .treat
            }
            Button("Toggle Nap / Wake 💤") {
                store.selectedTab = .playground
                store.pendingToggleSleep = true
            }
            Divider()
            let activeList = store.activeProfiles
            let inactiveList = store.profiles.filter { !store.isPetActive($0.id) }
            let isFull = activeList.count >= PetSettings.maxActivePets
            Text("Playground Pets (\(activeList.count)/\(PetSettings.maxActivePets))")
            ForEach(activeList) { profile in
                let isPrimary = profile.id == store.selectedProfile.id
                Button {
                    store.toggleActivePet(profile.id)
                } label: {
                    Label(isPrimary ? "\(profile.name) ★" : profile.name, systemImage: "checkmark")
                }
                .disabled(activeList.count <= 1)
            }
            if !inactiveList.isEmpty {
                if isFull {
                    Text("Max \(PetSettings.maxActivePets) active — select below to swap")
                }
                if inactiveList.count > 5 {
                    Menu(isFull ? "Swap Pet (\(inactiveList.count))..." : "Add Pet (\(inactiveList.count))...") {
                        ForEach(inactiveList) { profile in
                            Button(profile.name) {
                                if isFull {
                                    store.selectPet(profile.id)
                                } else {
                                    store.toggleActivePet(profile.id)
                                }
                            }
                        }
                    }
                } else {
                    ForEach(inactiveList) { profile in
                        Button(isFull ? "Swap in \(profile.name)" : "Add \(profile.name)") {
                            if isFull {
                                store.selectPet(profile.id)
                            } else {
                                store.toggleActivePet(profile.id)
                            }
                        }
                    }
                }
            }
            Divider()
            Button("Quit Pawkee") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        #else
        WindowGroup {
            RootTabView()
                .environment(store)
                .onOpenURL { url in
                    handleIncomingURL(url)
                }
        }
        #endif
    }

    @MainActor
    private func handleIncomingURL(_ url: URL) {
        if url.scheme?.lowercased() == "pawkee" {
            handleDeepLink(url)
            return
        }

        if url.isFileURL {
            let ext = url.pathExtension.lowercased()
            guard ["pawkee", "macpet", "winpet", "browserpet", "json"].contains(ext) else { return }
            let secured = url.startAccessingSecurityScopedResource()
            defer {
                if secured {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            guard let data = try? Data(contentsOf: url) else {
                store.errorMessage = "Could not read the selected pet archive."
                store.selectedTab = .studio
                return
            }
            Task { @MainActor in
                await store.importArchive(data: data)
                if store.errorMessage == nil {
                    store.selectedTab = .playground
                } else {
                    store.selectedTab = .studio
                }
            }
        }
    }

    @MainActor
    private func handleDeepLink(_ url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        let route = (components.host ?? "").lowercased()
        let path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let target = route.isEmpty ? path : route

        switch target {
        case "play", "playground", "":
            store.selectedTab = .playground
            if let toyValue = components.queryItems?.first(where: { $0.name.lowercased() == "toy" })?.value?.lowercased() {
                switch toyValue {
                case "ball":
                    store.pendingToySpawn = .ball
                case "treat":
                    store.pendingToySpawn = .treat
                default:
                    break
                }
            }
        case "studio":
            store.selectedTab = .studio
        case "settings":
            store.selectedTab = .settings
        default:
            store.selectedTab = .playground
        }
    }
}

struct RootTabView: View {
    @Environment(PawkeeStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var bindableStore = store
        TabView(selection: $bindableStore.selectedTab) {
            PlaygroundView()
                .tabItem {
                    Label("Playground", systemImage: "pawprint.fill")
                }
                .tag(PawkeeTab.playground)

            StudioView()
                .tabItem {
                    Label("Studio", systemImage: "wand.and.stars")
                }
                .tag(PawkeeTab.studio)

            SettingsView()
                .tabItem {
                    Label("Settings", systemImage: "slider.horizontal.3")
                }
                .tag(PawkeeTab.settings)
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                store.refreshCareStateForElapsedTime()
            } else if newPhase == .background {
                store.reloadWidgetTimelines()
            }
        }
    }
}
