// Tells the owner when a newer Tether build is on GitHub, so they know to install it again with siboot.
// One small request to GitHub, at most every 30 minutes, when the app comes to the front. Nothing about the
// owner, the phone or the band is sent. It also knows until when this install opens.
import Fit3Kit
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

    /// The end of the provisioning profile siboot signed this install with, 7 days after the install for a free
    /// Apple Account. nil when the app carries none, as in the simulator.
    static let profileEnd: Date? = {
        // Branch sim only: an install that ends in so many minutes.
        if let minutes = SimStart.env["SIM_END"].flatMap(Double.init) { return Date().addingTimeInterval(minutes * 60) }
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.upperBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                from: data.subdata(in: start.lowerBound..<end.upperBound), options: [], format: nil),
              let profile = plist as? [String: Any] else { return nil }
        return profile["ExpirationDate"] as? Date
    }()

    /// Until when this install opens, as far as Tether knows: the end of its profile, or the later one the helper told
    /// after siboot's Refresh, which leaves the profile inside the app as it was.
    static var end: InstallEnd? {
        InstallEnd(inside: profileEnd, told: UserDefaults.standard.object(forKey: toldKey) as? Date)
    }
    static var signedUntil: Date? { end?.until }
    static func endState(now: Date = Date()) -> InstallEnd.State? { end?.state(now: now, startedAt: startedAt) }
    /// Time to renew it: it ends within 2 days, or ended while Tether was running.
    static func endsSoon(now: Date = Date()) -> Bool { [.soon, .over].contains(endState(now: now)) }
    private static let toldKey = "update.toldEnd"

    /// Takes the end the helper tells. True when it is later than the one Tether knew.
    func tell(_ text: String?, now: Date = Date()) -> Bool {
        guard let told = InstallEnd.told(text, now: now), let known = Self.signedUntil,
              told.timeIntervalSince(known) > 60 else { return false }
        objectWillChange.send()
        UserDefaults.standard.set(told, forKey: Self.toldKey)
        return true
    }

    /// When iOS started Tether, which it does only while the install's profile is good.
    static let startedAt: Date = {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, UInt32(name.count), &info, &size, nil, 0) == 0, info.kp_proc.p_un.__p_starttime.tv_sec > 0 else { return Date() }
        return Date(timeIntervalSince1970: TimeInterval(info.kp_proc.p_un.__p_starttime.tv_sec))
    }()

    private static let releaseAPI = URL(string: "https://api.github.com/repos/mainakd313-web/tether/releases/latest")!
    /// The newest release's page: GitHub leads this address on to ".../releases/tag/ios-41".
    private static let releasePage = URL(string: "https://github.com/mainakd313-web/tether/releases/latest")!
    private static let checkedKey = "update.checkedAt"
    private static let latestKey = "update.latestBuild"

    private init() {
        let stored = UserDefaults.standard.integer(forKey: Self.latestKey)
        latest = stored > 0 ? stored : nil
        available = stored > Self.installedBuild ? stored : nil
        let at = UserDefaults.standard.double(forKey: Self.checkedKey)
        checkedAt = at > 0 ? Date(timeIntervalSince1970: at) : nil
        if let build = SimStart.env["SIM_UPDATE"].flatMap(Int.init) {   // branch sim only
            latest = build
            available = build
        }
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
        guard !checking, SimStart.env["SIM_UPDATE"] == nil else { return }
        checking = true
        defer { checking = false }
        guard let build = await Self.newestBuild() else {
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

    /// The newest build's number, from GitHub's API. The API takes 60 questions an hour from one internet address, which
    /// a mobile network shares among many phones: past that, the address of the newest release's page tells it.
    private static func newestBuild() async -> Int? {
        var request = URLRequest(url: releaseAPI, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Tether-iOS", forHTTPHeaderField: "User-Agent")
        if let (data, response) = try? await URLSession.shared.data(for: request),
           (response as? HTTPURLResponse)?.statusCode == 200,
           let release = try? JSONDecoder().decode(Release.self, from: data),
           let build = build(fromTag: release.tagName) {
            return build
        }
        var page = URLRequest(url: releasePage, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        page.httpMethod = "HEAD"
        page.setValue("Tether-iOS", forHTTPHeaderField: "User-Agent")
        guard let (_, answer) = try? await URLSession.shared.data(for: page),
              (answer as? HTTPURLResponse)?.statusCode == 200, let address = answer.url else { return nil }
        return build(fromTag: address.lastPathComponent)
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
