import SwiftUI

struct MarketplaceEntry: View {
    @AppStorage("swapExperience") private var experience = ""
    @AppStorage("swapMarketplaceEndpoint") private var savedEndpoint = ""
    @State private var endpoint = ""
    @State private var inputError: String?
    @State private var developerSettings = false

    private var launchEndpoint: String? {
        #if DEBUG
        return UserDefaults.standard.string(forKey: "swapServerURL")
        #else
        return nil
        #endif
    }
    private var configuredEndpoint: String {
        Bundle.main.object(forInfoDictionaryKey: "SWAPMarketplaceURL") as? String ?? ""
    }
    private var resolvedURL: URL? {
        #if DEBUG
        if let override = Self.serverURL(launchEndpoint ?? savedEndpoint) { return override }
        #endif
        return Self.serverURL(configuredEndpoint)
    }

    var body: some View {
        if experience == "marketplace", let url = resolvedURL {
            MarketplaceSession(url: url, exit: { experience = "" })
                .id(url)
        } else {
            MarketPage(title: nil) {
                MarketWordmark()
                    .onLongPressGesture(minimumDuration: 2) {
                        #if DEBUG
                        endpoint = launchEndpoint ?? savedEndpoint
                        developerSettings = true
                        #endif
                    }
                Text("Find something you’ll use.")
                    .font(.rounded(36, .heavy, relativeTo: .largeTitle))
                    .accessibilityAddTraits(.isHeader)
                Text("Choose what you’d like, add something you’d give, and SWAP looks for a trade everyone can agree to.")
                    .foregroundStyle(Color.stone)
                    .fixedSize(horizontal: false, vertical: true)
                if resolvedURL != nil {
                    Button("Find items") { experience = "marketplace" }
                        .buttonStyle(FirstRunButtonStyle())
                } else {
                    MarketCard {
                        MarketHeading(title: "Your marketplace is getting ready")
                        Text("You can explore a practice swap while your group’s marketplace is being set up.")
                            .foregroundStyle(Color.stone)
                    }
                }
                Button("Try a practice swap") { experience = "demo" }
                    .buttonStyle(FirstRunButtonStyle(kind: .secondary))
                Text("Practice swaps use labelled test participants.")
                    .font(.footnote).foregroundStyle(Color.stone)
            }
            .onAppear {
                if let launchEndpoint, Self.serverURL(launchEndpoint) != nil { experience = "marketplace" }
            }
            #if DEBUG
            .sheet(isPresented: $developerSettings) {
                NavigationStack {
                    MarketPage(title: "Developer settings") {
                        TextField("Marketplace URL", text: $endpoint)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .marketField().accessibilityIdentifier("marketplace-server")
                        if let inputError { Text(inputError).foregroundStyle(Color.clay) }
                        Button("Connect") {
                            guard let url = Self.serverURL(endpoint) else {
                                inputError = "Enter a valid HTTPS marketplace address."
                                return
                            }
                            savedEndpoint = url.absoluteString
                            developerSettings = false
                            experience = "marketplace"
                        }
                        .buttonStyle(FirstRunButtonStyle())
                    }
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { developerSettings = false } } }
                }
            }
            #endif
        }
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
    @Environment(\.scenePhase) private var scenePhase
    @State private var store: MarketplaceStore
    @State private var name = ""
    @State private var restoring = true
    @State private var connecting = false
    @State private var failure: String?
    let exit: () -> Void

    init(url: URL, exit: @escaping () -> Void) {
        UserDefaults.standard.set(url.absoluteString, forKey: "swapMarketplaceEndpoint")
        _store = State(initialValue: MarketplaceStore(baseURL: url))
        self.exit = exit
    }

    var body: some View {
        Group {
            if store.isConnected && !restoring && !connecting {
                MarketplaceTabs(exit: exit)
                    .environment(store)
                    .task {
                        MarketplaceBackgroundRefresh.shared.attach(store)
                        await store.refreshForActivation()
                        await store.poll()
                    }
                    .onChange(of: scenePhase) { _, phase in
                        if phase == .active {
                            MarketplaceBackgroundRefresh.shared.attach(store)
                            Task { await store.refreshForActivation() }
                        } else if phase == .background {
                            MarketplaceBackgroundRefresh.shared.scheduleNextRefresh()
                        }
                    }
            } else {
                MarketPage(title: nil) {
                    MarketWordmark()
                    Text("Join the loop")
                        .font(.rounded(42, .heavy, relativeTo: .largeTitle))
                        .accessibilityAddTraits(.isHeader)
                    if store.accountDeletion?.status == "pending" {
                        MarketCard {
                            MarketHeading(title: "Account deletion pending")
                            Text("We’re resolving your remaining deliveries. Your deletion request is saved on this device.")
                                .foregroundStyle(Color.stone)
                            if let failure { Text(failure).foregroundStyle(Color.clay) }
                            Button(connecting ? "Checking…" : "Check deletion status") {
                                connecting = true
                                failure = nil
                                Task {
                                    defer { connecting = false }
                                    do { try await store.refreshDeletionStatus() }
                                    catch { failure = error.localizedDescription }
                                }
                            }
                            .buttonStyle(FirstRunButtonStyle())
                            .disabled(restoring || connecting)
                        }
                    } else {
                    if store.accountDeletion?.status == "completed" {
                        MarketCard {
                            MarketHeading(title: "Account deleted")
                            Text("Your account has been deleted. You can create a new account when you’re ready.")
                                .foregroundStyle(Color.stone)
                        }
                    }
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
                    }
                    Button("Back", action: exit)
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
