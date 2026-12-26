// Tether for iPhone. A button on the band's music screen that did nothing, and why, for the Music row of the Band tab.
// The row tells it for a while, and not once it isn't true any more.
import Foundation

public struct MusicFailure: Equatable, Sendable {
    public enum Reason: CaseIterable, Sendable {
        /// iOS refused the button.
        case notTaken
        /// iOS took it, but no app started or stopped playing.
        case nothingChanged
        /// Where Tether reaches only Apple's Music app: no access to it, another app that plays, or no song in it.
        case needsAccess, otherApp, nothingToPlay, nothingToSkip
        /// The volume stayed as it was, with Tether open or closed.
        case volume, volumeWhileClosed
    }

    /// The row tells it this long, in seconds.
    public static let shownFor: TimeInterval = 600

    public let reason: Reason
    public let at: Date
    /// Something was playing when the button did nothing.
    public let wasPlaying: Bool

    public init(_ reason: Reason, at: Date, wasPlaying: Bool) {
        self.reason = reason
        self.at = at
        self.wasPlaying = wasPlaying
    }

    public func isShown(now: Date) -> Bool {
        let age = now.timeIntervalSince(at)
        return age > -60 && age < Self.shownFor       // not one from when the iPhone's clock was ahead
    }

    /// Whether it isn't true any more: something started or stopped after all, or Tether may use Apple Music by then.
    public func isOver(playing: Bool, hasAccess: Bool) -> Bool {
        switch reason {
        case .nothingChanged, .otherApp, .nothingToPlay, .nothingToSkip: return playing != wasPlaying
        case .needsAccess: return hasAccess
        case .notTaken, .volume, .volumeWhileClosed: return false
        }
    }

    public var text: String {
        switch reason {
        case .notTaken: return "iOS didn't take the band's button. Try it again with Tether open."
        case .nothingChanged:
            return "Nothing started or stopped. Play something on your iPhone once; "
                + "then the band can pause and resume it."
        case .needsAccess:
            return "The band's music buttons need Apple Music access. Tap Music on the Band tab to allow it."
        case .otherApp:
            return "Another app is playing, and this iPhone lets Tether control only Apple's Music app."
        case .nothingToPlay: return "The Music app has nothing to play. Choose a song in Music first."
        case .nothingToSkip: return "The Music app has nothing to skip."
        case .volume: return "iOS didn't let Tether change the volume."
        case .volumeWhileClosed: return "iOS didn't let Tether change the volume. It may work with Tether open."
        }
    }
}

public extension MediaCodec.RemoteAction {
    /// Whether the player did what the button asks for. Nothing tells whether it skipped, so that counts as done.
    func isDone(playing: Bool, wasPlaying: Bool) -> Bool {
        switch self {
        case .playPause: return playing != wasPlaying
        case .stop: return !playing
        case .next, .previous: return true
        }
    }
}
