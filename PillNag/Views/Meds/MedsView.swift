import SwiftUI
import SwiftData

struct MedsView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(sort: \Medication.sortOrder) private var allMeds: [Medication]
    @State private var showAdd = false
    @State private var search = ""
    @State private var filter = Filter.active

    private enum Filter: String, CaseIterable {
        case active = "Active", low = "Low supply", archived = "Archived"
    }

    private var matching: [Medication] {
        allMeds.filter { med in
            let matches = search.isEmpty || med.name.localizedCaseInsensitiveContains(search)
                || med.dose.localizedCaseInsensitiveContains(search)
            guard matches else { return false }
            switch filter {
            case .active: return !med.isArchived
            case .low: return !med.isArchived && med.isLowSupply
            case .archived: return med.isArchived
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Picker("Medications", selection: $filter.animation(.snappy)) {
                        ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if allMeds.isEmpty {
                        EmptyMedsCard { showAdd = true }
                    } else if matching.isEmpty {
                        if !search.isEmpty {
                            ContentUnavailableView.search(text: search)
                        } else {
                            ContentUnavailableView(filter == .low ? "No refills due" : "No medications here",
                                                   systemImage: filter == .low ? "checkmark.seal" : "archivebox")
                        }
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 280 : 152),
                                                   spacing: 14)], spacing: 14) {
                            ForEach(matching) { med in
                                NavigationLink(value: med) { LibraryTile(med: med) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 32)
            }
            .background { AppBackground() }
            .navigationTitle("Library")
            .searchable(text: $search, prompt: "Name or dose")
            .navigationDestination(for: Medication.self) { MedDetailView(med: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add medication")
                }
            }
            .sheet(isPresented: $showAdd) { MedEditorView(med: nil) }
        }
    }
}

private struct LibraryTile: View {
    let med: Medication

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 20)
                    .fill(med.color.opacity(0.18).gradient)
                    .frame(height: 94)
                    .overlay { PillView(med: med, size: 76) }
                if med.isArchived || !med.nagEnabled {
                    Image(systemName: med.isArchived ? "archivebox" : "bell.slash")
                        .font(.caption.bold()).padding(10)
                        .accessibilityLabel(med.isArchived ? "Archived" : "Alarms off")
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(med.name).font(.headline).fixedSize(horizontal: false, vertical: true)
                if !med.dose.isEmpty { Text(med.dose).font(.subheadline) }
                Text(med.scheduleSummary).font(.caption).foregroundStyle(.secondary)
                if med.tracksSupply {
                    Label("\(med.pillsRemaining) left", systemImage: med.isLowSupply ? "exclamationmark.triangle.fill" : "shippingbox")
                        .font(.caption.bold())
                        .foregroundStyle(med.isLowSupply ? Color.orange : Color.primary)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(10)
        .contentShape(.rect)
        .cardGlass(cornerRadius: 28, interactive: true)
    }
}

struct RefillSheet: View {
    @Environment(\.dismiss) private var dismiss
    let med: Medication
    @State private var amount = 30

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    MedBadge(med: med, size: 68)
                    Text(med.name).font(.title2.bold())
                    HStack {
                        Text("\(med.pillsRemaining)")
                        Image(systemName: "arrow.right").font(.title3).foregroundStyle(.secondary)
                        Text("\(med.pillsRemaining + amount)").foregroundStyle(.tint)
                    }
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .contentTransition(.numericText())
                    .accessibilityLabel("\(med.pillsRemaining) now, \(med.pillsRemaining + amount) after refill")
                    Stepper("Add \(amount) pills", value: $amount, in: 1...9999)
                        .padding().cardGlass()
                    HStack {
                        ForEach([7, 14, 30, 90], id: \.self) { value in
                            Button("+\(value)") { amount = value }.buttonStyle(.glass)
                        }
                    }
                    Button {
                        DoseActions.refill(med, adding: amount)
                        dismiss()
                    } label: {
                        Text("Confirm refill").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .buttonStyle(.glassProminent)
                }
                .padding()
                .animation(.snappy, value: amount)
            }
            .background { AppBackground() }
            .navigationTitle("Refill")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) { dismiss() } label: { Image(systemName: "xmark") }
                }
            }
        }
        .presentationDetents([.fraction(0.65), .large])
        .sensoryFeedback(.increase, trigger: amount)
    }
}
