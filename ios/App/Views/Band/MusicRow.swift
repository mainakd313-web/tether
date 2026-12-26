// The Music row of the Band tab: what the band's music buttons control and what they did last. Without Apple
// Music access, tapping it asks for it (only to show the Music app's songs on the band), or opens Settings when
// it was turned off. With access there is nothing left to tap, so it's plain text.
import Fit3Kit
import MediaPlayer
import SwiftUI

struct MusicRow: View {
    @ObservedObject private var music = MusicService.shared

    var body: some View {
        // Drawn again every minute, so the time in it stays right and an old failure goes.
        TimelineView(.everyMinute) { _ in
            if music.allowed {
                label
            } else {
                Button {
                    if music.access == .notDetermined {
                        music.requestAccess()
                    } else {
                        Permissions.shared.openSettings()
                    }
                } label: {
                    label
                }
                .buttonStyle(.pressable)
            }
        }
    }

    private var label: some View {
        BandRowLabel(title: "Music", systemName: "music.note", tint: Palette.sleep, subtitle: subtitle)
    }

    private var subtitle: String {
        if let failure = music.failure, failure.isShown(now: Date()) { return failure.text }
        let last = music.lastAction.flatMap { action in
            music.lastActionAt.map { "\(action) from the band \(BandFormat.ago($0)). " }
        } ?? ""
        guard music.controlsEveryApp else { return last + musicOnly }
        let reach = "The band's buttons play, pause and skip in any app, Spotify and YouTube Music included, "
            + "and change the iPhone's volume."
        switch music.access {
        case .notDetermined:
            return last + reach + " Tap to allow Apple Music, so the band shows the Music app's songs too."
        case .authorized:
            return last + reach + " Song names show for Apple's Music app; iOS keeps other apps' songs private."
        default:
            return last + reach + " To see the Music app's songs on the band, tap and turn on Media & Apple Music."
        }
    }

    /// When iOS offers no way to reach other apps.
    private var musicOnly: String {
        let limits = "The band's buttons play, pause and skip in Apple's Music app, and change the iPhone's volume. "
            + "This iPhone doesn't let them control other apps."
        switch music.access {
        case .notDetermined: return "Tap to allow Apple Music. " + limits
        case .authorized: return limits
        default: return "Apple Music is off for Tether. Tap to open Settings and turn on Media & Apple Music. " + limits
        }
    }
}
