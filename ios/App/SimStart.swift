// Branch sim only, never in a release: starts Tether in the simulator with made-up data and a band that looks
// connected, so every screen can be opened and pictured without an iPhone or a band.
import Fit3Kit
import Foundation

enum SimStart {
    static let env = ProcessInfo.processInfo.environment
    static var on: Bool { env["SIM_ON"] == "1" }
    static var fakeBand: Bool { env["SIM_BAND"] == "1" }
    /// What the band and the messages are doing: see BandManager.simulate(_:).
    static var state: String { env["SIM_STATE"] ?? "" }

    /// Before anything reads the store or the settings.
    static func prepare() {
        guard on else { return }
        // What the system says about Tether goes into a file: OS_ACTIVITY_DT_MODE sends it here as well.
        if let path = env["SIM_WORDS"] { freopen(path, "a", stderr) }
        let defaults = UserDefaults.standard
        let files = FileManager.default
        let folder = HealthStore.defaultURL()?.deletingLastPathComponent()
        if env["SIM_CLEAN"] == "1" {
            if let id = Bundle.main.bundleIdentifier { defaults.removePersistentDomain(forName: id) }
            if let folder {
                for name in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] {
                    try? files.removeItem(at: folder.appendingPathComponent(name))
                }
            }
        }
        defaults.set(env["SIM_ONBOARDED"] == "1", forKey: "onboarding.done")
        if let way = env["SIM_HEALTH"] { defaults.set(way == "on" || way == "stopped", forKey: "appleHealth.on") }
        if let seed = env["SIM_SEED"], let folder {
            for name in (try? files.contentsOfDirectory(atPath: seed)) ?? [] {
                try? files.removeItem(at: folder.appendingPathComponent(name))
                try? files.copyItem(atPath: seed + "/" + name, toPath: folder.appendingPathComponent(name).path)
            }
        }
        if env["SIM_KEEP"] == "1" { defaults.set(true, forKey: "keepAlive.enabled") }
        if env["SIM_PROFILE"] == "1" {
            var profile = UserProfile()
            profile.name = "Sam Example"
            profile.birthYear = 1990
            profile.birthMonth = 5
            profile.birthDay = 17
            profile.sex = .other
            profile.heightCm = 174
            profile.weightKg = 71.5
            if let data = try? JSONEncoder().encode(profile) { defaults.set(data, forKey: "profile.v1") }
        }
    }
}

extension WatchFaceCodec.FacesInfo {
    static var made: WatchFaceCodec.FacesInfo {
        let ids = [5, 1, 3, 8, 13, 19, 21, 24, 25, 33, 35, 2]
        return WatchFaceCodec.FacesInfo(currentId: 5, maximum: 24, faces: ids.map {
            WatchFaceCodec.Face(id: $0, wireId: $0, sampler: 0, name: "wf_name-\(String(format: "%05d", $0))",
                                current: $0 == 5)
        })
    }
}
