import PawkeeCore
import SwiftUI

struct SettingsView: View {
    @Environment(PawkeeStore.self) private var store

    var body: some View {
        @Bindable var bindableStore = store
        NavigationStack {
            Form {
                Section("Appearance & Motion") {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Pet Size")
                            Spacer()
                            Text("\(Int(bindableStore.settings.petSize)) pt")
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $bindableStore.settings.petSize, in: 64...240, step: 4)
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Walking Speed")
                            Spacer()
                            Text("\(Int(bindableStore.settings.movementSpeed)) pt/s")
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $bindableStore.settings.movementSpeed, in: 30...300, step: 10)
                    }

                    Picker("Behavior Mode", selection: $bindableStore.settings.behaviorMode) {
                        Text("Roam Freely").tag(PetBehaviorMode.roam)
                        Text("Follow Touch / Mouse").tag(PetBehaviorMode.followMouse)
                        Text("Stay Put").tag(PetBehaviorMode.stayPut)
                    }
                }

                Section("Living Mode & Effects") {
                    Toggle("Living Mode (Autonomous Climbing)", isOn: Binding(
                        get: { store.settings.isAutonomousLivingEnabled },
                        set: { store.settings.autonomousLivingMode = $0 }
                    ))
                    Toggle("Perch on Shelves / Windows", isOn: Binding(
                        get: { store.settings.isPerchOnWindowsEnabled },
                        set: { store.settings.perchOnWindows = $0 }
                    ))
                    Toggle("Show Hearts & Sleep Particles", isOn: $bindableStore.settings.showParticles)
                    Toggle("Sound Effects", isOn: Binding(
                        get: { store.settings.isSoundEffectsEnabled },
                        set: { store.settings.soundEffectsEnabled = $0 }
                    ))
                    Toggle("Haptic Feedback", isOn: Binding(
                        get: { store.settings.isHapticsEnabled },
                        set: { store.settings.enableHaptics = $0 }
                    ))
                    #if os(iOS)
                    Toggle("Tilt Gravity & Shake-to-Play", isOn: Binding(
                        get: { store.settings.isMotionPhysicsEnabled },
                        set: { store.settings.motionPhysicsEnabled = $0 }
                    ))
                    #endif
                }

                Section {
                    LabeledContent("Privacy", value: "100% Offline · Zero API Keys")
                    LabeledContent("Platforms", value: "iPhone · iPad · Mac")
                    LabeledContent("Compatible Packs", value: ".pawkee · .macpet · .winpet")
                } header: {
                    Text("About Pawkee")
                } footer: {
                    Text("Dynamic Island Live Activity displays your custom pet photo directly on-device. Home Screen Widget custom-photo syncing requires an Apple App Groups entitlement (free Personal Team builds display Mochi in the Home Screen Widget).")
                }
            }
            .navigationTitle("Settings")
            .onChange(of: store.settings) { _, _ in
                store.saveSettings()
            }
        }
    }
}
