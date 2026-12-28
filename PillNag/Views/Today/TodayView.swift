import SwiftUI
import SwiftData

extension DoseState {
    var isTaken: Bool {
        if case .taken = self { return true }
        return false
    }

    var needsAttention: Bool {
        switch self {
        case .due, .overdue: return true
        case .snoozed(let until): return until <= .now
        default: return false
        }
    }
}

struct TodayView: View {
    @Environment(\.theme) private var theme
    @Query(sort: \Medication.sortOrder) private var allMeds: [Medication]
    @AppStorage(SettingsKey.historyZone) private var historyZone = ""
    @Query(sort: \DoseEvent.actionAt, order: .reverse) private var events: [DoseEvent]

    @State private var showAdd = false
    @State private var refillMed: Medication?
    @State private var feedbackTick = 0

    private var meds: [Medication] { allMeds.filter { !$0.isArchived } }

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                content(now: context.date)
            }
            .background { AppBackground() }
            .navigationTitle("PillNag")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add medication")
                }
            }
            .sheet(isPresented: $showAdd) { MedEditorView(med: nil) }
            .sheet(item: $refillMed) { RefillSheet(med: $0) }
            .sensoryFeedback(.success, trigger: feedbackTick)
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        let history = DoseBoard.historyIndex(meds: meds, events: events, now: now,
                                             originalZone: TimeZone(identifier: historyZone))
        let items = DoseBoard.items(on: now, meds: meds, events: events, now: now, history: history)
        let scheduled = DoseBoard.carryOver(meds: meds, events: events, now: now) + items.filter { $0.scheduledAt != nil }
        let streak = DoseBoard.streaks(meds: meds, events: events, now: now, history: history).current
        let lowSupply = meds.filter(\.isLowSupply)
        let asNeeded = meds.filter { $0.scheduleKind == .asNeeded }

        let pending = scheduled.filter { $0.state.isActionable }
        let logged = scheduled.filter { $0.state.isResolved }
        let focus = nextUp(pending)
        let remaining = pending.filter { $0.id != focus?.id }

        ScrollView {
            LazyVStack(spacing: 16) {
                if meds.isEmpty {
                    EmptyMedsCard { showAdd = true }
                } else {
                    TodayHeader(now: now, scheduled: scheduled, streak: streak)

                    if let ultra = DoseBoard.ultraStatus(for: scheduled, now: now) {
                        UltraBanner(status: ultra)
                            .transition(.blurReplace)
                    }

                    if let focus {
                        DoseCard(item: focus, onAction: { feedbackTick += 1 })
                            .transition(.blurReplace)
                    } else {
                        Label(scheduled.isEmpty ? "No doses scheduled today" : "All scheduled doses logged",
                              systemImage: scheduled.isEmpty ? "calendar" : "checkmark.seal.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                            .cardGlass()
                    }

                    ForEach(lowSupply) { med in
                        LowSupplyBanner(med: med) { refillMed = med }
                    }

                    doseGroup("Still to log", items: remaining)
                    doseGroup("Logged", items: logged)

                    if !asNeeded.isEmpty {
                        SectionTitle("As needed")
                        ForEach(asNeeded) { med in
                            AsNeededCard(med: med, takenToday: items.filter { $0.medID == med.id && $0.scheduledAt == nil })
                        }
                    }
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 32)
            .animation(.spring(response: 0.45, dampingFraction: 0.82), value: items.map { "\($0.id)\($0.state)" })
        }
    }

    @ViewBuilder
    private func doseGroup(_ title: String, items: [DoseItem]) -> some View {
        if !items.isEmpty {
            SectionTitle(title, trailing: String(items.count))
            VStack(spacing: 0) {
                ForEach(items) { item in
                    DoseRow(item: item, onAction: { feedbackTick += 1 })
                    if item.id != items.last?.id { Divider().padding(.leading, 70) }
                }
            }
            .padding(.vertical, 6)
            .cardGlass()
        }
    }

    private func nextUp(_ items: [DoseItem]) -> DoseItem? {
        items.first { $0.state.needsAttention } ?? items.first { $0.state.isActionable }
    }
}

// MARK: - Header

private struct TodayHeader: View {
    @Environment(\.theme) private var theme
    @Environment(\.timeZone) private var timeZone
    let now: Date
    let scheduled: [DoseItem]
    let streak: Int

    var body: some View {
        let taken = scheduled.filter { $0.state.isTaken }.count
        VStack(alignment: .leading, spacing: 12) {
            let date = now.formatted(.dateTime.weekday(.wide).month().day())
            let zone = timeZone.abbreviation(for: now) ?? timeZone.identifier
            Eyebrow("\(date) · \(zone)")
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("\(date), \(timeZone.identifier)")
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("Today").font(.system(.largeTitle, design: .rounded, weight: .bold)).fixedSize()
                    Spacer()
                    StreakChip(days: streak).fixedSize()
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Today").font(.system(.largeTitle, design: .rounded, weight: .bold))
                    StreakChip(days: streak)
                }
            }
            if !scheduled.isEmpty {
                HStack(spacing: 10) {
                    HStack(spacing: 3) {
                        ForEach(scheduled) { item in
                            Capsule().fill(segment(item.state)).frame(height: 8)
                        }
                    }
                    .accessibilityHidden(true)
                    Text("\(taken) of \(scheduled.count) taken")
                        .font(.subheadline.weight(.medium)).monospacedDigit()
                        .contentTransition(.numericText())
                }
            }
        }
        .padding(.horizontal, 4)
        .animation(.snappy, value: taken)
    }

    private func segment(_ state: DoseState) -> Color {
        switch state {
        case .taken: theme.accent
        case .skipped: .secondary
        case .overdue: .orange
        default: .primary.opacity(0.12)
        }
    }
}

struct DoseCard: View {
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    let item: DoseItem
    var onAction: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Eyebrow(item.state.needsAttention ? "Due dose" : "Up next")
                Spacer()
                StateBadge(state: item.state)
            }
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                VStack(alignment: .leading, spacing: 6) {
                    if !Calendar.current.isDateInToday(item.displayTime) {
                        Text(item.displayTime.formatted(.dateTime.weekday().month().day()))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                    }
                    Text(item.displayTime.shortTime)
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .monospacedDigit().minimumScaleFactor(0.72)
                    Text(item.medName).font(.title2.weight(.semibold))
                    if !item.medDose.isEmpty {
                        Text(item.medDose).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let med = item.medication {
                    DoseDial(tint: med.color, size: 104, minute: Calendar.current.component(.minute, from: item.displayTime)) {
                        PillView(med: med, size: 68)
                    }
                }
            }
            if let med = item.medication, let at = item.scheduledAt {
                VStack(spacing: 12) {
                    Button {
                        perform { DoseActions.markTaken(med, scheduledAt: at) }
                    } label: {
                        Label("Mark taken", systemImage: "checkmark")
                            .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 5)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    HStack(spacing: 12) {
                        if item.state != .upcoming {
                            Button {
                                perform { DoseActions.snooze(med, scheduledAt: at) }
                            } label: {
                                Label("Snooze", systemImage: "zzz").frame(maxWidth: .infinity)
                            }
                        }
                        Button {
                            perform { DoseActions.skip(med, scheduledAt: at) }
                        } label: {
                            Label("Skip", systemImage: "forward.end").frame(maxWidth: .infinity)
                        }
                    }
                    .controlSize(.large)
                    .buttonStyle(.glass)
                }
            }
        }
        .padding(20)
        .cardGlass(cornerRadius: 34)
    }

    private func perform(_ action: () -> Void) {
        withAnimation(.spring(response: 0.5, dampingFraction: 0.75)) { action() }
        onAction()
    }
}

// MARK: - Dose row (schedule list)

/// Compact one-line dose with a single quick action; Snooze/Skip live in the context menu.
struct DoseRow: View {
    @Environment(\.theme) private var theme
    let item: DoseItem
    var onAction: () -> Void = {}

    var body: some View {
        HStack(spacing: 12) {
            DoseBadge(item: item, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.medName).font(.headline)
                DoseSubtitle(item: item)
                StateBadge(state: item.state).padding(.top, 3)
            }
            Spacer(minLength: 0)
            trailingButton
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(.rect)
        .contextMenu { menu }
    }

    @ViewBuilder
    private var trailingButton: some View {
        if item.state.isActionable, let med = item.medication {
            Button {
                perform { DoseActions.markTaken(med, scheduledAt: item.scheduledAt) }
            } label: {
                Image(systemName: "checkmark")
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .glassEffect(.regular.tint(theme.accent).interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Mark taken")
        } else if let event = item.event {
            Button {
                perform { DoseActions.undo(event) }
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.subheadline.bold())
                    .frame(width: 44, height: 44)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Undo")
        }
    }

    @ViewBuilder
    private var menu: some View {
        if item.state.isActionable, let med = item.medication {
            Button("Taken", systemImage: "checkmark") {
                perform { DoseActions.markTaken(med, scheduledAt: item.scheduledAt) }
            }
            if let at = item.scheduledAt {
                Button("Snooze", systemImage: "zzz") {
                    perform { DoseActions.snooze(med, scheduledAt: at) }
                }
                Button("Skip", systemImage: "forward.end") {
                    perform { DoseActions.skip(med, scheduledAt: at) }
                }
            }
        } else if let event = item.event {
            Button("Undo", systemImage: "arrow.uturn.backward") {
                perform { DoseActions.undo(event) }
            }
        }
    }

    private func perform(_ action: () -> Void) {
        withAnimation(.spring(response: 0.5, dampingFraction: 0.75)) { action() }
        onAction()
    }
}

private struct DoseBadge: View {
    let item: DoseItem
    let size: CGFloat

    var body: some View {
        if let med = item.medication {
            MedBadge(med: med, size: size)
        } else {
            Circle()
                .fill(Color(hex: item.colorHex).gradient)
                .frame(width: size * 0.6, height: size * 0.6)
                .frame(width: size, height: size)
        }
    }
}

/// "6:30 PM · 10 mg" — the separator only appears when there's a dose.
private struct DoseSubtitle: View {
    let item: DoseItem

    var body: some View {
        Text(parts.joined(separator: " · "))
            .font(.subheadline)
            .foregroundStyle(.secondary)

    }

    private var parts: [String] {
        var parts: [String] = []
        if let at = item.scheduledAt { parts.append(Calendar.current.isDateInToday(at) ? at.shortTime : at.formatted(.dateTime.weekday().hour().minute())) }
        if !item.medDose.isEmpty { parts.append(item.medDose) }
        return parts
    }
}

// MARK: - As needed

private struct AsNeededCard: View {
    @Environment(\.theme) private var theme
    let med: Medication
    let takenToday: [DoseItem]
    @State private var tick = 0

    var body: some View {
        HStack(spacing: 14) {
            MedBadge(med: med, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(med.name).font(.headline)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 0)
            Button {
                withAnimation(.bouncy) { DoseActions.markTaken(med, scheduledAt: nil) }
                tick += 1
            } label: {
                Label("Take", systemImage: "plus")
            }
            .buttonStyle(.glassProminent)
            .sensoryFeedback(.success, trigger: tick)
        }
        .padding(14)
        .cardGlass(cornerRadius: 24)
    }

    private var subtitle: String {
        let count = takenToday.count
        if let last = takenToday.map(\.displayTime).max() {
            return "\(count)× today · last \(last.shortTime)"
        }
        return med.dose.isEmpty ? "Not taken today" : "\(med.dose) · not taken today"
    }
}

// MARK: - Empty state

struct EmptyMedsCard: View {
    @Environment(\.theme) private var theme
    var onAdd: () -> Void
    @State private var bounce = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "pills.fill")
                .font(.system(size: 56))
                .foregroundStyle(theme.accent.gradient)
                .symbolEffect(.bounce, value: bounce)
            Text("No medications yet").font(.title3.bold())
            Text("Add a medication to set up reminders and keep a daily log.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(action: onAdd) {
                Label("Add medication", systemImage: "plus").padding(.horizontal, 8)
            }
            .buttonStyle(.glassProminent)
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .cardGlass(cornerRadius: 32)
        .padding(.top, 40)
        .onAppear { bounce.toggle() }
    }
}
