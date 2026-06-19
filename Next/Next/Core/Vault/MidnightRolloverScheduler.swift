import Foundation

@MainActor
final class MidnightRolloverScheduler: RolloverScheduling {
    private var timer: Timer?

    func schedule(_ handler: @escaping @MainActor () -> Void) {
        invalidate()

        let now = Date()
        let calendar = Calendar.current
        let tomorrow = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: now) ?? now)
        let interval = max(tomorrow.timeIntervalSince(now), 1)

        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                handler()
                self.schedule(handler)
            }
        }
    }

    func invalidate() {
        timer?.invalidate()
        timer = nil
    }
}
