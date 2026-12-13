// The Music row of the Band tab: what the band's music buttons control and what they did last. Tapping it
// asks for Apple Music access, or opens Settings when it was turned off.
import MediaPlayer
import SwiftUI

struct MusicRow: View {
    @ObservedObject private var music = MusicService.shared

    var body: some View {
        Button {
            switch music.access {
            case .notDetermined:
                music.requestAccess()
            case .authorized:
                music.appBecameActive()
            default:
                Permissions.shared.openSettings()
            }
        } label: {
            BandRowLabel(title: "Music", systemName: "music.note", tint: Palette.sleep, subtitle: subtitle)
        }
        .buttonStyle(.pressable)
    }

    private var subtitle: String {
        let limits = "The band's buttons play, pause and skip in Apple's Music app, and change the iPhone's volume. "
            + "iOS doesn't let them control Spotify, YouTube Music or other apps."
        switch music.access {
        case .notDetermined:
            return "Tap to allow Apple Music. " + limits
        case .authorized:
            break
        default:
            return "Apple Music is off for Tether. Tap to open Settings and turn on Media & Apple Music. " + limits
        }
        if let problem = music.problem {
            return problem
        }
        if let action = music.lastAction, let at = music.lastActionAt {
            return "\(action) from the band \(at.formatted(.relative(presentation: .named))). " + limits
        }
        return limits
    }
}
