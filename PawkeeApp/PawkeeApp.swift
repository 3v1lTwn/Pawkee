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
        }
        .defaultSize(width: 920, height: 640)

        MenuBarExtra("Pawkee", systemImage: "pawprint.fill") {
            Text("Active Pet: \(store.selectedProfile.name)")
            Divider()
            ForEach(store.profiles) { profile in
                Button {
                    store.selectPet(profile.id)
                } label: {
                    if store.settings.selectedPetID == profile.id {
                        Label(profile.name, systemImage: "checkmark")
                    } else {
                        Text(profile.name)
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
        }
        #endif
    }
}

struct RootTabView: View {
    var body: some View {
        TabView {
            PlaygroundView()
                .tabItem {
                    Label("Playground", systemImage: "pawprint.fill")
                }

            StudioView()
                .tabItem {
                    Label("Studio", systemImage: "wand.and.stars")
                }

            SettingsView()
                .tabItem {
                    Label("Settings", systemImage: "slider.horizontal.3")
                }
        }
    }
}
