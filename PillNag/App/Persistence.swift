import Foundation
import SwiftData

@MainActor
enum Persistence {
    static let container: ModelContainer = {
        let schema = Schema([Medication.self, DoseEvent.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false,
                                        groupContainer: .none, cloudKitDatabase: .none)
        do {
            let store = try ModelContainer(for: schema, configurations: [config])
            do {
                try prepareSchedules(in: store.mainContext)
            } catch {
                // Keep the store accessible and retry the conversion at the next launch.
                store.mainContext.rollback()
            }
            return store
        } catch {
            fatalError("Could not open the PillNag database: \(error)")
        }
    }()

    /// Older builds only stored absolute dates. Convert exact schedule matches once, before
    /// SwiftUI, background refresh or an intent reads them. Never guess an old time zone.
    private static func prepareSchedules(in context: ModelContext) throws {
        let flag = "schedule.localKeys.v1"
        guard !UserDefaults.standard.bool(forKey: flag) else { return }
        for med in try context.fetch(FetchDescriptor<Medication>()) {
            if med.scheduleKind == .interval {
                if med.intervalOrigin == nil { med.intervalOrigin = med.intervalStart() }
                continue
            }
            guard med.scheduleKind == .daily || med.scheduleKind == .weekdays else { continue }
            for event in med.events ?? [] {
                guard let at = event.scheduledAt,
                      event.doseKey == DoseKey.make(med.id, at, local: false),
                      med.occurrences(from: at, to: at.addingTimeInterval(1)).first == at else { continue }
                event.doseKey = med.doseKey(for: at)
            }
        }
        try context.save()
        UserDefaults.standard.set(true, forKey: flag)
    }

    static var context: ModelContext { container.mainContext }

    static func medication(id: UUID) -> Medication? {
        let descriptor = FetchDescriptor<Medication>(predicate: #Predicate<Medication> { $0.id == id })
        return try? context.fetch(descriptor).first
    }

    static func event(doseKey: String) -> DoseEvent? {
        let descriptor = FetchDescriptor<DoseEvent>(predicate: #Predicate<DoseEvent> { $0.doseKey == doseKey })
        return try? context.fetch(descriptor).first
    }
}
