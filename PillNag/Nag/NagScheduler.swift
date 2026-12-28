import Foundation
import SwiftData
import UIKit
import os

/// One alert in a nag chain: index 0 rings at the dose time, 1…n are follow-ups.
struct PlannedNag {
    let doseKey: String
    let medID: UUID
    let medName: String
    let medDose: String
    let colorHex: String
    let scheduledAt: Date
    let fireDate: Date
    let index: Int
    let followUps: Int
    let untilTaken: Bool
    let sound: AlarmSound
    /// Non-empty for an ultra alarm: every med it is about (one ultra alarm covers all of them).
    var ultraMeds: [String] = []

    var isUltra: Bool { !ultraMeds.isEmpty }

    static func ultraKey(_ deadline: Date) -> String { "ultra|\(Int(deadline.timeIntervalSince1970))" }

    var title: String {
        if isUltra { return "TAKE \(ultraMeds.formatted(.list(type: .and)).uppercased()) NOW" }
        return index == 0 ? "Time for \(medName)" : "Still need \(medName)"
    }

    var body: String {
        if isUltra { return "Not taken by \(scheduledAt.shortTime). This won't stop until you mark it taken in PillNag." }
        let dose = medDose.isEmpty ? "" : "\(medDose) · "
        if index == 0 { return "\(dose)scheduled for \(scheduledAt.shortTime)" }
        if untilTaken { return "\(dose)due \(scheduledAt.shortTime) · reminder \(index)" }
        return "\(dose)due \(scheduledAt.shortTime) · reminder \(index) of \(followUps)"
    }
}

/// Rebuilds every pending alarm/notification from scratch. Idempotent, so it is safe to call often:
/// on launch, on foreground, after any dose action or edit, and from background refresh.
@MainActor
final class NagScheduler {
    static let shared = NagScheduler()

    /// How far ahead alerts are booked. Kept short so notification limits aren't hit.
    static let horizon: TimeInterval = 36 * 3600

    private let log = Logger(subsystem: "com.pillnag.app", category: "NagScheduler")
    /// The newest pass, and whether it has started. A pass that hasn't started yet will read the
    /// latest data, so later callers join it instead of queueing another.
    private var tail: Task<Void, Never>?
    private var tailStarted = true

    private(set) var lastScheduledCount = 0
    private(set) var lastBackend: Backend = .none

    enum Backend: String { case alarmKit = "AlarmKit", notifications = "Notifications", none = "None" }

    func requestReschedule() {
        Task { await rescheduleAll() }
    }

    /// Returns only once a pass that saw the caller's changes has finished. App Intents rely on this:
    /// when `perform()` returns, iOS may suspend the app, so returning early could freeze a pass halfway.
    func rescheduleAll() async {
        if let tail, !tailStarted {
            await tail.value
            return
        }
        let previous = tail
        tailStarted = false
        let pass = Task {
            await previous?.value
            self.tailStarted = true
            await self.performReschedule()
        }
        tail = pass
        await pass.value
    }

    func plan(now: Date = .now) -> [PlannedNag] {
        let context = Persistence.context
        let meds = ((try? context.fetch(FetchDescriptor<Medication>())) ?? [])
            .filter { !$0.isArchived && $0.nagEnabled && $0.scheduleKind != .asNeeded }
        guard !meds.isEmpty else { return [] }

        let configs = Dictionary(uniqueKeysWithValues: meds.map { ($0.id, NagConfig.resolved(for: $0)) })
        let ultras = Dictionary(uniqueKeysWithValues: meds.map { ($0.id, UltraConfig.resolved(for: $0)) })
        var longestChain = configs.values.map { $0.untilTaken ? NagConfig.untilTakenCap : $0.chainDuration }.max() ?? 0
        if ultras.values.contains(where: \.enabled) {
            // A dose can be up to a day before its deadline, and the ultra chain runs up to a day after it.
            longestChain = max(longestChain, 86_400 + UltraConfig.cap)
        }
        let windowStart = now.addingTimeInterval(-longestChain - 60)
        let earliest = now.addingTimeInterval(2)
        let windowEnd = now.addingTimeInterval(Self.horizon)

        let since = windowStart.addingTimeInterval(-86_400)
        let events = (try? context.fetch(FetchDescriptor<DoseEvent>(predicate: #Predicate<DoseEvent> { $0.actionAt >= since }))) ?? []
        let byKey = DoseBoard.eventsByKey(events)

        var planned: [PlannedNag] = []
        // Untaken doses per ultra deadline. Snoozing doesn't count: only taken or skipped does.
        var ultraGroups: [Date: [(med: Medication, occurrence: Date)]] = [:]
        for med in meds {
            guard let config = configs[med.id] else { continue }
            let ultra = ultras[med.id]
            for occurrence in med.occurrences(from: windowStart, to: windowEnd) {
                let key = med.doseKey(for: occurrence)
                var base = occurrence
                if let event = byKey[key] {
                    switch event.status {
                    case .taken, .skipped: continue
                    case .snoozed: base = max(occurrence, event.snoozedUntil ?? occurrence)
                    }
                }

                // Once the ultra alarm starts, it replaces this dose's normal nags.
                var regularEnd = windowEnd
                if let ultra, ultra.enabled, let deadline = ultra.deadline(after: occurrence) {
                    regularEnd = min(regularEnd, deadline)
                    if deadline.addingTimeInterval(UltraConfig.cap) > earliest, deadline < windowEnd {
                        ultraGroups[deadline, default: []].append((med, occurrence))
                    }
                }

                let step = TimeInterval(config.intervalMinutes * 60)
                func add(_ index: Int, at fire: Date) {
                    planned.append(PlannedNag(doseKey: key, medID: med.id, medName: med.name, medDose: med.dose,
                                              colorHex: med.colorHex, scheduledAt: occurrence, fireDate: fire,
                                              index: index, followUps: config.maxFollowUps,
                                              untilTaken: config.untilTaken, sound: config.sound))
                }

                if config.untilTaken {
                    // Endless chain: every `step` until the next dose takes over (or the cap), within the horizon.
                    let end = min(config.nagEnd(for: med, occurrence: occurrence), regularEnd)
                    var index = base > earliest ? 0 : Int(ceil(earliest.timeIntervalSince(base) / step))
                    while true {
                        let fire = base.addingTimeInterval(Double(index) * step)
                        if fire >= end { break }
                        add(index, at: fire)
                        index += 1
                    }
                } else {
                    for index in 0...config.maxFollowUps {
                        let fire = base.addingTimeInterval(Double(index) * step)
                        guard fire > earliest, fire < regularEnd else { continue }
                        add(index, at: fire)
                    }
                }
            }
        }

        // One ultra chain per deadline, naming every med still untaken: rings every minute from the
        // deadline until all of them are taken or skipped (re-planned after each Stop).
        for (deadline, doses) in ultraGroups {
            let sorted = doses.sorted { $0.occurrence < $1.occurrence }
            var names: [String] = []
            for dose in sorted where !names.contains(dose.med.name) { names.append(dose.med.name) }
            guard let first = sorted.first else { continue }
            let end = min(deadline.addingTimeInterval(UltraConfig.cap), windowEnd)
            var index = deadline > earliest ? 0 : Int(ceil(earliest.timeIntervalSince(deadline) / UltraConfig.interval))
            var count = 0
            while count < Self.ultraBookAhead {
                let fire = deadline.addingTimeInterval(Double(index) * UltraConfig.interval)
                if fire >= end { break }
                planned.append(PlannedNag(doseKey: PlannedNag.ultraKey(deadline), medID: first.med.id,
                                          medName: first.med.name, medDose: first.med.dose,
                                          colorHex: first.med.colorHex, scheduledAt: deadline, fireDate: fire,
                                          index: index, followUps: 0, untilTaken: true,
                                          sound: UltraConfig.sound, ultraMeds: names))
                index += 1
                count += 1
            }
        }
        return planned.sorted { $0.fireDate < $1.fireDate }
    }

    /// Ultra alarms booked ahead per deadline (one a minute). Pressing Stop books more.
    static let ultraBookAhead = 60

    /// Ultra alarms per deadline that always get a slot, however many follow-ups are waiting.
    static let ultraGuaranteed = 10

    /// Picks up to `limit` nags (`planned` is soonest-first):
    /// 1. every dose's first alarm, so a long or endless chain can't crowd out upcoming doses;
    /// 2. the first few alarms of each ultra deadline, so it always goes off;
    /// 3. everything else (follow-ups and the rest of the ultra chains) soonest-first, so the next
    ///    follow-up is never pushed out by alarms hours away.
    static func select(_ planned: [PlannedNag], limit: Int) -> [PlannedNag] {
        var chosen: [PlannedNag] = []
        var rest: [PlannedNag] = []
        var ultraTaken: [String: Int] = [:]
        for nag in planned {
            if !nag.isUltra && nag.index == 0 {
                chosen.append(nag)
            } else if nag.isUltra, ultraTaken[nag.doseKey, default: 0] < ultraGuaranteed {
                ultraTaken[nag.doseKey, default: 0] += 1
                chosen.append(nag)
            } else {
                rest.append(nag)
            }
        }
        chosen = Array(chosen.prefix(limit))
        chosen += rest.prefix(max(0, limit - chosen.count))
        return chosen.sorted { $0.fireDate < $1.fireDate }
    }

    private func performReschedule() async {
        // Ask for extra time in case the app is backgrounded (or was woken by an alarm button) mid-pass.
        let backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "PillNag.reschedule")
        defer {
            if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask) }
        }

        let planned = plan()
        if AlarmBackend.isAuthorized {
            await NotificationBackend.removeAllPendingNags()
            let batch = Self.select(planned, limit: AlarmBackend.maxScheduled)
            let activeUltraKeys = Set(planned.filter { $0.isUltra && $0.scheduledAt <= .now }.map(\.doseKey))
            await AlarmBackend.replaceAll(with: batch, activeUltraKeys: activeUltraKeys)
            lastBackend = .alarmKit
            lastScheduledCount = batch.count
        } else {
            AlarmBackend.cancelAll()
            if await NotificationBackend.isAuthorized() {
                let batch = Self.select(planned, limit: NotificationBackend.maxScheduled)
                await NotificationBackend.replaceAll(with: batch)
                lastBackend = .notifications
                lastScheduledCount = batch.count
            } else {
                lastBackend = .none
                lastScheduledCount = 0
            }
        }
        log.info("Scheduled \(self.lastScheduledCount) nags via \(self.lastBackend.rawValue)")
    }
}
