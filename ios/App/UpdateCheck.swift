// Tells the owner when a newer Tether build is on GitHub, so they know to install it again with siboot.
// One small request to GitHub's public releases API, at most every 30 minutes, when the app comes to the
// front. Nothing about the owner, the phone or the band is sent.
import Foundation

@MainActor
final class UpdateCheck: ObservableObject {
    static let shared = UpdateCheck()

    /// The newer build waiting on GitHub, or nil when this one is the newest (or nothing is known yet).
    @Published private(set) var available: Int?

    /// What to paste into siboot (Install, Custom .ipa): always the newest build.
    static let installLink = "https://github.com/mainakd313-web/tether/releases/latest/download/Tether.ipa"

    /// This app's build number. CI sets it to the run number, which is also the release's tag: ios-<number>.
    static var installedBuild: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    }

    private static let releaseAPI = URL(string: "https://api.github.com/repos/mainakd313-web/tether/releases/latest")!
    private static let checkedKey = "update.checkedAt"
    private static let latestKey = "update.latestBuild"
    private var checking = false

    private init() {
        let latest = UserDefaults.standard.integer(forKey: Self.latestKey)
        available = latest > Self.installedBuild ? latest : nil
    }

    /// Checks GitHub if the last check was more than 30 minutes ago.
    func checkIfDue(now: Date = Date()) {
        let last = UserDefaults.standard.double(forKey: Self.checkedKey)
        guard now.timeIntervalSince1970 - last > 30 * 60 else { return }
        Task { await check(now: now) }
    }

    func check(now: Date = Date()) async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        var request = URLRequest(url: Self.releaseAPI, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Tether-iOS", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let release = try? JSONDecoder().decode(Release.self, from: data),
              let build = Self.build(fromTag: release.tagName) else { return }
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.checkedKey)
        UserDefaults.standard.set(build, forKey: Self.latestKey)
        available = build > Self.installedBuild ? build : nil
    }

    /// "ios-15" → 15. Anything else → nil.
    nonisolated static func build(fromTag tag: String) -> Int? {
        guard tag.hasPrefix("ios-"), let number = Int(tag.dropFirst(4)), number > 0 else { return nil }
        return number
    }

    private struct Release: Decodable {
        let tagName: String
        enum CodingKeys: String, CodingKey { case tagName = "tag_name" }
    }
}
