import SwiftUI

struct MarketplaceEntry: View {
    @AppStorage("swapExperience") private var experience = ""
    @AppStorage("swapMarketplaceEndpoint") private var savedEndpoint = ""
    @State private var endpoint = ""
    @State private var inputError: String?

    private var launchEndpoint: String? { UserDefaults.standard.string(forKey: "swapServerURL") }

    var body: some View {
        if experience == "marketplace", let url = Self.serverURL(launchEndpoint ?? savedEndpoint) {
            MarketplaceSession(url: url, exit: { experience = "" })
                .id(url)
        } else {
            MarketPage(title: nil) {
                MarketWordmark()
                Text("Give something. Get something you’ll use.")
                    .font(.rounded(36, .heavy, relativeTo: .largeTitle))
                    .accessibilityAddTraits(.isHeader)
                Text("Offer an item, choose what you’d take, and SWAP looks for a trade everyone can agree to.")
                    .foregroundStyle(Color.stone)
                    .fixedSize(horizontal: false, vertical: true)
                MarketCard {
                    MarketHeading(title: "Join your group")
                    Text("Enter the marketplace address your organiser shared with you.")
                        .foregroundStyle(Color.stone)
                    Text("Marketplace address")
                        .font(.subheadline.weight(.semibold))
                    TextField("https://…", text: $endpoint)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .marketField()
                        .accessibilityIdentifier("marketplace-server")
                    if let inputError { Text(inputError).foregroundStyle(Color.clay) }
                    Button("Connect", action: chooseMarketplace)
                        .buttonStyle(FirstRunButtonStyle())
                }
                MarketCard {
                    MarketHeading(title: "Just looking around?")
                    Text("Try a practice swap with labelled test participants. You can join your group from Profile when you’re ready.")
                        .foregroundStyle(Color.stone)
                    Button("Try the offline demo") { experience = "demo" }
                        .buttonStyle(FirstRunButtonStyle(kind: .secondary))
                }
            }
            .onAppear {
                let defaultEndpoint = savedEndpoint
                #if targetEnvironment(simulator)
                endpoint = defaultEndpoint.isEmpty ? "http://localhost:8787" : defaultEndpoint
                #else
                endpoint = defaultEndpoint
                #endif
                if let launchEndpoint, Self.serverURL(launchEndpoint) != nil {
                    experience = "marketplace"
                }
            }
        }
    }

    private func chooseMarketplace() {
        guard let url = Self.serverURL(endpoint) else {
            inputError = "Check the marketplace address. It should start with https://. Ask your organiser if you need the link."
            return
        }
        savedEndpoint = url.absoluteString
        experience = "marketplace"
    }

    private static func serverURL(_ input: String) -> URL? {
        guard let url = URLComponents(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = url.host?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil else { return nil }
        if url.scheme?.lowercased() == "https" { return url.url }
        #if targetEnvironment(simulator)
        if url.scheme?.lowercased() == "http", ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host) { return url.url }
        #endif
        return nil
    }
}

private struct MarketplaceSession: View {
    @State private var store: MarketplaceStore
    @State private var name = ""
    @State private var restoring = true
    @State private var connecting = false
    @State private var failure: String?
    let exit: () -> Void

    init(url: URL, exit: @escaping () -> Void) {
        _store = State(initialValue: MarketplaceStore(baseURL: url))
        self.exit = exit
    }

    var body: some View {
        Group {
            if store.isConnected && !restoring && !connecting {
                MarketplaceTabs(exit: exit)
                    .environment(store)
                    .task { await store.poll() }
            } else {
                MarketPage(title: nil) {
                    MarketWordmark()
                    Text("Join the loop")
                        .font(.rounded(42, .heavy, relativeTo: .largeTitle))
                        .accessibilityAddTraits(.isHeader)
                    MarketCard {
                        MarketHeading(title: "What should traders call you?")
                        Text("This name appears beside your items and swaps.")
                            .foregroundStyle(Color.stone)
                        TextField("Your name", text: $name)
                            .textContentType(.nickname)
                            .marketField()
                            .accessibilityIdentifier("marketplace-name")
                        if let failure { Text(failure).foregroundStyle(Color.clay) }
                        Button(restoring || connecting ? "Connecting…" : "Join marketplace") {
                            Task { await join() }
                        }
                        .buttonStyle(FirstRunButtonStyle())
                        .disabled(restoring || connecting || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.count > 40)
                    }
                    Button("Change server", action: exit)
                        .buttonStyle(FirstRunButtonStyle(kind: .secondary))
                }
            }
        }
        .task {
            defer { restoring = false }
            do { try await store.restoreSession() }
            catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }

    private func join() async {
        connecting = true
        failure = nil
        defer { connecting = false }
        do { try await store.connect(displayName: name.trimmingCharacters(in: .whitespacesAndNewlines)) }
        catch { failure = error.localizedDescription }
    }
}
