import Foundation

struct MarketplaceAPIError: LocalizedError, Sendable {
    let status: Int
    let code: String
    let message: String
    var errorDescription: String? { message }
}

private struct MarketplaceEmptyBody: Encodable {}

@MainActor
final class MarketplaceClient {
    let baseURL: URL
    private let session: URLSession
    private let tokenStore: any MarketplaceTokenStore
    private let deletionReceiptStore: any MarketplaceTokenStore
    private var token: String?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(baseURL: URL, session: URLSession = .shared, tokenStore: any MarketplaceTokenStore = MarketplaceKeychainTokenStore(),
         deletionReceiptStore: any MarketplaceTokenStore = MarketplaceKeychainTokenStore(service: "bg.claudex.swap.account-deletion")) {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        components.query = nil
        components.fragment = nil
        components.user = nil
        components.password = nil
        components.path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !components.path.isEmpty { components.path = "/" + components.path }
        self.baseURL = components.url!
        self.session = session
        self.tokenStore = tokenStore
        self.deletionReceiptStore = deletionReceiptStore
    }

    func restoreSession() async throws -> MarketplaceTrader? {
        token = try tokenStore.load(endpoint: baseURL)
        guard token != nil else { return nil }
        let restoringToken = token
        do { return try await me() }
        catch let error as MarketplaceAPIError where error.status == 401 {
            guard token == restoringToken,
                  try tokenStore.load(endpoint: baseURL) == restoringToken else { throw CancellationError() }
            try signOut()
            throw error
        }
    }

    func restoreSavedToken() throws -> Bool {
        token = try tokenStore.load(endpoint: baseURL)
        return token != nil
    }

    func connect(displayName: String? = nil) async throws -> MarketplaceTrader {
        if token != nil { return try await me() }
        if let existing = try await restoreSession() { return existing }
        struct AuthInput: Encodable { let displayName: String? }
        struct AuthResult: Decodable { let trader: MarketplaceTrader; let token: String }
        let result: AuthResult = try await send("POST", "/auth/device", body: AuthInput(displayName: displayName), authenticated: false)
        try tokenStore.save(result.token, endpoint: baseURL)
        token = result.token
        return result.trader
    }

    func signOut() throws {
        token = nil
        try tokenStore.remove(endpoint: baseURL)
    }

    func deleteAccount() async throws -> MarketplaceAccountDeletion {
        let (data, response) = try await session.data(for: request("DELETE", "/me"))
        try validate(data: data, response: response)
        if (response as? HTTPURLResponse)?.statusCode == 204 { return .completed }
        let result = try decoder.decode(MarketplaceAccountDeletion.self, from: data)
        guard result.status == "pending", let path = result.statusUrl, Self.validDeletionPath(path) else {
            throw MarketplaceAPIError(status: 0, code: "invalid_deletion_receipt", message: "The deletion request needs attention. Please contact your marketplace support.")
        }
        return result
    }

    func storedDeletionReceipt() throws -> MarketplaceAccountDeletion? {
        guard let encoded = try deletionReceiptStore.load(endpoint: baseURL), let data = encoded.data(using: .utf8) else { return nil }
        let receipt = try decoder.decode(MarketplaceAccountDeletion.self, from: data)
        guard let path = receipt.statusUrl, Self.validDeletionPath(path) else { return nil }
        return receipt
    }

    func saveDeletionReceipt(_ receipt: MarketplaceAccountDeletion) throws {
        let encoded = try encoder.encode(receipt)
        guard let string = String(data: encoded, encoding: .utf8) else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
        try deletionReceiptStore.save(string, endpoint: baseURL)
    }

    func clearDeletionReceipt() throws { try deletionReceiptStore.remove(endpoint: baseURL) }

    func deletionStatus(_ receipt: MarketplaceAccountDeletion) async throws -> MarketplaceAccountDeletion {
        guard let path = receipt.statusUrl, Self.validDeletionPath(path) else {
            throw MarketplaceAPIError(status: 0, code: "invalid_deletion_receipt", message: "The saved deletion status is unavailable.")
        }
        return try await decode(request("GET", path, authenticated: false))
    }

    private static func validDeletionPath(_ path: String) -> Bool {
        path.range(of: "^/account-deletions/[A-Za-z0-9_-]{16,256}$", options: .regularExpression) != nil
    }

    func reportSafety(_ target: MarketplaceSafetyTarget, reason: String) async throws {
        struct Input: Encodable { let reason: String }
        let path: String
        switch target {
        case .listing(let id, _): path = "/listings/\(id)/reports"
        case .trader(let trader): path = "/traders/\(trader.id)/reports"
        }
        var request = try request("POST", path)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(Input(reason: reason))
        let (data, response) = try await session.data(for: request)
        try validate(data: data, response: response)
    }

    func blockTrader(id: String) async throws {
        var request = try request("PUT", "/me/blocks/\(id)")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(MarketplaceEmptyBody())
        let (data, response) = try await session.data(for: request)
        try validate(data: data, response: response)
    }

    func me() async throws -> MarketplaceTrader { try await get("/me") }
    func myListings() async throws -> [MarketplaceListing] {
        let page: MarketplacePage<MarketplaceListing> = try await get("/me/listings")
        return page.items
    }
    func listing(id: String) async throws -> MarketplaceListing { try await get("/listings/\(id)") }
    func discover(cursor: String? = nil, query: String? = nil, category: String? = nil) async throws -> MarketplacePage<MarketplaceListing> {
        var queryItems = [URLQueryItem(name: "limit", value: "50")]
        if let cursor { queryItems.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let query, !query.isEmpty { queryItems.append(URLQueryItem(name: "q", value: query)) }
        if let category, !category.isEmpty { queryItems.append(URLQueryItem(name: "category", value: category)) }
        return try await get("/listings", query: queryItems)
    }
    func createListing(_ input: MarketplaceListingInput) async throws -> MarketplaceListing {
        try await send("POST", "/listings", body: input)
    }
    func updateListing(id: String, input: MarketplaceListingInput) async throws -> MarketplaceListing {
        // PATCH distinguishes clearing an optional field with null from leaving it unchanged.
        var object = try JSONSerialization.jsonObject(with: encoder.encode(input)) as! [String: Any]
        for key in ["brand", "model", "purchasePrice", "purchaseDate", "usageMonths", "locale", "marketCountry"] where object[key] == nil {
            object[key] = NSNull()
        }
        var request = try request("PATCH", "/listings/\(id)")
        request.httpBody = try JSONSerialization.data(withJSONObject: object)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try await decode(request)
    }
    func submitListing(id: String) async throws -> MarketplaceListing { try await post("/listings/\(id)/submit") }
    func rejectListing(id: String) async throws -> MarketplaceListing { try await post("/listings/\(id)/reject") }
    func withdrawListing(id: String) async throws -> MarketplaceListing { try await post("/listings/\(id)/withdraw") }
    func approveListing(id: String, useSuggestedDescription: Bool = false, description: String? = nil) async throws -> MarketplaceListing {
        struct Input: Encodable { let useSuggestedDescription: Bool; let description: String? }
        return try await send("POST", "/listings/\(id)/approve", body: Input(useSuggestedDescription: useSuggestedDescription, description: description))
    }
    func accountWants() async throws -> MarketplaceWants { try await get("/me/wants") }
    func setAccountWants(likes: [String], request: String) async throws -> MarketplaceWants {
        try await send("PUT", "/me/wants", body: MarketplaceWants(likes: likes, request: request))
    }
    func interests() async throws -> [MarketplaceInterest] {
        let page: MarketplacePage<MarketplaceInterest> = try await get("/me/interests")
        return page.items
    }
    func courierSettings() async throws -> MarketplaceCourierSettings { try await get("/me/courier-profile") }
    func setCourierProfile(_ profile: MarketplaceCourierProfile) async throws -> MarketplaceCourierSettings {
        try await send("PUT", "/me/courier-profile", body: profile)
    }
    func publishListing(id: String) async throws -> MarketplaceListing { try await post("/listings/\(id)/publish") }
    func consentToSavedDelivery(offerID: String, termsVersion: String) async throws -> MarketplaceOffer {
        struct Input: Encodable { let termsVersion: String }
        return try await send("PUT", "/offers/\(offerID)/delivery/consent", body: Input(termsVersion: termsVersion))
    }
    func wants(listingID: String) async throws -> MarketplaceWants { try await get("/listings/\(listingID)/wants") }
    func setWants(listingID: String, likes: [String], request: String) async throws -> MarketplaceWants {
        try await send("PUT", "/listings/\(listingID)/wants", body: MarketplaceWants(likes: likes, request: request))
    }
    func reportValuation(listingID: String, reason: String, suggestedAmount: Double?) async throws {
        struct Input: Encodable {
            let reason: String
            let suggestedAmount: Double?
        }
        struct Accepted: Decodable {
            let id: String
            let status: String
        }
        let _: Accepted = try await send(
            "POST",
            "/listings/\(listingID)/valuation-reports",
            body: Input(reason: reason, suggestedAmount: suggestedAmount)
        )
    }
    func offers() async throws -> [MarketplaceOffer] {
        let page: MarketplacePage<MarketplaceOffer> = try await get("/me/offers")
        return page.items
    }
    func refreshOffers() async throws -> [MarketplaceOffer] {
        let page: MarketplacePage<MarketplaceOffer> = try await post("/me/offers/refresh")
        return page.items
    }
    func offer(id: String) async throws -> MarketplaceOffer { try await get("/offers/\(id)") }
    func acceptOffer(id: String) async throws -> MarketplaceOffer { try await post("/offers/\(id)/accept") }
    func declineOffer(id: String) async throws -> MarketplaceOffer { try await post("/offers/\(id)/decline") }
    func cancelOffer(id: String) async throws -> MarketplaceOffer { try await post("/offers/\(id)/cancel") }
    func setHandover(offerID: String, input: MarketplaceHandoverInput) async throws -> MarketplaceOffer {
        try await send("PUT", "/offers/\(offerID)/handover", body: input)
    }
    func consentToDelivery(offerID: String, input: MarketplaceDeliveryConsent) async throws -> MarketplaceOffer {
        try await send("PUT", "/offers/\(offerID)/delivery/consent", body: input)
    }
    func acknowledgeDelivery(offerID: String) async throws -> MarketplaceOffer {
        struct Input: Encodable {}
        return try await send("POST", "/offers/\(offerID)/delivery/acknowledge", body: Input())
    }
    func reportDeliveryProblem(offerID: String, message: String) async throws -> MarketplaceOffer {
        struct Input: Encodable { let message: String }
        return try await send("POST", "/offers/\(offerID)/delivery/problem", body: Input(message: message))
    }
    func confirmReceived(offerID: String, code: String) async throws -> MarketplaceOffer {
        struct Input: Encodable { let code: String }
        return try await send("POST", "/offers/\(offerID)/handover/receive", body: Input(code: code))
    }
    func notifications(after: Int = 0) async throws -> [MarketplaceNotification] {
        let page: MarketplacePage<MarketplaceNotification> = try await get("/me/notifications", query: [URLQueryItem(name: "after", value: String(after)), URLQueryItem(name: "limit", value: "200")])
        return page.items
    }
    func markNotificationsRead(upToID: Int) async throws {
        struct Input: Encodable { let upToId: Int }
        struct Result: Decodable { let updated: Int }
        let _: Result = try await send("POST", "/me/notifications/read", body: Input(upToId: upToID))
    }
    func deleteMedia(listingID: String, mediaID: String) async throws {
        let (data, response) = try await session.data(for: request("DELETE", "/listings/\(listingID)/media/\(mediaID)"))
        try validate(data: data, response: response)
    }
    func mediaRequest(path: String) throws -> URLRequest {
        guard path.hasPrefix("/media/"), !path.contains(".."), !path.contains("?") else {
            throw MarketplaceAPIError(status: 0, code: "invalid_media_path", message: "This media address is unavailable.")
        }
        return try request("GET", path)
    }
    func mediaData(path: String) async throws -> Data {
        let (data, response) = try await session.data(for: mediaRequest(path: path))
        try validate(data: data, response: response)
        return data
    }

    func uploadMedia(listingID: String, data: Data, filename: String, mimeType: String, kind: String,
                     sourceVideoID: String? = nil, atSeconds: Double? = nil) async throws -> MarketplaceMedia {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: file, options: .atomic)
        defer { try? FileManager.default.removeItem(at: file) }
        return try await uploadMedia(listingID: listingID, fileURL: file, filename: filename, mimeType: mimeType, kind: kind, sourceVideoID: sourceVideoID, atSeconds: atSeconds)
    }

    func uploadMedia(listingID: String, fileURL: URL, filename: String? = nil, mimeType: String, kind: String,
                     sourceVideoID: String? = nil, atSeconds: Double? = nil) async throws -> MarketplaceMedia {
        let boundary = "swap-" + UUID().uuidString
        let body = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".multipart")
        defer { try? FileManager.default.removeItem(at: body) }
        try await Task.detached(priority: .userInitiated) {
            try Self.multipartFile(to: body, source: fileURL, filename: filename ?? fileURL.lastPathComponent, mimeType: mimeType,
                                   kind: kind, sourceVideoID: sourceVideoID, atSeconds: atSeconds, boundary: boundary)
        }.value
        var request = try request("POST", "/listings/\(listingID)/media")
        request.timeoutInterval = 300
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await session.upload(for: request, fromFile: body)
        try validate(data: data, response: response)
        return try decoder.decode(MarketplaceMedia.self, from: data)
    }

    private func get<Result: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> Result {
        try await decode(request("GET", path, query: query))
    }
    private func post<Result: Decodable>(_ path: String) async throws -> Result {
        return try await send("POST", path, body: MarketplaceEmptyBody())
    }
    private func send<Body: Encodable, Result: Decodable>(_ method: String, _ path: String, body: Body, authenticated: Bool = true) async throws -> Result {
        var request = try request(method, path, authenticated: authenticated)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        return try await decode(request)
    }
    private func request(_ method: String, _ path: String, query: [URLQueryItem] = [], authenticated: Bool = true) throws -> URLRequest {
        guard ["http", "https"].contains(baseURL.scheme?.lowercased()), baseURL.host != nil else {
            throw MarketplaceAPIError(status: 0, code: "invalid_endpoint", message: "Enter an HTTP or HTTPS backend address.")
        }
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        components.path += path
        components.queryItems = query.isEmpty ? nil : query
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if authenticated {
            guard let token else { throw MarketplaceAPIError(status: 401, code: "session_required", message: "Connect to the marketplace first.") }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }
    private func decode<Result: Decodable>(_ request: URLRequest) async throws -> Result {
        let (data, response) = try await session.data(for: request)
        try validate(data: data, response: response)
        return try decoder.decode(Result.self, from: data)
    }
    private func validate(data: Data, response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else {
            let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let error = root?["error"] as? [String: Any]
            var message = error?["message"] as? String ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            if let issues = error?["details"] as? [[String: Any]] {
                let details = issues.compactMap { issue -> String? in
                    guard let reason = issue["message"] as? String else { return nil }
                    return "\(issue["path"] as? String ?? "Field"): \(reason)"
                }
                if !details.isEmpty { message += " " + details.joined(separator: ". ") }
            }
            throw MarketplaceAPIError(status: http.statusCode, code: error?["code"] as? String ?? "http_error", message: message)
        }
    }

    nonisolated private static func multipartFile(to destination: URL, source: URL, filename: String, mimeType: String, kind: String,
                               sourceVideoID: String?, atSeconds: Double?, boundary: String) throws {
        guard !mimeType.contains("\r"), !mimeType.contains("\n") else { throw MarketplaceAPIError(status: 0, code: "invalid_media_type", message: "The media type is invalid.") }
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        func write(_ text: String) throws { try output.write(contentsOf: Data(text.utf8)) }
        var fields = [("kind", kind)]
        if let sourceVideoID { fields.append(("sourceVideoId", sourceVideoID)) }
        if let atSeconds { fields.append(("atSeconds", String(atSeconds))) }
        for (name, value) in fields {
            try write("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        let safeName = filename.replacingOccurrences(of: "\"", with: "_").replacingOccurrences(of: "\r", with: "_").replacingOccurrences(of: "\n", with: "_")
        try write("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(safeName)\"\r\nContent-Type: \(mimeType)\r\n\r\n")
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        while let chunk = try input.read(upToCount: 1024 * 1024), !chunk.isEmpty { try output.write(contentsOf: chunk) }
        try write("\r\n--\(boundary)--\r\n")
    }
}
