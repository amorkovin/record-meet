import Foundation

/// Asks GitHub for the latest published release. Runs only when the user chooses
/// Check for Updates; nothing is downloaded or installed.
enum UpdateChecker {
    static let repository = URL(string: "https://github.com/amorkovin/record-meet")!
    private static let latestRelease = URL(string: "https://api.github.com/repos/amorkovin/record-meet/releases/latest")!

    enum Outcome {
        case upToDate
        case available(version: String, page: URL)
    }

    enum Failure: LocalizedError {
        case badAnswer(Int)

        var errorDescription: String? {
            switch self {
            case .badAnswer(let status): return "GitHub answered with status \(status). Try again later."
            }
        }
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    static func check() async throws -> Outcome {
        var request = URLRequest(url: latestRelease, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Failure.badAnswer(status) }

        struct Release: Decodable {
            let tag_name: String
            let html_url: URL
        }
        let release = try JSONDecoder().decode(Release.self, from: data)
        let latest = release.tag_name.hasPrefix("v") ? String(release.tag_name.dropFirst()) : release.tag_name
        return isNewer(latest, than: currentVersion) ? .available(version: latest, page: release.html_url) : .upToDate
    }

    /// Compares dotted versions number by number, so 0.10.0 is newer than 0.9.1.
    static func isNewer(_ version: String, than current: String) -> Bool {
        version.compare(current, options: .numeric) == .orderedDescending
    }
}
