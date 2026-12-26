// Tether for iPhone. The band's music screen. Its play, pause and skip buttons control whatever is playing on
// the iPhone: Spotify, YouTube Music, Apple Music, a podcast app. They go through MediaRemote, the iOS service
// behind Control Center's media buttons: a private framework, but open to any app (sending commands needs no
// entitlement; the MacRemote and ScooterLink projects use it from apps signed like Tether, on iOS 27.2).
// iOS shows no app the song another app plays, so the band shows the title and artist only for Apple's Music
// app, with Apple Music access; for other apps it shows "Your iPhone" and whether something is playing. The
// band's volume buttons change the iPhone's volume. Tether answers the band the way Samsung's plugin does
// (MediaCodec in Fit3Kit), without artwork or the play queue, which the band would fetch over a link iOS
// doesn't offer.
import AVFoundation
import Fit3Kit
import MediaPlayer
import UIKit

/// MediaRemote's command sender, loaded at run time. Without it (a future iOS could take it away) the
/// band's buttons fall back to Apple's Music app.
enum MediaRemote {
    enum Command: UInt32 {
        case play = 0, pause = 1, togglePlayPause = 2, stop = 3, nextTrack = 4, previousTrack = 5
    }

    private typealias SendCommand = @convention(c) (UInt32, CFDictionary?) -> Bool

    private static let sendCommand: SendCommand? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW),
              let symbol = dlsym(handle, "MRMediaRemoteSendCommand") else { return nil }
        return unsafeBitCast(symbol, to: SendCommand.self)
    }()

    /// True when iOS offers the command sender.
    static var available: Bool { sendCommand != nil }

    /// Sends a command to the app iOS plays from, the one Control Center shows. True when iOS took it.
    static func send(_ command: Command) -> Bool { sendCommand?(command.rawValue, nil) ?? false }
}

@MainActor
final class MusicService: ObservableObject {
    static let shared = MusicService()

    /// The players Tether tells the band about, and their names on the band. "iPhone" stands for any app
    /// but Music: iOS doesn't say which app is playing.
    static let musicId = "com.apple.Music"
    static let musicTitle = "Music"
    static let iphoneId = "app.tether.iphone"
    static let iphoneTitle = "iPhone"
    /// The iPhone's volume has 16 steps; the band gets the same scale.
    static let volumeSteps = 16

    /// Whether Tether may use Apple Music (to show the Music app's songs on the band).
    @Published private(set) var access = MPMediaLibrary.authorizationStatus()
    /// What the band's buttons did last, for the Band tab: "Paused", "Next track", "Volume up".
    @Published private(set) var lastAction: String?
    @Published private(set) var lastActionAt: Date?
    /// Why the last button press did nothing; nil when it worked, and once it isn't true any more.
    @Published private(set) var failure: MusicFailure?

    var allowed: Bool { access == .authorized }
    /// The band's buttons reach every app, not only Music.
    var controlsEveryApp: Bool { MediaRemote.available }

    private var observing = false
    /// What the band was last told, so only changes go out. Cleared each time the band connects.
    private var toldPlayer: String?
    private var toldTrack: String?
    private var toldPlayback: MediaCodec.Playback?
    private var toldVolume: Int?
    private var volumeBeforeMute = 8
    private var volumeView: MPVolumeView?
    /// The Music app played last: iOS sends the buttons to the app that played last, playing or paused.
    private var musicPlayedLast = false
    /// The band's music screen is open; while it is, Tether looks for changes every 2 seconds, as other
    /// apps tell Tether nothing.
    private var screenOpen = false
    private var watchUntil = Date.distantPast
    private var watching = false
    /// Button presses so far, so a press can tell that another came after it.
    private var presses = 0

    // MARK: Hooks

    /// The band connected: forget what it was told and bring it up to date.
    func bandConnected() {
        toldPlayer = nil
        toldTrack = nil
        toldPlayback = nil
        toldVolume = nil
        screenOpen = false
        refreshAccess()
        syncIfChanged()
    }

    func appBecameActive() {
        refreshAccess()
        syncIfChanged()
    }

    func requestAccess() {
        MPMediaLibrary.requestAuthorization { status in
            Task { @MainActor in
                let music = MusicService.shared
                music.access = status
                music.log("music: Apple Music access \(status == .authorized ? "allowed" : "not allowed")")
                music.syncIfChanged()
            }
        }
    }

    private func refreshAccess() {
        let now = MPMediaLibrary.authorizationStatus()
        if access != now { access = now }
    }

    // MARK: The band's requests

    func handle(_ request: MediaCodec.Request) {
        switch request {
        case .screen(let state):
            send(MediaCodec.screenEcho(state))
            screenOpen = state == 1
            syncIfChanged()
            if screenOpen { watch(for: 300) }
        case .metadata:
            sendTrack(nowPlaying())
        case .playbackState:
            sendPlayback(nowPlaying())
        case .capability:
            send(MediaCodec.capability(maxVolume: Self.volumeSteps, warningVolume: Self.volumeSteps * 2 / 3))
        case .volumeInfo:
            sendVolume()
        case .appInfo(let appId):
            if let title = title(of: appId) { send(MediaCodec.appInfo(appId: appId, title: title)) }
        case .queue(let appId):
            if let title = title(of: appId) { send(MediaCodec.emptyQueue(appId: appId, title: title)) }
        case .skipToItem:
            break
        case .remote(let action, let pressed):
            // One press arrives twice, as the finger goes down and as it lifts.
            if pressed { press(action) }
        case .volume(let action, let value):
            changeVolume(action, value: value)
        }
    }

    private func title(of appId: String) -> String? {
        guard !appId.isEmpty, appId == nowPlaying().appId else { return nil }
        return appId == Self.musicId ? Self.musicTitle : Self.iphoneTitle
    }

    /// Tells the band what changed since it was last told: the player, the track, playing or paused, the
    /// volume. While the band isn't connected, it only looks whether the last failure is over.
    func syncIfChanged() {
        if let failure, failure.isOver(playing: nowPlaying().playback == .playing, hasAccess: allowed) {
            self.failure = nil
        }
        guard BandManager.shared.isReady else { return }
        startObserving()
        let now = nowPlaying()
        if now.appId != toldPlayer {
            toldPlayer = now.appId
            send(MediaCodec.player(appId: now.appId))
        }
        if now.identity != toldTrack {
            sendTrack(now)
            sendPlayback(now)
        } else if now.playback != toldPlayback {
            sendPlayback(now)
        }
        if currentVolume != toldVolume { sendVolume() }
    }

    /// Looks for changes every 2 seconds for `seconds`, while the band's music screen is open and the band
    /// connected. Other apps don't tell Tether when they start or stop, so this is how the band's play
    /// button keeps up with a pause on the iPhone.
    private func watch(for seconds: TimeInterval) {
        watchUntil = max(watchUntil, Date().addingTimeInterval(seconds))
        guard !watching else { return }
        watching = true
        Task { @MainActor in
            while screenOpen && Date() < watchUntil && BandManager.shared.isReady {
                try? await Task.sleep(for: .seconds(2))
                syncIfChanged()
            }
            watching = false
        }
    }

    // MARK: Playing

    /// What's playing, as the band shows it. The Music app's song when Music plays (or played last), with
    /// Apple Music access; otherwise "Your iPhone", playing or paused. Without MediaRemote, only the Music
    /// app, and nothing while Music sits paused and another app plays: the band would show the wrong song.
    private func nowPlaying() -> MediaCodec.NowPlaying {
        let other = AVAudioSession.sharedInstance().isOtherAudioPlaying
        let player = MPMusicPlayerController.systemMusicPlayer
        if allowed, let item = player.nowPlayingItem {
            let playing = isPlaying(player)
            if playing {
                musicPlayedLast = true
            } else if other {
                musicPlayedLast = false
            }
            if playing || (!other && (musicPlayedLast || !controlsEveryApp)) {
                let duration = item.playbackDuration
                let position = player.currentPlaybackTime
                return MediaCodec.NowPlaying(
                    appId: Self.musicId,
                    title: item.title ?? "",
                    artist: item.artist ?? item.albumArtist ?? "",
                    durationMs: duration.isFinite ? Int64(max(duration, 0) * 1000) : 0,
                    positionMs: position.isFinite ? Int64(max(position, 0) * 1000) : 0,
                    playback: playing ? .playing : .paused)
            }
        } else if other {
            musicPlayedLast = false
        }
        guard controlsEveryApp else { return .nothing }
        return MediaCodec.NowPlaying(appId: Self.iphoneId, title: "Your iPhone", artist: "", durationMs: 0,
                                     positionMs: 0, playback: other ? .playing : .paused)
    }

    /// The Music app's state can lag behind; a running playback rate settles it.
    private func isPlaying(_ player: MPMusicPlayerController) -> Bool {
        switch player.playbackState {
        case .playing, .seekingForward, .seekingBackward: return true
        default: return player.currentPlaybackRate > 0
        }
    }

    private func press(_ action: MediaCodec.RemoteAction) {
        guard controlsEveryApp else {
            pressInMusic(action)
            return
        }
        let command: MediaRemote.Command
        switch action {
        case .stop: command = .pause
        case .playPause: command = .togglePlayPause
        case .next: command = .nextTrack
        case .previous: command = .previousTrack
        }
        let wasPlaying = AVAudioSession.sharedInstance().isOtherAudioPlaying
        guard MediaRemote.send(command) else {
            fail(.notTaken)
            return
        }
        presses += 1
        let mine = presses
        // The player takes a moment to change, longer when its app has to start first. Then the band hears what
        // happened.
        Task { @MainActor in
            var playing = wasPlaying
            for wait in [400, 900, 1500, 2000] {
                try? await Task.sleep(for: .milliseconds(wait))
                playing = AVAudioSession.sharedInstance().isOtherAudioPlaying
                syncIfChanged()
                if action.isDone(playing: playing, wasPlaying: wasPlaying) { break }
                guard mine == presses else { return }      // another press came: that one tells how it ended
            }
            if action.isDone(playing: playing, wasPlaying: wasPlaying) {
                switch action {
                case .playPause, .stop: done(playing ? "Playing" : "Paused")
                case .next: done("Next track")
                case .previous: done("Previous track")
                }
            } else {
                fail(.nothingChanged)
            }
            if screenOpen { watch(for: 300) }
        }
    }

    /// Without MediaRemote: Apple's Music app only, with Apple Music access.
    private func pressInMusic(_ action: MediaCodec.RemoteAction) {
        guard allowed else {
            fail(.needsAccess)
            return
        }
        let player = MPMusicPlayerController.systemMusicPlayer
        let playing = isPlaying(player)
        switch action {
        case .stop:
            player.pause()
            done("Paused")
        case .playPause where playing:
            player.pause()
            done("Paused")
        case .playPause:
            // Starting Music would cut off the app that's playing.
            if AVAudioSession.sharedInstance().isOtherAudioPlaying {
                fail(.otherApp)
                return
            }
            guard player.nowPlayingItem != nil else {
                fail(.nothingToPlay)
                return
            }
            player.play()
            done("Playing")
        case .next:
            guard player.nowPlayingItem != nil else { fail(.nothingToSkip); return }
            player.skipToNextItem()
            done("Next track")
        case .previous:
            guard player.nowPlayingItem != nil else { fail(.nothingToSkip); return }
            player.skipToPreviousItem()
            done("Previous track")
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            sendPlayback(nowPlaying())
            try? await Task.sleep(for: .milliseconds(400))
            syncIfChanged()
        }
    }

    private func sendTrack(_ now: MediaCodec.NowPlaying) {
        toldTrack = now.identity
        send(MediaCodec.metadata(now))
    }

    private func sendPlayback(_ now: MediaCodec.NowPlaying) {
        toldPlayback = now.playback
        send(MediaCodec.playbackState(now))
    }

    /// Follows the Music app's own changes, such as a song ending or a pause on the iPhone.
    private func startObserving() {
        guard allowed, !observing else { return }
        observing = true
        let player = MPMusicPlayerController.systemMusicPlayer
        player.beginGeneratingPlaybackNotifications()
        let names: [Notification.Name] = [.MPMusicPlayerControllerNowPlayingItemDidChange,
                                          .MPMusicPlayerControllerPlaybackStateDidChange]
        for name in names {
            NotificationCenter.default.addObserver(forName: name, object: player, queue: .main) { _ in
                Task { @MainActor in MusicService.shared.syncIfChanged() }
            }
        }
    }

    // MARK: Volume

    /// The iPhone's volume on the band's scale.
    private var currentVolume: Int {
        Int((AVAudioSession.sharedInstance().outputVolume * Float(Self.volumeSteps)).rounded())
    }

    private var headphones: Bool {
        let ports: [AVAudioSession.Port] = [.headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .usbAudio]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { ports.contains($0.portType) }
    }

    private func sendVolume() {
        let volume = currentVolume
        toldVolume = volume
        send(MediaCodec.volumeInfo(volume, headphones: headphones))
    }

    private func changeVolume(_ action: MediaCodec.VolumeAction, value: Int?) {
        let current = currentVolume
        let target: Int
        let label: String
        switch action {
        case .up:
            target = current + 1
            label = "Volume up"
        case .down:
            target = current - 1
            label = "Volume down"
        case .set:
            guard let value else { return }
            target = value
            label = "Volume set"
        case .muteOn:
            volumeBeforeMute = max(current, 1)
            target = 0
            label = "Muted"
        case .muteOff:
            target = volumeBeforeMute
            label = "Unmuted"
        }
        let steps = min(max(target, 0), Self.volumeSteps)
        Task { @MainActor in
            guard await setSystemVolume(Float(steps) / Float(Self.volumeSteps)) else {
                fail(.volume)
                return
            }
            try? await Task.sleep(for: .milliseconds(300))
            if steps != current && currentVolume == current {
                // The slider moved but the iPhone kept its volume: iOS can refuse while Tether is closed.
                fail(.volumeWhileClosed)
            } else {
                done(label)
            }
            sendVolume()
        }
    }

    /// Moves the system volume slider of an off-screen MPVolumeView: iOS has no other way for an app to set
    /// the volume.
    private func setSystemVolume(_ level: Float) async -> Bool {
        let fresh = volumeView == nil
        let view = volumeView ?? MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 120, height: 40))
        volumeView = view
        if fresh {
            view.layoutIfNeeded()
            // Its slider is ready once it has been laid out.
            try? await Task.sleep(for: .milliseconds(60))
        }
        guard let slider = view.subviews.compactMap({ $0 as? UISlider }).first else { return false }
        slider.value = level
        return true
    }

    // MARK: Telling

    @discardableResult
    private func send(_ message: [UInt8]) -> Bool { BandManager.shared.sendMedia(message) }

    private func done(_ action: String) {
        lastAction = action
        lastActionAt = Date()
        failure = nil
        log("music: \(action.lowercased()) from the band")
    }

    private func fail(_ reason: MusicFailure.Reason) {
        let failed = MusicFailure(reason, at: Date(), wasPlaying: nowPlaying().playback == .playing)
        failure = failed
        log("music: \(failed.text)")
    }

    private func log(_ line: String) { Logbook.shared.add(line) }
}
