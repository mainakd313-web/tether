// Tether for iPhone. The band's music screen. It shows what Apple's Music app is playing, and its play, pause
// and skip buttons control that app: iOS lets an app control only Apple's own player, so Spotify, YouTube
// Music and other apps can't be paused or skipped from the band. The band's volume buttons change the
// iPhone's volume, for whatever is playing. Tether answers the band the way Samsung's plugin does
// (MediaCodec in Fit3Kit), without artwork or the play queue, which the band would fetch over a link iOS
// doesn't offer.
import AVFoundation
import Fit3Kit
import MediaPlayer
import UIKit

@MainActor
final class MusicService: ObservableObject {
    static let shared = MusicService()

    /// The player Tether tells the band about, and its name on the band.
    static let appId = "com.apple.Music"
    static let appTitle = "Music"
    /// The iPhone's volume has 16 steps; the band gets the same scale.
    static let volumeSteps = 16

    /// Whether Tether may use Apple Music (the Music app's player).
    @Published private(set) var access = MPMediaLibrary.authorizationStatus()
    /// What the band's buttons did last, for the Band tab: "Paused", "Next track", "Volume up".
    @Published private(set) var lastAction: String?
    @Published private(set) var lastActionAt: Date?
    /// Why the last button press did nothing; nil when it worked.
    @Published private(set) var problem: String?

    var allowed: Bool { access == .authorized }

    private var observing = false
    /// What the band was last told, so only changes go out. Cleared each time the band connects.
    private var toldPlayer: String?
    private var toldTrack: String?
    private var toldPlayback: MediaCodec.Playback?
    private var toldVolume: Int?
    private var volumeBeforeMute = 8
    private var volumeView: MPVolumeView?

    // MARK: Hooks

    /// The band connected: forget what it was told and bring it up to date.
    func bandConnected() {
        toldPlayer = nil
        toldTrack = nil
        toldPlayback = nil
        toldVolume = nil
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
            syncIfChanged()
        case .metadata:
            sendTrack(nowPlaying())
        case .playbackState:
            sendPlayback(nowPlaying())
        case .capability:
            send(MediaCodec.capability(maxVolume: Self.volumeSteps, warningVolume: Self.volumeSteps * 2 / 3))
        case .volumeInfo:
            sendVolume()
        case .appInfo(let appId):
            if !appId.isEmpty, appId == nowPlaying().appId {
                send(MediaCodec.appInfo(appId: appId, title: Self.appTitle))
            }
        case .queue(let appId):
            if !appId.isEmpty, appId == nowPlaying().appId {
                send(MediaCodec.emptyQueue(appId: appId, title: Self.appTitle))
            }
        case .skipToItem:
            break
        case .remote(let action, let pressed):
            // One press arrives twice, as the finger goes down and as it lifts.
            if pressed { press(action) }
        case .volume(let action, let value):
            changeVolume(action, value: value)
        }
    }

    /// Tells the band what changed since it was last told: the player, the track, playing or paused, the
    /// volume. Does nothing while the band isn't connected.
    func syncIfChanged() {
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

    // MARK: Playing

    /// What the Music app is playing, as the band shows it. Nothing when Tether may not use Apple Music,
    /// when Music has no track, or when Music sits paused while another app plays: the band would show
    /// the wrong song.
    private func nowPlaying() -> MediaCodec.NowPlaying {
        guard allowed else { return .nothing }
        let player = MPMusicPlayerController.systemMusicPlayer
        guard let item = player.nowPlayingItem else { return .nothing }
        let playing = isPlaying(player)
        if !playing && AVAudioSession.sharedInstance().isOtherAudioPlaying { return .nothing }
        let duration = item.playbackDuration
        let position = player.currentPlaybackTime
        return MediaCodec.NowPlaying(
            appId: Self.appId,
            title: item.title ?? "",
            artist: item.artist ?? item.albumArtist ?? "",
            durationMs: duration.isFinite ? Int64(max(duration, 0) * 1000) : 0,
            positionMs: position.isFinite ? Int64(max(position, 0) * 1000) : 0,
            playback: playing ? .playing : .paused)
    }

    /// The Music app's state can lag behind; a running playback rate settles it.
    private func isPlaying(_ player: MPMusicPlayerController) -> Bool {
        switch player.playbackState {
        case .playing, .seekingForward, .seekingBackward: return true
        default: return player.currentPlaybackRate > 0
        }
    }

    private func press(_ action: MediaCodec.RemoteAction) {
        guard allowed else {
            fail("The band's music buttons need Apple Music access. Tap Music on the Band tab to allow it.")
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
            // Starting Music would cut off the app that's playing, and iOS doesn't let Tether pause it.
            if AVAudioSession.sharedInstance().isOtherAudioPlaying {
                fail("Another app is playing. iOS lets Tether control only Apple's Music app.")
                return
            }
            guard player.nowPlayingItem != nil else {
                fail("The Music app has nothing to play. Choose a song in Music first.")
                return
            }
            player.play()
            done("Playing")
        case .next:
            guard player.nowPlayingItem != nil else { fail("The Music app has nothing to skip."); return }
            player.skipToNextItem()
            done("Next track")
        case .previous:
            guard player.nowPlayingItem != nil else { fail("The Music app has nothing to skip."); return }
            player.skipToPreviousItem()
            done("Previous track")
        }
        // Music takes a moment to change, then the band hears what happened.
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
                fail("iOS didn't let Tether change the volume.")
                return
            }
            try? await Task.sleep(for: .milliseconds(300))
            if steps != current && currentVolume == current {
                // The slider moved but the iPhone kept its volume: iOS can refuse while Tether is closed.
                fail("iOS didn't let Tether change the volume. It may work with Tether open.")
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
        problem = nil
        log("music: \(action.lowercased()) from the band")
    }

    private func fail(_ text: String) {
        problem = text
        log("music: \(text)")
    }

    private func log(_ line: String) { Logbook.shared.add(line) }
}
