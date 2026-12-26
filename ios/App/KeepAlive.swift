// Tether for iPhone. "Keep Tether running": while it's on, Tether plays one second of silence on a loop at
// volume zero, mixed with other audio, so iOS doesn't suspend it in the background. Calls then ring the band
// at once and notifications reach it sooner. It costs some battery, so it's off until the person turns it
// on, and it pauses in Low Power Mode unless the person has it go on then too: background audio isn't among the
// things Apple says that mode limits. No Now Playing card: Tether never sets any playing info.
// Ported from KeepAlive.swift in GokulArumugam/Fit3Bridge (GPL-3.0); see NOTICE.md.
import AVFoundation
import Foundation

final class KeepAlive: ObservableObject {
    static let shared = KeepAlive()

    /// The person's choice, saved as "keepAlive.enabled". Off by default.
    @Published var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
            Logbook.shared.add("keep running: turned \(enabled ? "on" : "off")")
            reconcile()
        }
    }
    /// Whether Low Power Mode pauses it: the person's choice too, saved as "keepAlive.pausesInLowPower". On by default.
    @Published var pausesInLowPower: Bool {
        didSet {
            guard pausesInLowPower != oldValue else { return }
            UserDefaults.standard.set(pausesInLowPower, forKey: Self.lowPowerKey)
            Logbook.shared.add("keep running: set to \(pausesInLowPower ? "pause" : "go on") in Low Power Mode")
            reconcile()
        }
    }
    /// The silent audio is playing.
    @Published private(set) var running = false
    /// Switched on, but waiting for Low Power Mode to end.
    @Published private(set) var pausedForLowPower = false

    private static let enabledKey = "keepAlive.enabled"
    private static let lowPowerKey = "keepAlive.pausesInLowPower"
    private var player: AVAudioPlayer?
    private var restartPending = false

    private init() {
        enabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        pausesInLowPower = UserDefaults.standard.object(forKey: Self.lowPowerKey) as? Bool ?? true
        observe()
    }

    /// Starts or stops the silent audio to match the two switches, the saved band and Low Power Mode. Tether
    /// calls this at launch, when the band is chosen or forgotten, and when the band wakes it.
    func reconcile() {
        let paused = enabled && pausesInLowPower && ProcessInfo.processInfo.isLowPowerModeEnabled
        if pausedForLowPower != paused { pausedForLowPower = paused }
        if enabled && !paused && BandManager.shared.hasBand {
            start()
        } else {
            stop()
        }
    }

    private func start() {
        if player?.isPlaying == true {
            setRunning(true)
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            if player == nil {
                let silence = try AVAudioPlayer(data: Self.silentWav())
                silence.numberOfLoops = -1
                silence.volume = 0
                silence.prepareToPlay()
                player = silence
            }
            let playing = player?.play() ?? false
            if playing != running {
                let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                Logbook.shared.add(playing ? "keep running: on" + (lowPower ? ", in Low Power Mode too" : "")
                                   : "keep running: the audio didn't start")
            }
            setRunning(playing)
        } catch {
            Logbook.shared.add("keep running: couldn't start (\(error.localizedDescription))")
            setRunning(false)
        }
    }

    private func stop() {
        guard player != nil || running else { return }
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        setRunning(false)
        Logbook.shared.add(pausedForLowPower ? "keep running: paused for Low Power Mode" : "keep running: off")
    }

    private func setRunning(_ value: Bool) {
        if running != value { running = value }
    }

    /// A call or another app interrupted the audio, or the audio system restarted: carry on a second later.
    private func restartSoon() {
        guard !restartPending else { return }
        restartPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            self.restartPending = false
            self.reconcile()
        }
    }

    private func observe() {
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if type == .began {
                self?.setRunning(false)
            } else {
                self?.restartSoon()
            }
        }
        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil,
                           queue: .main) { [weak self] _ in
            guard let self else { return }
            self.player = nil
            self.setRunning(false)
            self.restartSoon()
        }
        center.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.reconcile()
            if self.running && ProcessInfo.processInfo.isLowPowerModeEnabled {
                Logbook.shared.add("keep running: Low Power Mode came on; going on, as set")
            }
        }
    }

    /// One second of 8 kHz, 16-bit mono silence as a WAV file, made in memory.
    static func silentWav() -> Data {
        let sampleRate: UInt32 = 8000
        let dataSize = sampleRate * 2
        var wav = Data()
        func text(_ value: String) { wav.append(contentsOf: Array(value.utf8)) }
        func u32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) } }
        func u16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) } }
        text("RIFF")
        u32(36 + dataSize)
        text("WAVE")
        text("fmt ")
        u32(16)            // format chunk size
        u16(1)             // PCM
        u16(1)             // mono
        u32(sampleRate)
        u32(sampleRate * 2) // bytes per second
        u16(2)             // bytes per frame
        u16(16)            // bits per sample
        text("data")
        u32(dataSize)
        wav.append(Data(count: Int(dataSize)))
        return wav
    }
}
