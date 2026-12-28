import SwiftUI

struct WelcomeView: View {
    var onFinish: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var working = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                DoseDial(tint: theme.accent, size: 132, minute: 8) {
                    PillView(shape: .capsule, color: theme.accent, secondary: .white, size: 94)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 16)
                VStack(alignment: .leading, spacing: 8) {
                    Eyebrow("Welcome to PillNag")
                    Text("Your day, one dose at a time.")
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                }
                VStack(spacing: 0) {
                    feature("alarm.fill", "Set reminders", "Alarms can ring through Silent mode and Focus.")
                    Divider().padding(.leading, 62)
                    feature("repeat", "Choose follow-ups", "Set how often to repeat or snooze an alert.")
                    Divider().padding(.leading, 62)
                    feature("lock.fill", "Keep a private log", "Your medication history stays on this iPhone.")
                }
                .cardGlass(cornerRadius: 30)
            }
            .padding(24)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 12) {
                Button {
                    Task { await enable() }
                } label: {
                    Label(working ? "Requesting access…" : "Enable alarms", systemImage: "bell.fill")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                Button("Not now") { finish() }.buttonStyle(.glass)
            }
            .disabled(working)
            .padding()
        }
        .background { AppBackground() }
    }

    private func feature(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(theme.accent)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
    }

    private func enable() async {
        working = true
        let alarms = await AlarmBackend.requestAuthorization()
        if !alarms {
            await NotificationBackend.requestAuthorization()
        }
        working = false
        finish()
    }

    private func finish() {
        onFinish()
        NagScheduler.shared.requestReschedule()
        dismiss()
    }
}
