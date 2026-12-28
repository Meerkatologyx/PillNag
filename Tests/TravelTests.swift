import Foundation

// swiftc PillNag/Logic/ScheduleClock.swift Tests/TravelTests.swift -o travel-tests && ./travel-tests
@main
struct TravelTests {
    static func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    static func main() {
        let id = UUID()
        let orlando = calendar("America/New_York")
        let pacific = calendar("America/Los_Angeles")
        let tokyo = calendar("Asia/Tokyo")
        func at(_ zone: Calendar, _ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 7) -> Date {
            zone.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
        }
        for (from, to) in [(pacific, orlando), (orlando, pacific), (tokyo, orlando)] {
            let before = at(from, 5, 22, 30)
            let after = at(to, 5, 22, 30)
            let logged = DoseKey.make(id, before, local: true, calendar: from)
            precondition(before != after)
            precondition(logged == DoseKey.make(id, after, local: true, calendar: to))
            precondition(DoseKey.parse(logged, calendar: to)?.scheduledAt == after)
            precondition(logged != DoseKey.make(id, at(to, 6, 22, 30), local: true, calendar: to))
            precondition(logged != DoseKey.make(id, at(to, 5, 21, 30), local: true, calendar: to))
            let legacy = DoseKey.make(id, before, local: false, calendar: from)
            precondition(DoseKey.parse(legacy, calendar: to)?.scheduledAt == before)
            precondition(legacy == DoseKey.make(id, before, local: false, calendar: to))
            precondition(ScheduleClock.deadline(after: after, minutes: 1380, calendar: to) == at(to, 5, 23))
        }
        precondition(DoseKey.parse("\(id)|prn|\(UUID())") == nil)
        let resumed = at(orlando, 6, 12)
        func deadline(_ date: Date) -> Date? {
            ScheduleClock.deadline(after: date, minutes: 1380, calendar: orlando, enabledAt: resumed)
        }
        precondition(deadline(at(orlando, 5, 8)) == nil)
        precondition(deadline(at(orlando, 5, 23)) == at(orlando, 6, 23))
        precondition(deadline(at(orlando, 6, 8)) == at(orlando, 6, 23))
        for (month, day) in [(3, 8), (11, 1)] {
            let late = at(orlando, day - 1, 23, 30, month: month)
            let next = at(orlando, day, 23, month: month)
            precondition(ScheduleClock.deadline(after: late, minutes: 1380, calendar: orlando) == next)
        }
        // Older records have no source zone. A late Pacific dose can fall on the next
        // calendar day in Orlando. Multiple plausible times require explicit selection.
        let evening = 18 * 60 + 30
        for day in 1...6 {
            let instant = at(pacific, day, 18, 30)
            let recovered = ScheduleClock.historicalSlot(at: instant, times: [evening], weekdays: nil, calendar: orlando)
            precondition(recovered == at(orlando, day, 18, 30))
        }
        let late = at(pacific, 5, 22, 30)
        let lateSlot = 22 * 60 + 30
        precondition(ScheduleClock.historicalSlot(at: late, times: [lateSlot], weekdays: [1],
                                                 calendar: orlando) == at(orlando, 5, 22, 30))
        precondition(ScheduleClock.historicalSlot(at: late, times: [lateSlot], weekdays: [2],
                                                 calendar: orlando) == nil)
        precondition(ScheduleClock.historicalSlot(at: late, times: [evening, lateSlot], weekdays: nil,
                                                 calendar: orlando) == nil)
        precondition(ScheduleClock.historicalSlot(at: late, times: [evening, lateSlot], weekdays: nil,
                                                 calendar: orlando, originalZone: pacific.timeZone) == at(orlando, 5, 22, 30))
        print("Travel, legacy history, identity, re-enable and DST checks passed")
    }
}
