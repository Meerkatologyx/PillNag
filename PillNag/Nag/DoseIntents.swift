import AppIntents
import Foundation

/// Runs when the alarm's "Stop" button is pressed. It never marks the dose taken; it only tops up
/// the booked alarms so long and endless nag chains keep going.
struct RefreshNagsIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Keep Nagging"
    static let isDiscoverable = false

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        await NagScheduler.shared.rescheduleAll()
        return .result()
    }
}

/// Runs when the alarm's "Snooze" button is pressed.
struct SnoozeDoseIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Snooze Dose"
    static let isDiscoverable = false

    @Parameter(title: "Dose")
    var doseKey: String

    init() {}

    init(doseKey: String) {
        self.doseKey = doseKey
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        await DoseActions.handleExternal(.snoozed, doseKey: doseKey)
        return .result()
    }
}

/// Shortcuts action: true if any dose that's already due is still not taken or skipped.
/// Lets a Shortcuts automation (e.g. flash the flashlight at 11 PM) run only when needed.
struct HasUntakenDosesIntent: AppIntent {
    static let title: LocalizedStringResource = "Has Untaken Doses"
    static let description = IntentDescription(
        "Returns true if any dose that's already due today (or still being nagged about from earlier) hasn't been marked taken or skipped. Snoozed doses count as untaken.")
    static let openAppWhenRun = false

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        .result(value: !DoseActions.untakenDueNow().isEmpty)
    }
}
