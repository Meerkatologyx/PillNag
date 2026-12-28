import SwiftUI
import SwiftData
import Charts

struct HistoryView: View {
    @Environment(\.theme) private var theme
    @Query(sort: \Medication.sortOrder) private var allMeds: [Medication]
    @AppStorage(SettingsKey.historyZone) private var historyZone = ""
    @Query(sort: \DoseEvent.actionAt, order: .reverse) private var events: [DoseEvent]
    @State private var range = 14
    @State private var showHistoryZone = false
    @State private var selectedDay: Date?

    private var meds: [Medication] { allMeds.filter { !$0.isArchived } }

    var body: some View {
        NavigationStack {
            ScrollView {
                let now = Date.now
                let index = DoseBoard.historyIndex(meds: meds, events: events, now: now,
                                                   originalZone: TimeZone(identifier: historyZone))
                let summaries = DoseBoard.summaries(days: range, meds: meds, events: events, now: now, history: index)
                let streaks = DoseBoard.streaks(meds: meds, events: events, now: now, history: index)
                let scheduled = summaries.reduce(0) { $0 + $1.scheduled }
                let taken = summaries.reduce(0) { $0 + $1.taken }

                VStack(spacing: 16) {
                    Picker("Range", selection: $range.animation(.snappy)) {
                        Text("7 days").tag(7)
                        Text("14 days").tag(14)
                        Text("30 days").tag(30)
                    }
                    .pickerStyle(.segmented)

                    report(summaries, scheduled: scheduled, taken: taken, streaks: streaks)
                    if hasOlderRecords {
                        Button {
                            showHistoryZone = true
                        } label: {
                            Label("Earlier time zone", systemImage: "clock.arrow.circlepath")
                        }
                        .buttonStyle(.glass)
                    }
                    journal(summaries, now: now, index: index)
                }
                .padding(.horizontal)
                .padding(.bottom, 32)
            }
            .background { AppBackground() }
            .navigationTitle("History")
            .sheet(isPresented: $showHistoryZone) {
                HistoryZonePicker(selection: $historyZone)
            }
            .onChange(of: range) { selectedDay = nil }
        }
    }

    private var hasOlderRecords: Bool {
        events.contains { event in
            guard let date = event.scheduledAt, let med = event.medication,
                  med.scheduleKind == .daily || med.scheduleKind == .weekdays else { return false }
            return event.doseKey == DoseKey.make(med.id, date, local: false)
        }
    }

    private func report(_ summaries: [DoseBoard.DaySummary], scheduled: Int, taken: Int,
                        streaks: DoseBoard.Streaks) -> some View {
        let fraction = scheduled > 0 ? Double(taken) / Double(scheduled) : 0
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                ProgressRing(progress: fraction, lineWidth: 8, tint: theme.accent)
                    .frame(width: 72, height: 72)
                    .overlay {
                        Text(scheduled == 0 ? "—" : fraction.formatted(.percent.precision(.fractionLength(0))))
                            .font(.headline.monospacedDigit())
                    }
                VStack(alignment: .leading, spacing: 5) {
                    Eyebrow("Adherence")
                    Text("\(taken) of \(scheduled) taken").font(.title3.bold())
                    Text("Last \(range) days").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            chart(summaries)
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack { streakLabels(streaks) }
                VStack(alignment: .leading, spacing: 10) { streakLabels(streaks) }
            }
            .font(.subheadline.weight(.medium))
        }
        .padding(20)
        .cardGlass(cornerRadius: 32)
    }

    @ViewBuilder
    private func streakLabels(_ streaks: DoseBoard.Streaks) -> some View {
        Label("\(streaks.current) day streak", systemImage: "flame.fill")
        Spacer(minLength: 0)
        Label("Best · \(streaks.best)", systemImage: "trophy.fill")
    }

    private func chart(_ summaries: [DoseBoard.DaySummary]) -> some View {
        Chart(summaries) { summary in
            BarMark(x: .value("Day", summary.day, unit: .day), y: .value("Taken", (summary.adherence ?? 0) * 100))
                .foregroundStyle(summary.isComplete ? theme.accent.gradient : Color.orange.gradient)
                .cornerRadius(6)
                .opacity(isSelected(summary.day) ? 1 : 0.28)
        }
        .chartYScale(domain: 0...100)
        .chartYAxis {
            AxisMarks(values: [0.0, 50.0, 100.0]) { value in
                AxisGridLine()
                AxisValueLabel { if let v = value.as(Double.self) { Text("\(Int(v))%") } }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: range > 14 ? 5 : (range > 7 ? 2 : 1))) { _ in
                AxisValueLabel(format: .dateTime.day(), centered: true)
            }
        }
        .chartXSelection(value: $selectedDay)
        .frame(height: 140)
        .animation(.snappy, value: range)
    }

    private func isSelected(_ day: Date) -> Bool {
        guard let selectedDay else { return true }
        return Calendar.current.isDate(day, inSameDayAs: selectedDay)
    }

    @ViewBuilder
    private func journal(_ summaries: [DoseBoard.DaySummary], now: Date, index: [String: DoseEvent]) -> some View {
        HStack {
            Text("Dose log").font(.title2.bold())
            Spacer()
            if selectedDay != nil {
                Button("All days") { selectedDay = nil }.buttonStyle(.glass)
            } else {
                Text("Select a bar to filter").font(.caption).foregroundStyle(.secondary)
            }
        }
        let days = summaries.reversed().filter { isSelected($0.day) }
        ForEach(days) { summary in
            let items = DoseBoard.items(on: summary.day, meds: meds, events: events, now: now, history: index)
                .filter { $0.state != .upcoming }
            if !items.isEmpty || selectedDay != nil {
                DayCard(day: summary.day, items: items, summary: summary)
            }
        }
        if events.isEmpty && !summaries.contains(where: { $0.scheduled > 0 }) && selectedDay == nil {
            ContentUnavailableView("No doses yet", systemImage: "calendar")
        }
    }
}

private struct DayCard: View {
    let day: Date
    let items: [DoseItem]
    let summary: DoseBoard.DaySummary

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                if summary.isComplete {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                } else if summary.scheduled > 0 {
                    Text("\(summary.taken)/\(summary.scheduled)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            if items.isEmpty {
                Text("No doses this day").foregroundStyle(.secondary)
            }
            ForEach(items) { item in
                HStack(spacing: 10) {
                    if let med = item.medication {
                        PillView(med: med, size: 26)
                    } else {
                        Circle().fill(Color(hex: item.colorHex)).frame(width: 14, height: 14).frame(width: 26)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.medName).font(.subheadline.weight(.medium))
                        Text(item.scheduledAt.map { $0.shortTime } ?? "As needed")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    StateBadge(state: item.state)
                }
            }
        }
        .padding(18)
        .cardGlass(cornerRadius: 24)
    }

    private var title: String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month().day())
    }
}

/// Only resolves records created before calendar dose keys were available.
private struct HistoryZonePicker: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: String
    @State private var search = ""

    private var zones: [String] {
        TimeZone.knownTimeZoneIdentifiers.filter {
            search.isEmpty || $0.replacingOccurrences(of: "_", with: " ").localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row("Automatic", id: "")
                } footer: {
                    Text("Automatic matches older logs when only one scheduled time fits. If a logged dose still appears missed, select the time zone you used when logging it. This affects history and streaks only. Your reminders and original records stay unchanged.")
                }
                Section("Original time zone") {
                    ForEach(zones, id: \.self) { id in
                        row(id.replacingOccurrences(of: "_", with: " "), id: id)
                    }
                }
            }
            .searchable(text: $search, prompt: "Search by city or region")
            .navigationTitle("Earlier time zone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    private func row(_ name: String, id: String) -> some View {
        Button {
            selection = id
            dismiss()
        } label: {
            HStack {
                Text(name).foregroundStyle(.primary)
                Spacer()
                if selection == id { Image(systemName: "checkmark") }
            }
        }
    }
}
