import Foundation

/// What the App Store knows about an app (from Apple's public iTunes Lookup API).
public struct AppStoreInfo: Decodable, Equatable {
    public var trackId: Int
    public var trackName: String
    public var bundleId: String?
    public var sellerName: String?
    public var sellerUrl: String?
    public var description: String?
    public var releaseNotes: String?
    public var version: String?
    public var fileSizeBytes: String?
    public var formattedPrice: String?
    public var primaryGenreName: String?
    public var averageUserRating: Double?
    public var userRatingCount: Int?
    public var minimumOsVersion: String?
    public var currentVersionReleaseDate: String?
    public var contentAdvisoryRating: String?
    public var languageCodesISO2A: [String]?
    public var artworkUrl512: String?
    public var trackViewUrl: String?

    /// Download size as text ("212 MB").
    public var sizeText: String? {
        guard let bytes = fileSizeBytes.flatMap({ Int64($0) }), bytes > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Date of the current version.
    public var updatedDate: Date? {
        currentVersionReleaseDate.flatMap { ISO8601DateFormatter().date(from: $0) }
    }
}

public enum AppStoreCatalog {
    private struct Response: Decodable { let results: [AppStoreInfo] }

    /// Looks an app up by its App Store id. Tries the user's own storefront first, then the US one.
    public static func lookup(id: Int) async -> AppStoreInfo? {
        let region = Locale.current.region?.identifier.lowercased() ?? "us"
        for country in region == "us" ? ["us"] : [region, "us"] {
            // macOS apps first; apps that are iPhone/iPad only (they run on Apple silicon Macs) second.
            for entity in ["macSoftware", "software"] {
                guard let url = URL(string: "https://itunes.apple.com/lookup?id=\(id)&country=\(country)&entity=\(entity)") else { continue }
                var request = URLRequest(url: url)
                request.timeoutInterval = 15
                guard let (data, response) = try? await URLSession.shared.data(for: request),
                      (response as? HTTPURLResponse)?.statusCode == 200,
                      let decoded = try? JSONDecoder().decode(Response.self, from: data),
                      let first = decoded.results.first(where: { $0.trackId == id }) else { continue }
                return first
            }
        }
        return nil
    }

    /// Opens the app's page in the Mac App Store app.
    public static func storeURL(id: Int) -> URL? { URL(string: "macappstore://apps.apple.com/app/id\(id)") }
}
