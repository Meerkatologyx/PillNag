import Foundation
import SwiftData

/// Something the user did with a dose: took it, skipped it, or snoozed it.
/// Missed doses are not stored — they are inferred from the schedule.
@Model
final class DoseEvent {
    var id: UUID = UUID()
    var medID: UUID = UUID()
    var medName: String = ""
    var medDose: String = ""
    var medColorHex: String = "#FF5E78"
    /// `DoseKey` for scheduled doses; a unique key for as-needed doses.
    var doseKey: String = ""
    /// nil for as-needed doses.
    var scheduledAt: Date?
    var actionAt: Date = Date()
    var statusRaw: String = "taken"
    var snoozedUntil: Date?
    var snoozeCount: Int = 0
    var pillsDeducted: Int = 0

    var medication: Medication?

    init(medication: Medication, scheduledAt: Date?, status: DoseStatus, at date: Date = .now) {
        self.id = UUID()
        self.medID = medication.id
        self.medName = medication.name
        self.medDose = medication.dose
        self.medColorHex = medication.colorHex
        self.scheduledAt = scheduledAt
        self.doseKey = scheduledAt.map { medication.doseKey(for: $0) } ?? "\(medication.id.uuidString)|prn|\(UUID().uuidString)"
        self.actionAt = date
        self.statusRaw = status.rawValue
        self.medication = medication
    }

    /// Present a calendar dose on its original local day, even across midnight in transit.
    var localScheduledAt: Date? {
        guard let scheduledAt else { return nil }
        return DoseKey.parse(doseKey)?.scheduledAt ?? scheduledAt
    }

    var status: DoseStatus {
        get { DoseStatus(rawValue: statusRaw) ?? .taken }
        set { statusRaw = newValue.rawValue }
    }
}
