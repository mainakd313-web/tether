// Keeps what the Today tab and its health screens show. It reads the health store once each time the data
// changes (BandManager bumps `revision`), at midnight and when the time zone changes, and hands the screens
// plain values, so drawing and scrolling never go back to the store. Everything happens on the main
// thread, where BandManager changes the store, so reading never races a sync.
import Combine
import Fit3Kit
import SwiftUI

@MainActor
final class TodayModel: ObservableObject {
    @Published private(set) var snapshot = TodaySnapshot()

    private var store: HealthStore?
    private var pending: Task<Void, Never>?
    /// BandManager's `revision` when the store was last read.
    private var revision: Int?
    /// Days the screens opened, read once and kept until the data changes.
    private var stepsDays: [String: StepsDayDetail] = [:]
    private var heartDays: [String: HeartDayDetail] = [:]

    /// Starts reading from the band's store: at once the first time, and again when the tab comes back
    /// after the data changed out of sight.
    func attach(_ store: HealthStore, revision: Int) {
        guard self.store !== store || self.revision != revision else { return }
        self.store = store
        self.revision = revision
        rebuild()
    }

    /// The health data changed. A sync changes it batch after batch, so this reads once things settle.
    func dataChanged(revision: Int) {
        self.revision = revision
        guard pending == nil else { return }
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self?.rebuild()
        }
    }

    /// Reads everything again now.
    func rebuild(now: Date = Date()) {
        pending?.cancel()
        pending = nil
        guard let store else { return }
        stepsDays = [:]
        heartDays = [:]
        let fresh = HealthReader.snapshot(store, now: now)
        if fresh != snapshot { snapshot = fresh }
    }

    /// Back on screen: read again if the day or the hour moved on since the last read.
    func rebuildIfStale(now: Date = Date()) {
        guard let store, snapshot.loaded else { return }
        let hour = HealthReader.calendar(store).component(.hour, from: now)
        if store.dayKey(now) != snapshot.today || hour != snapshot.currentHour {
            rebuild(now: now)
        }
    }

    /// One day of steps, hour by hour.
    func stepsDay(_ day: String) -> StepsDayDetail {
        if let kept = stepsDays[day] { return kept }
        guard let store else {
            return StepsDayDetail(activity: .empty, hours: [], currentHour: nil, peak: nil)
        }
        let value = HealthReader.stepsDay(store, day: day, now: Date())
        stepsDays[day] = value
        return value
    }

    /// One day of heart rate.
    func heartDay(_ day: String) -> HeartDayDetail {
        if let kept = heartDays[day] { return kept }
        if day == snapshot.today, let today = snapshot.heartToday {
            heartDays[day] = today
            return today
        }
        guard let store else {
            let now = Date()
            return HeartDayDetail(day: day, start: now, end: now, points: [], lowest: nil, highest: nil,
                                  average: nil, resting: nil, restingNote: "")
        }
        let value = HealthReader.heartDay(store, day: day)
        heartDays[day] = value
        return value
    }
}
