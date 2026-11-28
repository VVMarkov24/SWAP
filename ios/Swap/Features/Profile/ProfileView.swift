import SwiftUI
import SwapCore

struct ProfileView: View {
    @Environment(SwapStore.self) private var store
    @Environment(SwapIntelligence.self) private var ai
    @Environment(\.dismiss) private var dismiss
    @AppStorage("swapExperience") private var experience = ""
    @State private var name = ""
    @State private var confirmReset = false

    var body: some View {
        @Bindable var store = store
        @Bindable var ai = ai
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: Space.m) {
                        Avatar(participant: store.me, isMe: true, size: 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.me?.name ?? "")
                                .font(.serif(.title2))
                                .foregroundStyle(Color.ink)
                            Text(store.community)
                                .font(.subheadline)
                                .foregroundStyle(Color.stone)
                        }
                    }
                    .padding(.vertical, 6)
                    LabeledContent("Display name") {
                        TextField("Display name", text: $name)
                            .multilineTextAlignment(.trailing)
                            .submitLabel(.done)
                            .onSubmit(saveName)
                    }
                }

                Section {
                    Picker("Community", selection: $store.community) {
                        ForEach(Communities.all, id: \.self) { Text($0).tag($0) }
                    }
                    Toggle("Test community", isOn: $store.simulateTestParticipants)
                        .tint(.emerald)
                } header: {
                    Text("Community")
                } footer: {
                    Text("The test community has 14 test participants, always labelled as such. Their answers are simulated on this device. Turning this off keeps them out of new matches; swaps already in progress still finish. Switch to the marketplace to trade through your connected server.")
                }

                Section {
                    Toggle("Use on-device AI", isOn: $ai.allowOnDeviceModel)
                        .tint(.emerald)
                    LabeledContent("Status", value: ai.statusLabel)
                } header: {
                    Text("Intelligence")
                } footer: {
                    Text("Everything runs on this iPhone. AI only suggests; you confirm every fact and every pick.")
                }

                Section {
                    if store.myActiveProposal?.status == .awaiting {
                        Button("Skip ahead 10 minutes") { store.fastForward(600) }
                            .foregroundStyle(Color.emerald)
                    }
                    Button("Reset demo data", role: .destructive) { confirmReset = true }
                } header: {
                    Text("Demo")
                } footer: {
                    Text("Skip ahead lets the current offer expire. Reset restores the seeded community and clears your item, wants and swap history. It does not undo anything handed over in real life.")
                }

                Section {
                    Button("Switch to marketplace") {
                        saveName()
                        experience = "marketplace"
                        dismiss()
                    }
                    .foregroundStyle(Color.emerald)
                }

                Section {
                    LabeledContent("Matching", value: "On this device")
                    LabeledContent("Largest loop", value: "\(SwapStore.maxCycleLength) people")
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")
                }
            }
            .scrollContentBackground(.hidden)
            .glowBackground(0.6)
            .navigationTitle("Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { saveName(); dismiss() }
                }
            }
            .onAppear { name = store.me?.name ?? "" }
            .confirmationDialog("Reset demo data?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Reset", role: .destructive) {
                    store.resetDemo()
                    Haptics.warning()
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your item, wants and swap history on this device are cleared. Your name stays.")
            }
        }
    }

    private func saveName() {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != store.me?.name else { return }
        store.onboard(name: clean, community: store.community)
    }
}
