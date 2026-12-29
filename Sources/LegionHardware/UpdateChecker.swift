import Foundation

public struct AppReleaseInfo: Equatable, Sendable {
    public let tagName: String
    public let version: String
    public let htmlURL: URL
    public let publishedAt: String
    public let isUpdateAvailable: Bool

    public init(tagName: String, version: String, htmlURL: URL, publishedAt: String, isUpdateAvailable: Bool) {
        self.tagName = tagName
        self.version = version
        self.htmlURL = htmlURL
        self.publishedAt = publishedAt
        self.isUpdateAvailable = isUpdateAvailable
    }
}

/// Lightweight GitHub Releases update checker (read-only, zero tracking).
public enum UpdateChecker {
    public static let latestReleaseAPI = URL(string: "https://api.github.com/repos/Ce1lo/LegionToolkit-macOS/releases/latest")!

    public static var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.2.0"
    }

    public static func checkLatest() async -> AppReleaseInfo? {
        var req = URLRequest(url: latestReleaseAPI)
        req.timeoutInterval = 10
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("LegionToolkit-macOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse,
              http.statusCode == 200,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let tag = json["tag_name"] as? String,
              let urlStr = json["html_url"] as? String,
              let url = URL(string: urlStr) else {
            return nil
        }

        let remoteVer = tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag
        let published = (json["published_at"] as? String) ?? ""
        let newer = compareSemVer(remoteVer, currentVersion) > 0
        return AppReleaseInfo(
            tagName: tag,
            version: remoteVer,
            htmlURL: url,
            publishedAt: published,
            isUpdateAvailable: newer
        )
    }

    public static func compareSemVer(_ lhs: String, _ rhs: String) -> Int {
        let a = lhs.split(separator: ".").map { Int($0.prefix(while: { $0.isNumber })) ?? 0 }
        let b = rhs.split(separator: ".").map { Int($0.prefix(while: { $0.isNumber })) ?? 0 }
        let n = max(a.count, b.count)
        for i in 0..<n {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av < bv ? -1 : 1 }
        }
        return 0
    }
}
