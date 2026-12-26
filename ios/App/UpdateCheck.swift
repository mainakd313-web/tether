// Tells the owner when a newer Tether build is on GitHub, so they know to install it again with siboot.
// One small request to GitHub's public releases API, at most every 30 minutes, when the app comes to the
// front. Nothing about the owner, the phone or the band is sent.
import Foundation

@MainActor
final class UpdateCheck: ObservableObject {
    static let shared = UpdateCheck()

    /// The newer build waiting on GitHub, or nil when this one is the newest (or nothing is known yet).
    @Published private(set) var available: Int?
    /// The newest build GitHub named at the last check that worked; nil before the first one.
    @Published private(set) var latest: Int?
    /// When GitHub last answered.
    @Published private(set) var checkedAt: Date?
    /// True while asking GitHub.
    @Published private(set) var checking = false
    /// The last check got no usable answer (no internet, GitHub busy).
    @Published private(set) var lastCheckFailed = false

    /// The newest build, to paste into siboot by hand (Install, Custom .ipa).
    static let installLink = "https://github.com/mainakd313-web/tether/releases/latest/download/Tether.ipa"

    /// This app's build number. CI sets it to the run number, which is also the release's tag: ios-<number>.
    static var installedBuild: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    }

    /// When this install stops opening: the end of the provisioning profile siboot signed it with, 7 days
    /// after the install for a free Apple Account. nil when the app carries none, as in the simulator.
    static let signedUntil: Date? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.upperBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                from: data.subdata(in: start.lowerBound..<end.upperBound), options: [], format: nil),
              let profile = plist as? [String: Any] else { return nil }
        return profile["ExpirationDate"] as? Date
    }()

    /// This install ends within 2 days, or has ended: time to renew it.
    static func endsSoon(now: Date = Date()) -> Bool {
        signedUntil.map { $0.timeIntervalSince(now) < 2 * 24 * 3600 } ?? false
    }

    private static let releaseAPI = URL(string: "https://api.github.com/repos/mainakd313-web/tether/releases/latest")!
    private static let checkedKey = "update.checkedAt"
    private static let latestKey = "update.latestBuild"

    private init() {
        let stored = UserDefaults.standard.integer(forKey: Self.latestKey)
        latest = stored > 0 ? stored : nil
        available = stored > Self.installedBuild ? stored : nil
        let at = UserDefaults.standard.double(forKey: Self.checkedKey)
        checkedAt = at > 0 ? Date(timeIntervalSince1970: at) : nil
    }

    /// Checks GitHub if the last check was more than 30 minutes ago.
    func checkIfDue(now: Date = Date()) {
        let last = UserDefaults.standard.double(forKey: Self.checkedKey)
        guard now.timeIntervalSince1970 - last > 30 * 60 else { return }
        Task { await check(now: now) }
    }

    /// Asks GitHub now, for the Version screen. At most once every 15 seconds, so tapping can't flood it.
    func checkNow(now: Date = Date()) async {
        if let checkedAt, now.timeIntervalSince(checkedAt) < 15, !lastCheckFailed { return }
        await check(now: now)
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
              let build = Self.build(fromTag: release.tagName) else {
            lastCheckFailed = true
            return
        }
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.checkedKey)
        UserDefaults.standard.set(build, forKey: Self.latestKey)
        lastCheckFailed = false
        checkedAt = now
        latest = build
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
