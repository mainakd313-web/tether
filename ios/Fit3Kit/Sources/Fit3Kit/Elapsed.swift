// Tether for iPhone. How long ago something happened, for everything that is due again after a while.
import Foundation

public enum Elapsed {
    /// Seconds since `moment`; infinite when it never happened. A moment ahead of now was noted while the iPhone's
    /// clock was wrong. Nothing is known about how long ago that was, and waiting for the clock to reach it could
    /// take days, so it counts as never too. Up to a minute ahead is only a clock that was put right, and counts as
    /// this moment.
    public static func seconds(since moment: Date?, now: Date = Date()) -> TimeInterval {
        guard let moment else { return .infinity }
        let seconds = now.timeIntervalSince(moment)
        if seconds < -60 { return .infinity }
        return max(0, seconds)
    }
}
