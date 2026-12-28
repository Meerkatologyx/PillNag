import Foundation

/// Calendar doses belong to a local date and clock time. Interval doses belong to an instant.
/// Keep the original two-part instant format readable for already-booked alarms.
enum DoseKey {
    static func make(_ id: UUID, _ date: Date, local: Bool, calendar: Calendar = .current) -> String {
        let seconds = Int(date.timeIntervalSince1970.rounded())
        guard local else { return "\(id.uuidString)|\(seconds)" }
        // Encode the wall clock as seconds in a zero-offset calendar, independent of locale.
        return "\(id.uuidString)|local|\(seconds + calendar.timeZone.secondsFromGMT(for: date))"
    }

    static func parse(_ key: String, calendar: Calendar = .current) -> (medID: UUID, scheduledAt: Date)? {
        let parts = key.components(separatedBy: "|")
        guard let id = UUID(uuidString: parts[0]), let seconds = Int(parts.last ?? "") else { return nil }
        let date = Date(timeIntervalSince1970: Double(seconds))
        if parts.count == 2 { return (id, date) }
        guard parts.count == 3, parts[1] == "local" else { return nil }
        var utc = calendar
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let wall = utc.dateComponents([.era, .year, .month, .day, .hour, .minute, .second], from: date)
        guard let scheduled = calendar.date(from: wall) else { return nil }
        return (id, scheduled)
    }
}

enum ScheduleClock {
    static func deadline(after occurrence: Date, minutes: Int, calendar: Calendar, enabledAt: Date? = nil) -> Date? {
        let day = calendar.startOfDay(for: occurrence)
        func time(on date: Date) -> Date? {
            calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: date)
        }
        let deadline: Date
        if let sameDay = time(on: day), sameDay > occurrence {
            deadline = sameDay
        } else {
            guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: day),
                  let next = time(on: tomorrow) else { return nil }
            deadline = next
        }
        // Enabling Ultra must not start a chain for a deadline that already passed.
        return deadline >= (enabledAt ?? .distantPast) ? deadline : nil
    }
}
