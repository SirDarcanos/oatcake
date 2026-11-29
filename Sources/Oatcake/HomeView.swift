import AppKit
import OatcakeCore
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                // No record button of its own: the sidebar’s Record a call (or Return to the call) is beside it.
                Text("Home").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                let firstLaunch = isFirstLaunch
                if firstLaunch { welcome }
                // On a first launch the welcome says how to connect a calendar, and there are no to-dos
                // yet: their empty sections would only say so again.
                if !firstLaunch || model.calendar.hasCalendars { upcoming }
                if model.config.todosEnabled, !firstLaunch || !model.library.todoItems.isEmpty { TodosView(homePreview: true) }
            }
            .padding(28)
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var upcoming: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                heading("Upcoming")
                Spacer()
                if model.calendar.hasCalendars {
                    Button { model.calendar.refresh(force: true) } label: {
                        Image(systemName: "arrow.clockwise")
                            .symbolEffect(.rotate, isActive: model.calendar.fetching && !reduceMotion)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Refresh calendars")
                    .help("Refresh calendars (⌘R)")
                    .disabled(model.calendar.fetching)
                }
            }
            if model.calendar.hasCalendars {
                let now = model.calendar.now
                let events = upcomingCalls(model.calendar.events, at: now)
                let next = events.first { $0.startDate > now }
                let timeWidth = upcomingTimeWidth(events, next: next, now: now, recording: model.recording)
                UpcomingNote(empty: events.isEmpty)
                if !events.isEmpty {
                    // The sidebar's rows, with room beside them to join the call under way or the next one.
                    rows {
                        ForEach(events) { event in
                            if event.id != events.first?.id { Divider() }
                            HStack(spacing: 12) {
                                UpcomingRow(event: event, next: next, now: now, timeWidth: timeWidth)
                                if event.startDate <= now || event.id == next?.id, let link = event.callLink, let url = URL(string: link) {
                                    Button { NSWorkspace.shared.open(url) } label: {
                                        Label("Join the call", systemImage: "video")
                                    }
                                    .accessibilityLabel("Join the call: \(event.title)")
                                }
                            }
                            .padding(.vertical, 8)
                        }
                    }
                }
            } else {
                Text("Connect your calendar to see what’s coming up.").foregroundStyle(.secondary)
                Button("Connect calendar") { showSettingsPane(.calendar, openSettings) }
            }
        }
    }

    /// Nothing recorded or imported yet: no meetings, and no recording on its way to being one.
    private var isFirstLaunch: Bool {
        guard let tree = model.library.tree else { return false }
        return tree.allMeetings.isEmpty && model.jobs.list.isEmpty && model.recording.live == nil && model.library.importingRecording == nil
    }

    /// What Oatcake does and where to start, until the first meeting is there.
    private var welcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                heading("Welcome to Oatcake")
                Text("Oatcake records a call, transcribes it, tells the voices apart and writes a summary and to-dos from it. The models run on this Mac, so the call stays on it.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            step(1, "Your name", "Labels your side of every transcript. Oatcake starts with the name on this Mac’s account.") {
                TextField("Your name", text: Binding(get: { model.config.myName }, set: { name in model.saveConfig(with(model.config) { $0.myName = name }) }),
                          prompt: Text("Your name"))
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)
            }
            step(2, "Your calendar, if you like", model.calendar.hasCalendars
                 ? "Connected: your next calls are under Upcoming."
                 : "Your next calls on Home and in the sidebar, a reminder before each, and a call’s title and people filled in when you record it.") {
                if !model.calendar.hasCalendars {
                    Button("Connect calendar") { showSettingsPane(.calendar, openSettings) }
                }
            }
            step(3, "Record a call", "Tell the people on the call that you’re recording. Record a call says what it needs to download before it starts.") {
                HStack(spacing: 14) {
                    Button { model.newRecording() } label: { Label("Record a call", systemImage: "circle.fill") }
                        .buttonStyle(.borderedProminent)
                    Button("Import a recording…") { model.importRecording() }
                        .buttonStyle(.link)
                        .help("An audio or video file of a call made elsewhere")
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.line).allowsHitTesting(false) }
    }

    /// One step of the welcome: its number, what it is, a line about it, and what to do.
    private func step<Action: View>(_ number: Int, _ title: String, _ detail: String, @ViewBuilder action: () -> Action) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)").font(.callout.weight(.semibold)).foregroundStyle(.secondary).monospacedDigit()
                .frame(width: 16, alignment: .trailing)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                action()
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
    }

    private func rows<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(.horizontal, 14)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.line).allowsHitTesting(false) }
    }
}
