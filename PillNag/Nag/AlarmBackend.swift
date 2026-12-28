import Foundation
import AlarmKit
import ActivityKit
import SwiftUI
import os

struct DoseAlarmMetadata: AlarmMetadata {
    var doseKey: String
    var medName: String
    var nagIndex: Int
}

/// AlarmKit-backed nags. Every alarm has a "Stop" button that only silences it, and a "Snooze"
/// button wired to an App Intent that runs inside the app process (no extension needed).
/// Marking a dose taken is deliberately only possible from inside the app.
@MainActor
enum AlarmBackend {
    static let maxScheduled = 96
    /// How many of the soonest missing alarms are booked before any stale alarm is cancelled.
    private static let bookFirst = 8
    private static let registryKey = "alarm.registry.v2"
    private static let log = Logger(subsystem: "com.pillnag.app", category: "AlarmBackend")

    static var authorizationState: AlarmManager.AuthorizationState {
        AlarmManager.shared.authorizationState
    }

    static var isAuthorized: Bool { authorizationState == .authorized }

    @discardableResult
    static func requestAuthorization() async -> Bool {
        do {
            return try await AlarmManager.shared.requestAuthorization() == .authorized
        } catch {
            log.error("AlarmKit authorization failed: \(error.localizedDescription)")
            return false
        }
    }

    /// alarm UUID string → signature of the nag it was booked for (see `signature`).
    private static var registry: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: registryKey) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: registryKey) }
    }

    /// Everything that affects how an alarm rings. Same signature = the booked alarm can be kept.
    private static func signature(_ nag: PlannedNag, tintHex: String) -> String {
        [nag.doseKey, String(Int(nag.fireDate.timeIntervalSince1970)), String(nag.index),
         nag.sound.rawValue, tintHex, nag.title].joined(separator: "@")
    }

    private static func doseKey(fromSignature sig: String) -> String {
        sig.components(separatedBy: "@").first ?? ""
    }

    private static func fireDate(fromSignature sig: String) -> Date? {
        let parts = sig.components(separatedBy: "@")
        guard parts.count > 1, let secs = Double(parts[1]) else { return nil }
        return Date(timeIntervalSince1970: secs)
    }

    /// Brings the booked alarms in line with `nags` by changing only what differs.
    ///
    /// iOS can suspend the app at any point while this runs (it often runs from an alarm button in
    /// the background), so it never cancels first: the soonest missing alarms are booked before any
    /// stale one is removed, and the registry is saved after every change. An interrupted pass can
    /// leave a duplicate or a stale alarm, never a gap; the next pass tidies up.
    static func replaceAll(with nags: [PlannedNag], activeUltraKeys: Set<String>) async {
        let manager = AlarmManager.shared
        let tint = Theme.storedAccentColor
        let tintHex = tint.hexString
        let existing = (try? manager.alarms) ?? []

        // Forget alarms the system no longer has (already fired or removed).
        let liveIDs = Set(existing.map(\.id.uuidString))
        var reg = registry.filter { liveIDs.contains($0.key) }
        registry = reg

        // A fixed alarm from the previous zone may already be ringing. Keep genuine
        // active chains and ordinary alarms, but silence superseded ultra deadlines.
        for alarm in existing where alarm.state == .alerting {
            guard let sig = reg[alarm.id.uuidString] else { continue }
            let key = doseKey(fromSignature: sig)
            if key.hasPrefix("ultra|") && !activeUltraKeys.contains(key) {
                try? manager.stop(id: alarm.id)
            }
        }

        // Booked, not-ringing alarms by signature. A duplicate signature is left out, so it gets cancelled.
        var booked: [String: String] = [:]
        for alarm in existing where alarm.state != .alerting {
            if let sig = reg[alarm.id.uuidString], booked[sig] == nil {
                booked[sig] = alarm.id.uuidString
            }
        }

        let wanted = nags.map { (nag: $0, sig: signature($0, tintHex: tintHex)) }
        let wantedSigs = Set(wanted.map(\.sig))
        let missing = wanted.filter { booked[$0.sig] == nil }   // already soonest-first

        func book(_ items: ArraySlice<(nag: PlannedNag, sig: String)>) async {
            for item in items {
                let id = UUID()
                do {
                    _ = try await manager.schedule(id: id, configuration: configuration(for: item.nag, tint: tint))
                    reg[id.uuidString] = item.sig
                    registry = reg
                } catch {
                    log.error("Failed to schedule alarm: \(error.localizedDescription)")
                }
            }
        }

        // 1. Make sure the next few alarms exist before touching anything else.
        await book(missing.prefix(bookFirst))

        // 2. Cancel stale alarms (changed, snoozed, taken, or unknown). Never a ringing one.
        let keep = Set(booked.filter { wantedSigs.contains($0.key) }.values)
        for alarm in existing where alarm.state != .alerting && !keep.contains(alarm.id.uuidString) {
            try? manager.cancel(id: alarm.id)
            reg[alarm.id.uuidString] = nil
            registry = reg
        }

        // 3. Book the rest.
        await book(missing.dropFirst(bookFirst))
    }

    static func cancelAll() {
        let manager = AlarmManager.shared
        for alarm in (try? manager.alarms) ?? [] {
            try? manager.cancel(id: alarm.id)
        }
        registry = [:]
    }

    /// Silences a ringing alarm for this dose, and any ringing ultra alarm (it comes back in a minute
    /// if other doses are still untaken). Booked follow-ups are left to the next reschedule,
    /// which replaces them safely instead of leaving a gap.
    static func stopAlerting(doseKey: String) {
        let manager = AlarmManager.shared
        let map = registry
        for alarm in (try? manager.alarms) ?? [] where alarm.state == .alerting {
            guard let key = map[alarm.id.uuidString].map(Self.doseKey(fromSignature:)) else { continue }
            if key == doseKey || key.hasPrefix("ultra|") {
                try? manager.stop(id: alarm.id)
            }
        }
    }

    static var scheduledCount: Int { ((try? AlarmManager.shared.alarms) ?? []).count }

    /// When the next booked alarm will ring, if any.
    static var nextFireDate: Date? {
        let map = registry
        let now = Date.now
        return ((try? AlarmManager.shared.alarms) ?? [])
            .filter { $0.state == .scheduled }
            .compactMap { map[$0.id.uuidString].flatMap(fireDate(fromSignature:)) }
            .filter { $0 > now }
            .min()
    }

    private static func configuration(for nag: PlannedNag, tint: Color) -> AlarmManager.AlarmConfiguration<DoseAlarmMetadata> {
        if nag.isUltra {
            // No Snooze. Stop only silences this one; the next rings a minute later until the dose is handled.
            let alert = AlarmPresentation.Alert(
                title: LocalizedStringResource(stringLiteral: nag.title),
                stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "exclamationmark.octagon.fill")
            )
            let attributes = AlarmAttributes<DoseAlarmMetadata>(
                presentation: AlarmPresentation(alert: alert),
                metadata: DoseAlarmMetadata(doseKey: nag.doseKey, medName: nag.medName, nagIndex: nag.index),
                tintColor: .red
            )
            return AlarmManager.AlarmConfiguration<DoseAlarmMetadata>(
                countdownDuration: nil,
                schedule: .fixed(nag.fireDate),
                attributes: attributes,
                stopIntent: RefreshNagsIntent(),
                secondaryIntent: nil,
                sound: nag.sound.alarmSound
            )
        }
        let alert = AlarmPresentation.Alert(
            title: LocalizedStringResource(stringLiteral: nag.title),
            stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.circle.fill"),
            secondaryButton: AlarmButton(text: "Snooze", textColor: .white, systemImageName: "zzz"),
            secondaryButtonBehavior: .custom
        )
        let attributes = AlarmAttributes<DoseAlarmMetadata>(
            presentation: AlarmPresentation(alert: alert),
            metadata: DoseAlarmMetadata(doseKey: nag.doseKey, medName: nag.medName, nagIndex: nag.index),
            tintColor: tint
        )
        return AlarmManager.AlarmConfiguration<DoseAlarmMetadata>(
            countdownDuration: nil,
            schedule: .fixed(nag.fireDate),
            attributes: attributes,
            // Stop only silences this alarm (and tops up the booked alarms); follow-ups keep coming
            // until the dose is marked taken in the app.
            stopIntent: RefreshNagsIntent(),
            secondaryIntent: SnoozeDoseIntent(doseKey: nag.doseKey),
            sound: nag.sound.alarmSound
        )
    }
}
