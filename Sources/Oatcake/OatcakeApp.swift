import AppKit
import OatcakeCore
import SwiftUI
import UserNotifications

struct OatcakeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        // Before the window, and its split view, is made.
        forgetSavedColumns()
    }

    var body: some Scene {
        Window("Oatcake", id: "main") {
            ContentView()
                .environment(delegate.model)
                // Narrow enough to sit beside the call on half a laptop's screen. A toolbar with more
                // than fits puts the rest in its » menu, rather than setting the window's width.
                .frame(minWidth: 720, minHeight: 560)
        }
        .defaultSize(width: 1440, height: 880)
        // As in Mail: one toolbar across the columns, the meeting list's folder named over the list.
        .windowToolbarStyle(.unified)
        .commands {
            // View › Hide Sidebar (⌃⌘S), as in Mail.
            SidebarCommands()
            AppCommands(model: delegate.model)
        }

        // Settings is its own window, like a Mac app's Settings. Changes apply as they're made.
        Settings {
            SettingsView()
                .environment(delegate.model)
        }
    }
}

/// What File › Move to Trash does: the meetings selected in the list, or the folder or meeting
/// selected in the sidebar, while that has the keyboard. Anywhere else the command is off, and ⌘⌫
/// keeps its usual meaning (in a text field, say).
struct TrashMeetingsKey: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    var trashMeetings: (() -> Void)? {
        get { self[TrashMeetingsKey.self] }
        set { self[TrashMeetingsKey.self] = newValue }
    }
}

private struct TodoStatusKey: FocusedValueKey {
    typealias Value = Binding<TodosView.Status>
}

extension FocusedValues {
    var todoStatus: Binding<TodosView.Status>? {
        get { self[TodoStatusKey.self] }
        set { self[TodoStatusKey.self] = newValue }
    }
}

/// The menus: File, Edit's Find and Search, View's tabs and text sizes, Go, Meeting, Recording and Help.
/// What's in them is drawn by views, which see the model change and keep each item's greyed state up to date.
struct AppCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @FocusedValue(\.trashMeetings) private var trashMeetings
    @AppStorage(TextScale.key) private var textScale = 1.0
    let model: AppModel

    var body: some Commands {
        // The menus are built at launch, before (and whether or not) the window is: this is where
        // the app learns how to open it (and Settings), for the menu bar item, reminders and launch itself.
        let _ = model.openMainWindow = { openWindow(id: "main") }
        let _ = model.openSettingsWindow = { openSettings() }
        CommandGroup(replacing: .newItem) {
            FileItems(model: model, trash: trashMeetings)
        }
        // View › the open meeting’s tabs or the To-dos filters, and the size of reading text.
        CommandGroup(before: .toolbar) {
            TabItems(model: model)
            Divider()
            Button("Bigger Text") { textScale = TextScale.bigger(textScale) }.keyboardShortcut("+").disabled(textScale >= TextScale.steps.last!)
            Button("Smaller Text") { textScale = TextScale.smaller(textScale) }.keyboardShortcut("-").disabled(textScale <= TextScale.steps.first!)
            Button("Actual Size") { textScale = 1 }.keyboardShortcut("0").disabled(textScale == 1)
            Divider()
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            FindItems(model: model)
        }
        CommandMenu("Go") { GoItems(model: model) }
        CommandMenu("Meeting") { MeetingMenu(model: model) }
        CommandMenu("Recording") { RecordingItems(model: model) }
        CommandGroup(replacing: .help) {
            Button("Oatcake Help") { NSWorkspace.shared.open(URL(string: "https://github.com/a8cteam51/oatcake/tree/trunk/docs")!) }
        }
    }
}

private struct FileItems: View {
    let model: AppModel
    let trash: (() -> Void)?

    var body: some View {
        // The sidebar's own buttons for these sit in section headers, out of reach of the keyboard and VoiceOver.
        Button("New Folder") { model.wantsNewFolder = true; model.showWindow() }.keyboardShortcut("n", modifiers: [.command, .shift])
        Button("Refresh Calendars") { model.calendar.refresh(force: true) }.keyboardShortcut("r").disabled(!model.calendar.hasCalendars)
        Divider()
        // An audio or video file made elsewhere, as Settings › Storage offers too.
        Button("Import Recording…") { model.showWindow(); model.importRecording() }.disabled(model.library.isImporting)
        Divider()
        // As in Finder. A menu command, because a key handler on the list didn't answer to ⌘⌫.
        Button("Move to Trash") { trash?() }.keyboardShortcut(.delete, modifiers: .command).disabled(trash == nil)
    }
}

/// The number keys select a tab or a filter depending on the page, never both.
private struct TabItems: View {
    @FocusedBinding(\.todoStatus) private var todoStatus
    let model: AppModel

    var body: some View {
        if model.selection == .todos {
            ForEach(Array(TodosView.Status.allCases.enumerated()), id: \.offset) { i, status in
                // Named in full: a menu item called just Open reads as a command.
                Button("\(status.title) To-dos") { todoStatus = status }
                    .keyboardShortcut(numberKey(i), modifiers: .command)
                    .disabled(todoStatus == nil || model.searching)
            }
        } else {
            let open = model.meetingInView
            ForEach(Array(MeetingTab.allCases.enumerated()), id: \.offset) { i, tab in
                Button(tab.menuName) { model.request(.tab(tab)) }
                    .keyboardShortcut(numberKey(i), modifiers: .command)
                    .disabled(!(open?.tabs.contains(tab) ?? false))
            }
        }
    }

    private func numberKey(_ index: Int) -> KeyEquivalent {
        KeyEquivalent(Character("\(index + 1)"))
    }
}

/// Edit › Find in the open meeting's tab, stepping through it, Search Meetings and Ask.
private struct FindItems: View {
    let model: AppModel

    var body: some View {
        let open = model.meetingInView
        Button("Find…") { model.request(.find) }.keyboardShortcut("f").disabled(open == nil)
        Button("Find Next") { model.request(.findNext) }.keyboardShortcut("g").disabled(!(open?.canFindNext ?? false))
        Button("Find Previous") { model.request(.findPrevious) }.keyboardShortcut("g", modifiers: [.command, .shift])
            .disabled(!(open?.canFindNext ?? false))
        Button("Search Meetings") { model.searchMeetings() }.keyboardShortcut("f", modifiers: [.command, .option])
        // Ask's column opens on Home and beside a meeting, once there's a meeting to ask about. The
        // item closes it too, and says so.
        let asking = model.selection == .home || open != nil
        let nothingToAsk = !asking || (model.library.tree?.allMeetings.isEmpty ?? true)
        Button(model.askShown ? "Hide Ask" : "Ask About Your Meetings") { model.showWindow(); model.toggleAsk() }.keyboardShortcut("l")
            .disabled(nothingToAsk)
        // The same questions as the menu on Ask's field (Settings › Summaries).
        let saved = model.config.askQuestionChoices
        Menu("Ask a Saved Question") {
            ForEach(saved, id: \.self) { question in Button(question.name) { model.askSaved(question) } }
        }
        .disabled(nothingToAsk || saved.isEmpty || model.ask.running != nil)
    }
}

private struct GoItems: View {
    let model: AppModel

    var body: some View {
        // After following a link: a to-do's, a citation in Ask, a search result, a person's name.
        Button("Back") { model.goBack() }.keyboardShortcut("[").disabled(!model.canGoBack)
        Button("Forward") { model.goForward() }.keyboardShortcut("]").disabled(!model.canGoForward)
        Divider()
        Button("Home") { model.showWindow(); model.selection = .home }
        Button("To-dos") { model.showWindow(); model.selection = .todos }.disabled(!model.config.todosEnabled)
        Button("People") { model.showWindow(); model.selection = .people }
        Button("All Meetings") { model.showWindow(); model.openFolder("") }
    }
}

/// The open meeting's commands, as in its ⋯ menu; greyed out while no meeting is open.
private struct MeetingMenu: View {
    let model: AppModel

    var body: some View {
        let node = model.meetingInView.flatMap { model.library.tree?.find($0.path) }
        MeetingMenuItems(model: model, node: node, showsDraftShortcut: true)
    }
}

private struct RecordingItems: View {
    let model: AppModel

    var body: some View {
        let recording = model.recording
        // As the live screen's Stop: not before audio has arrived (that's Cancel), nor once the recorder has failed.
        let canStop = recording.live != nil && recording.recorderFailure == nil && recording.state != .starting
        let call: URL? = {
            if let link = recording.liveCallLink { return link }
            if case .new(let event?) = model.selection { return event.callLink.flatMap(URL.init(string:)) }
            return nil
        }()
        Button("Record a Call…") { model.newRecording() }.keyboardShortcut("n")
        // One item, named for what it would do: greyed out when there's nothing to pause, and while
        // the recorder is still doing what was last asked.
        Button(recording.paused ? "Resume Recording" : "Pause Recording") { recording.setPaused(!recording.paused) }
            .disabled(!recording.canPause || recording.pauseAsk != nil)
        Button("Stop Recording…") { model.stopFromMenuBar() }.keyboardShortcut("r", modifiers: [.command, .shift]).disabled(!canStop)
        Divider()
        Button("Join Call") { if let call { NSWorkspace.shared.open(call) } }.disabled(call == nil)
        Button("Show Live Notes") { model.showWindow(); model.selection = .live }.disabled(recording.live == nil)
        Divider()
        // Not only during a call: people are often told before recording starts.
        Button("Copy Recording Notice") { model.copyRecordingNotice() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    lazy var model = AppModel()
    /// Looks every couple of seconds for the end of the work that kept Oatcake open with no window.
    private var waitingToQuit: Timer?
    private var waitingForSave: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        Reminders.register()
        MainActor.assumeIsolated { model.start() }
        // Oatcake always opens with its window. macOS remembers a window that was closed when the app
        // quit (it can be quit from the menu bar that way) and would otherwise open with nothing to see.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            MainActor.assumeIsolated {
                if !NSApp.windows.contains(where: { $0.identifier?.rawValue == "main" && $0.isVisible }) { self.model.showWindow() }
                // Settings that couldn't be read: Oatcake is on its defaults, and says so once the window is up.
                if let problem = self.model.takeConfigProblem() {
                    let alert = NSAlert()
                    alert.messageText = "Oatcake’s settings couldn’t be read"
                    alert.informativeText = problem
                    alert.runModal()
                }
            }
        }
    }

    /// With Settings › General › Run in the background on, closing the last window leaves Oatcake in
    /// the menu bar, out of the Dock, still checking for calls; showWindow brings the Dock icon back.
    /// With it off, closing the last window quits, but not under work that's still going (a call
    /// being recorded or analysed, a summary being written, an import, a model on its way down):
    /// Oatcake stays until that has ended, then quits. Opening a window again calls that off.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        waitingToQuit?.invalidate()
        if model.config.runInBackground {
            // With no windows to switch to, leave only the menu bar item for reopening Oatcake.
            sender.setActivationPolicy(.accessory)
            return false
        }
        guard model.hasWorkInFlight else { return true }

        // Closing a window must not interrupt a recording or work needed to save it.
        waitingToQuit = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.model.config.runInBackground || NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) {
                    self.waitingToQuit?.invalidate()
                } else if !self.model.hasWorkInFlight {
                    self.waitingToQuit?.invalidate()
                    NSApp.terminate(nil)
                }
            }
        }
        return false
    }

    /// Quitting asks first when it would end a recording or interrupt work that's under way.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            // Typing from the last moments is written first, so the question knows what couldn't be.
            model.saveEdits()
            guard let question = model.quitQuestion else { return .terminateNow }
            let alert = NSAlert()
            alert.messageText = question.title
            alert.informativeText = question.text
            alert.addButton(withTitle: question.ok)
            alert.addButton(withTitle: "Cancel")
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
            // A meeting being written from a call is finished first: quitting part-way would leave it
            // half written. The wait runs in the run loop's common modes, which AppKit keeps turning
            // while it waits for this reply.
            guard model.jobs.saving > 0 else { return .terminateNow }
            let saved = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.model.jobs.saving == 0 else { return }
                    self.waitingForSave?.invalidate()
                    NSApp.reply(toApplicationShouldTerminate: true)
                }
            }
            waitingForSave = saved
            RunLoop.main.add(saved, forMode: .common)
            return .terminateLater
        }
    }

    /// Opening Oatcake again (including from a pinned Dock icon) brings its window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { MainActor.assumeIsolated { model.showWindow() } }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            model.saveEdits()
            model.recording.stopAllRecorders()
        }
    }

    /// Reminders show even while Oatcake is in front.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        // What was pressed, read here: the response itself doesn't cross to the main actor.
        let request = response.notification.request
        let category = request.content.categoryIdentifier
        let action = response.actionIdentifier
        let id = request.identifier
        await MainActor.run { pressed(category: category, action: action, id: id) }
    }

    private func pressed(category: String, action: String, id: String) {
        // "On a call?": its button starts recording; clicking it opens New recording.
        if category == Reminders.callCategory {
            if action == Reminders.recordAction {
                model.recording.recordCall()
            } else if action == UNNotificationDefaultActionIdentifier {
                model.newRecording(model.recording.noticedCallEvent)
            }
            return
        }
        // "The call seems to have ended": its button keeps the recording going; clicking it shows the call's notes.
        if category == Reminders.stopCategory {
            if action == Reminders.keepAction {
                model.recording.keepRecording()
            } else if action == UNNotificationDefaultActionIdentifier {
                model.showWindow()
                if model.recording.live != nil { model.selection = .live }
            }
            return
        }
        // "Ready to check who's who": clicking it opens that recording's Who's who, if it's still waiting.
        if let recording = Reminders.recording(readyToCheck: id) {
            guard action == UNNotificationDefaultActionIdentifier else { return }
            model.showWindow()
            if model.jobs.pending.contains(where: { $0.id == recording }) { model.selection = .job(recording) }
            return
        }
        guard category == Reminders.category else {
            // Anything else Oatcake says about a recording: clicking it opens Oatcake.
            if action == UNNotificationDefaultActionIdentifier { model.showWindow() }
            return
        }
        guard let event = currentEvent(forReminder: id, in: model.calendar.events) else {
            // The invite may have moved, been ignored or lost its last connected calendar.
            model.showWindow()
            if action == Reminders.startAction {
                model.toast("That call isn’t on your calendar any more, so nothing was opened or recorded.", isError: true)
            }
            return
        }
        if action == Reminders.startAction {
            model.recording.startFromEvent(event)
        } else if action == UNNotificationDefaultActionIdentifier {
            model.openEvent(event)
        }
    }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    /// The new title being typed for a meeting being renamed.
    @ViewState private var title = ""
    /// Renaming is being asked again after it failed: the title stays as typed.
    @ViewState private var keepTitle = false
    /// The sidebar is showing, in either layout: hidden in one, it stays hidden in the other.
    @AppStorage("sidebarShown") private var sidebarShown = true
    /// What the window's width has room for beside the sidebar.
    @ViewState private var room = Room()
    /// The sidebar is out of the way for lack of room, as in Mail: it comes back when there's room
    /// again (unless it was hidden on purpose), or when it's shown on purpose.
    @ViewState private var squeezed = false

    /// Measured against the window's whole width, Ask's column or not: whether Ask is open doesn't
    /// change the window's width, so it couldn't be what tells this to look again.
    private struct Room: Equatable {
        /// The meeting list and a meeting that can be read.
        var list = true
        /// Those and Ask's column: four columns with the sidebar.
        var listAndAsk = true
        /// A meeting (or Home) that can be read, and Ask's column.
        var ask = true
    }

    /// The window is too narrow for the sidebar beside the columns it has now. Without the meeting
    /// list or Ask's column, the sidebar stays: the window is no narrower than it and a screen.
    private var tooNarrow: Bool {
        if model.listShown { return !room.list }
        return model.askShown && !room.ask
    }

    var body: some View {
        @Bindable var model = model
        // Laid out as Mail is: folders, the meetings in the one chosen, and the meeting. Home, To-dos,
        // People, a recording, Who's who and a person's page have nothing to do with the meeting list, so they
        // sit beside the sidebar alone. A three-column split view can't hide only its middle column, so
        // the window has a three-column one while the list shows and a two-column one otherwise. (The
        // list and the meeting split inside a two-column one's right-hand pane would share out every
        // change in the window's width, and couldn't be told the list's width.)
        //
        // Both split views save their columns' frames under the one name, so each would find the
        // other's there. A split view with another number of columns was seen to discard them, but
        // nothing promises it, so they're removed before either split view is made
        // (forgetSavedColumns) and each column starts at the width KeepsWidth kept.
        let sidebarWidth = KeepsWidth(key: "sidebarWidth", range: 200...520, ideal: 260)
        let listWidth = KeepsWidth(key: "meetingListWidth", range: 220...560, ideal: 300)
        // At their narrowest, Ask and a meeting fit the narrowest window (720) once the sidebar has made way.
        let askWidth = KeepsWidth(key: "askWidth", range: 230...480, ideal: 320, inspector: true)
        // A meeting's column goes no narrower than its summary's text does, inside margins of 40 a
        // side. The sidebar makes way a few points before that (the dividers have a width too): a
        // split view that doesn't fit is laid out as wide as its columns, cut off at both edges, and
        // being no narrower than them would never be found too narrow.
        let page = SelectableMarkdown.narrowest + 84
        let needed = sidebarWidth.start + listWidth.start + page
        // Ask's column and its divider.
        let ask = askWidth.start + 1
        let neededBesideAsk = sidebarWidth.start + page + ask
        Group {
            if model.listShown {
                NavigationSplitView(columnVisibility: sidebar(hiddenAs: .doubleColumn)) {
                    SidebarView().modifier(sidebarWidth)
                } content: {
                    MeetingListView().modifier(listWidth)
                } detail: {
                    DetailView()
                }
            } else {
                NavigationSplitView(columnVisibility: sidebar(hiddenAs: .detailOnly)) {
                    SidebarView().modifier(sidebarWidth)
                } detail: {
                    DetailView()
                }
            }
        }
        // Ask's column, on the split view rather than in its detail column: Apple's inspector is the
        // window's full height there, with a section of the toolbar of its own over it for Ask's
        // title and buttons. (Inside a navigation structure it sits under the toolbar instead.) The
        // group hands it to whichever split view is showing.
        .inspector(isPresented: Binding(get: { model.askShown }, set: { shown in
            if shown {
                model.ask.show(meetingOpen: model.openMeetingPath != nil)
            } else if model.askShown {
                model.ask.open = false
            }
        })) {
            AskInspector().modifier(askWidth)
        }
        .onGeometryChange(for: Room.self) { geometry in
            let width = geometry.size.width
            return Room(list: width >= needed, listAndAsk: width >= needed + ask, ask: width >= neededBesideAsk)
        } action: { now in
            room = now
            if model.askCrowdsList == now.listAndAsk { model.askCrowdsList = !now.listAndAsk }
            squeezed = tooNarrow
        }
        .onChange(of: model.listShown) { squeezed = tooNarrow }
        .onChange(of: model.askShown) { squeezed = tooNarrow }
        // Search is modal: while it's open, the window behind it can't be worked through accessibility either.
        .accessibilityHidden(model.searching)
        .overlay { if model.searching { SearchOverlay() } }
        .overlay(alignment: .bottom) {
            // Only one that says something went wrong takes clicks (to dismiss it).
            if let text = model.toastText { ToastView(text: text, isError: model.toastIsError) { model.dismissToast() }.allowsHitTesting(model.toastIsError) }
        }
        .alert(model.confirmation?.title ?? "", isPresented: Binding(get: { model.confirmation != nil }, set: { if !$0, let id = model.confirmation?.id { model.endConfirmation(id) } }),
               presenting: model.confirmation) { confirmation in
            Button(confirmation.cancel, role: .cancel) {}
            Button(confirmation.ok, role: confirmation.destructive ? .destructive : nil) {
                // A failure (say, the recording had already stopped) is shown rather than lost.
                Task { do { try await confirmation.action() } catch { model.toast(error.localizedDescription, isError: true) } }
            }
            .keyboardShortcut(confirmation.destructive ? nil : .defaultAction)
        } message: { confirmation in
            Text(confirmation.text)
        }
        // Rename… from any of a meeting's menus.
        .onChange(of: model.renaming) {
            if let node = model.renaming, !keepTitle { title = meetingTitle(node) }
            keepTitle = false
        }
        .alert("Rename meeting", isPresented: Binding(get: { model.renaming != nil }, set: { if !$0 { model.renaming = nil } })) {
            TextField("Title", text: $title)
            Button("Rename") {
                guard let node = model.renaming, !model.library.retitle(node.path, to: title) else { return }
                askAgain { keepTitle = true; model.renaming = node }
            }
            .disabled(title.trimmed.isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Changes the meeting’s title and its folder’s name.")
        }
    }

    /// The sidebar shown or hidden. The two layouts name a hidden sidebar differently: with the list,
    /// the two columns left are the list and the meeting; without it, only the screen is left. In
    /// either, it makes way when the window is too narrow for the columns beside it (tooNarrow).
    private func sidebar(hiddenAs hidden: NavigationSplitViewVisibility) -> Binding<NavigationSplitViewVisibility> {
        // Read when asked, not when the binding was made: an older binding is still answered after
        // the sidebar has made way, and would take that for the person hiding it.
        let shown = { sidebarShown && !squeezed }
        return Binding(get: { shown() ? .all : hidden }, set: { visibility in
            let showing = visibility != hidden && visibility != .detailOnly
            // The split view hands back what it was given; only a change is the person's own.
            guard showing != shown() else { return }
            sidebarShown = showing
            squeezed = false
        })
    }
}

/// Where SwiftUI saves the main window's split view columns: the window's id, then the kind of split
/// view. The two-column and the three-column split views share it.
private let savedColumnFrames = "NSSplitView Subview Frames main, SidebarNavigationSplitView"

/// Removes the split view's saved columns before a split view is made: at launch, before the window
/// is, and as the selection changes to or from a screen with the meeting list, before the window is
/// drawn again with the other split view. Not while the window is being drawn, when a change to
/// the app's defaults would land in the middle of it.
@MainActor func forgetSavedColumns() {
    UserDefaults.standard.removeObject(forKey: savedColumnFrames)
}

/// A column that starts at the width it last had, in place of the split view's own saved frames
/// (see ContentView). Only a width the person drags it to is kept, not one the window forces on it.
/// The column's width has to be the last modifier: under the others, the split view ignored it and
/// opened the sidebar at 144 points, narrower than its minimum.
private struct KeepsWidth: ViewModifier {
    let key: String
    let range: ClosedRange<CGFloat>
    let ideal: CGFloat
    /// Ask's column, an inspector rather than one of the split view's own. Its width is kept here as
    /// theirs is, so it's the same in either split view whatever the system saves of it.
    var inspector = false
    /// The window's split view last resized its columns by moving a divider.
    @ViewState private var dividerMoved = false

    /// The width the column starts at: the one kept, or else its usual width.
    var start: CGFloat {
        let saved = CGFloat(UserDefaults.standard.double(forKey: key))
        return range.contains(saved) ? saved : ideal
    }

    @ViewBuilder func body(content: Content) -> some View {
        let kept = content
            // A divider dragged moves it; a window resized doesn't. The split view moves its dividers
            // itself too, as it lays out its columns (seen in a test), so a width is kept only while
            // the mouse is being dragged as well.
            .onReceive(NotificationCenter.default.publisher(for: NSSplitView.didResizeSubviewsNotification)) { note in
                guard (note.object as? NSView)?.window?.identifier?.rawValue == "main" else { return }
                dividerMoved = note.userInfo?["NSSplitViewDividerIndex"] != nil
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                guard dividerMoved, NSApp.currentEvent?.type == .leftMouseDragged, range.contains(width) else { return }
                UserDefaults.standard.set(Double(width), forKey: key)
            }
        if inspector {
            kept.inspectorColumnWidth(min: range.lowerBound, ideal: start, max: range.upperBound)
        } else {
            kept.navigationSplitViewColumnWidth(min: range.lowerBound, ideal: start, max: range.upperBound)
        }
    }
}

/// The right-hand pane. A screen without the meeting list beside it names itself in the window's
/// title; with the list, the title is the list's folder.
struct DetailView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            switch model.selection {
            // Until Oatcake has put back where it was (the Meetings folder is still being read).
            case .home, nil:
                HomeView()
                    .navigationTitle("Home")
                    // At the toolbar's trailing end, once there's something saved to ask about; a
                    // meeting's own toolbar has its own. Not while Ask is open: its toggle closes it.
                    .toolbar {
                        if model.canAsk && !model.askShown {
                            if #available(macOS 26, *) { ToolbarSpacer(.flexible) }
                            ToolbarItem(placement: .automatic) { AskButton() }
                        }
                    }
            case .meeting(let path, let jump):
                if let node = model.library.tree?.find(path), node.kind == .meeting {
                    let meeting = MeetingView(node: node, jump: jump)
                        .id(path + (jump.map { $0.nonce.uuidString } ?? ""))
                    if model.listShown {
                        meeting
                    } else {
                        // The list folded away for Ask, and its folder's name with it: the meeting names
                        // the window (the Window menu, Mission Control), but not in the toolbar, where its
                        // tabs lead as they do beside the list.
                        meeting
                            .navigationTitle(meetingTitle(node))
                            .toolbar(removing: .title)
                    }
                } else {
                    blank
                }
            case .todos:
                if model.config.todosEnabled { TodosView().navigationTitle("To-dos") } else { blank }
            case .people:
                PeopleView().navigationTitle("People")
            case .person(let name):
                // Made again for another person: what one page was showing (a to-do just ticked) isn't the next one's.
                PersonView(name: name).id(personKey(name))
            case .new(let event):
                // Made again only for another event: choosing the same one again keeps what's been typed.
                NewRecordingView(event: event).id(event?.id)
                    .navigationTitle("Record a call")
            case .live:
                if let rec = model.recording.live {
                    // The title once, in the toolbar, with its folder under it.
                    LiveView(rec: rec).navigationTitle(rec.title).navigationSubtitle(pathAbove(rec.folder ?? "", rec.title))
                } else {
                    blank
                }
            case .job(let id):
                Group {
                    if let rec = model.jobs.pending.first(where: { $0.id == id }) {
                        if rec.state == .processed, !model.jobs.isAnalysing(rec.id) {
                            ReviewView(rec: rec).id(rec.id)
                        } else {
                            ProcessingView(rec: rec).id(rec.id)
                        }
                    } else if let rec = model.jobs.unchecked.first(where: { $0.id == id }) {
                        // A meeting saved without checking who's who, having its voices named.
                        ReviewView(rec: rec).id(rec.id)
                    } else {
                        blank
                    }
                }
                .navigationTitle("Who’s who")
                // Its toolbar starts with what it is and which call, so the title isn't said twice there.
                .toolbar(removing: .title)
            case .folder:
                blank
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// An empty folder has its name here, with Record here, rather than leaving most of the window
    /// blank. The middle column then only says the folder is empty, so the button isn't there twice.
    /// Both in the system's empty-state layout, as Home's first launch is.
    private var blank: some View {
        let folder = model.library.tree.map { $0.find(model.folder) ?? $0 }
        let everything = folder?.path.isEmpty ?? true
        return ZStack {
            if let folder, newestIn(folder, 1).isEmpty {
                // The sidebar's symbol for it.
                EmptyState(title: everything ? "All meetings" : baseName(folder.path), symbol: everything ? "tray.full" : "folder") {
                    Button { model.newRecording() } label: { Label(everything ? "Record a call" : "Record here", systemImage: "circle.fill") }
                }
            } else if folder != nil {
                EmptyState(title: "No meeting open", symbol: "doc.text", description: "Select a meeting")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar { EmptyPaneToolbar() }
    }
}
