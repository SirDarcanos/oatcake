# How it works

```mermaid
flowchart TD
    subgraph record["1 · Record: OatcakeRecorder helper app"]
        mic["Your microphone<br/>mic.pcm"]
        sys["Everything the Mac plays<br/>system.pcm"]
        notes["Your notes<br/>notes.json"]
    end

    subgraph process["2 · Process: speech models on this Mac's Neural Engine (FluidAudio)"]
        asr["Silero VAD finds speech,<br/>Parakeet (or Bark, or SenseVoice)<br/>turns it into text"]
        voices["pyannote finds speaker turns,<br/>WeSpeaker fingerprints each voice<br/>→ speakers A, B, C…"]
        combine["Who said what<br/>call-audio text split by speaker turns;<br/>mic lines that echo the call dropped"]
        match["Voiceprint match against<br/>people you've confirmed before"]
        prints[("voiceprints.json")]
    end

    guess["Language model, on this Mac: suggests names for voices<br/>with no match, from the transcript"]
    review["3 · Review (you)<br/>listen to clips, confirm names,<br/>merge, mark mixed or leave out"]
    summary["Language model, on this Mac: writes the summary and to-dos<br/>from the transcript, focused by your notes"]
    folder["4 · Meeting folder<br/>summary.md · todo.md · transcript.md · notes.md · meeting.json"]

    mic --> asr
    sys --> asr
    sys --> voices
    asr --> combine
    voices --> combine
    voices --> match
    prints --> match
    combine --> guess
    match --> guess
    guess --> review
    review -.->|"saves voices with 30 s+ of speech"| prints
    review --> summary
    notes --> summary
    summary --> folder
    notes --> folder

    classDef llm fill:#f6e7d8,stroke:#c26a2e,color:#000
    class guess,summary llm
```

Everything runs on this Mac, and a call's audio, transcript, notes and summary are never sent
anywhere. (One thing about a person can be, and only if you turn it on: a scrambled form of their
email address, to Gravatar, to ask for a photo. See [People](settings.md#people).) Silero,
Parakeet (or the
Bark or SenseVoice you choose instead), pyannote and WeSpeaker are small speech models (Parakeet
is 0.6B parameters), run on the Neural Engine
through [FluidAudio](https://github.com/FluidInference/FluidAudio)'s Core ML builds: they turn
audio into text and voices into fingerprints, take no prompts, and can't write anything else. The
two orange steps are the only language model: one of Qwen's or Google's, which Oatcake downloads once and runs itself
with [llama.cpp](https://github.com/ggml-org/llama.cpp) (see [Language model](models.md#language-model)). It only ever sees
text (the transcript and your notes), never audio. You can point Oatcake at a model server of
your own, on your Mac or your network, instead.

## The window

With a folder or **All meetings** chosen, or a meeting open, the window is laid out as Mail's is,
in three columns: the sidebar, the meetings in that folder, and the meeting itself. The other
screens (Home, To-dos, People, Record a call, a call being recorded, Who's who, a person's page) have the
rest of the window to themselves beside the sidebar, with their own name as the window's title.
One toolbar runs
across the top: over the meeting list, the folder's name, how many meetings it has, and the search
button; over the screen on the right, its own controls, what it is at the left and what can be
done at the right. What doesn't fit goes in the toolbar's » menu. The window can be as narrow as
720 points, about half a laptop's screen. **View › Hide Sidebar** (⌃⌘S), or the button beside the
window's buttons, hides the sidebar. With the meeting list showing in a window too narrow for the
sidebar as well, the sidebar makes way, as in Mail, and comes back when the window is wider; show
it to have it anyway. [Ask](#5-ask) opens as a column down the right of the window, the window's
full height, with its own part of the toolbar. Beside a meeting in a window too narrow for the
sidebar, the meeting list, the meeting and Ask (about 1,400 points with the columns at their
usual widths), the meeting list folds away while Ask is open and comes back when it closes,
leaving the meeting where you were reading, with Find and a playing recording as they were (in
**Edit**, a long file's box starts again at the top: where you were inside it isn't kept); in
one too narrow even for the sidebar, Ask and the meeting (or Home) beside it, the sidebar makes
way too.

The sidebar has a recording in progress, Home, To-dos, People, Upcoming, Who's who, folders, and any
meetings at the top level. A one-off call with no folder of its own is saved at the top level;
drag it onto a folder to file it. **All meetings**, at the top of the Meetings section, lists every
meeting, whatever folder it's in. A folder lists only its own meetings, and says so when they're all
in the folders inside it; an empty folder offers **Record here** under the folder's name, beside the
list. Drag the dividers to resize the sidebar and the meeting list; they keep those widths
when you switch screens. Settings (⌘, or the menu bar item) is its own window, in panes; changes
apply as you make them (see [Settings](settings.md)). Dates and times are written the way your
Mac's region writes them ("Thu 29 Oct" or "Thu, Oct 29"), on its 12- or 24-hour clock. A note
at the bottom of the window says what just happened; one that says something went wrong stays
until you click it.

Each person has a page: their avatar and name, how many meetings they were in and how many of their
to-dos are open, then **Meetings**, newest first, each with its folder, its day and the first line
of its summary as on Home, and **To-dos**, the open ones before the done. Beside each heading is
how many: their meetings, and their open to-dos. Click a meeting to open it, and tick a to-do as on
the To-dos page (⌘Z ticks it back). Click someone's name or avatar under a meeting's title, a
to-do's owner on the To-dos page, or their row on the [People](#people) page to see their page; ⌘[
goes back to where you were. The page is made from what the Meetings folder already says (each
meeting's people in `meeting.json`, each to-do's owner): nothing about anyone is looked up
anywhere. Names match whatever their capitals, and a note in brackets after one is set aside, as it
is under a meeting's title ("Jane Doe (Acme)" is Jane Doe). Otherwise "John" and "John Smith" are
two people until one is put right, with [Rename People](#rename-people) in a meeting. Your own page
also has the to-dos under your first name alone, as **Mine** has on the To-dos page. A label that
isn't one person ("Voice 2") has no page.

### People

**People**, in the sidebar under To-dos (and in the **Go** menu), lists everyone named in a saved
meeting and everyone whose voice Oatcake recognises, you among them. Each row has how many
meetings they were in, when the last one was, how many of their to-dos are open, and their email
address if Oatcake has one. A waveform at the end of a row marks a voice Oatcake recognises: point
at it for how many calls it knows that voice from. Whoever you met most recently comes first;
the menu in the toolbar lists them by name instead. Someone Oatcake recognises who is in no saved
meeting is listed too, with "No saved meetings".

Click a row for that person's page. The **⋯** menu at the end of a row (or a right-click) has
the rest:

- **Choose Colour…** picks their colour from the palette's twelve: it's theirs everywhere, in
  avatars and in names in transcripts. Oatcake otherwise gives each first name a colour the first
  time it sees it, so a colour you choose is kept for the full name, and two people called Jane
  can have different ones. **Use the colour Oatcake gave them** goes back to that. Renaming
  someone takes their chosen colour with them, and so does merging them into someone who hasn't
  one.
- **Rename…**, for a voice Oatcake recognises ("John" to "John Smith"), changes the name it
  suggests from now on.
- **Merge Into** (once Oatcake recognises two or more) makes two voices one person, under the name
  you pick from its menu: both sets of fingerprints are kept, up to the 10 newest, and it asks
  first. Renaming to a name that's already there does the same.
- **Forget Voice…** stops Oatcake recognising them, and removes their email address.
- **Remove Email** removes just the address (the next call whose invite lists them gives it back).

Renaming, merging and forgetting change what Oatcake recognises from now on. Meetings already
saved keep the names they were saved with, so someone renamed here is listed under the old name
too, for as long as a meeting has it: to change one meeting's, use
[Rename People](#rename-people). Someone who is only in saved meetings, with no voice kept, has
only **Show Meetings** and **Choose Colour…**.

Someone's email address comes from a calendar invite, when you confirm their voice in
[Who's who](#3-review-whos-who) under the name the invite has for them, and a later invite with a
different address replaces it. It's kept with their fingerprints in `voiceprints.json`, and never
in a meeting. Renaming someone keeps it; merging keeps the address of the person merged into, or
takes the other's if they have none.

Oatcake opens where it was when it was last closed: Home, To-dos, People or the meeting that was open (on
the tab last chosen), with the folder that was listed; or on a recording that was still going.
Closed on a person's page, it opens on Home. Home
shows your next two calls (the rest are under Upcoming in the sidebar), each with **Record**,
which opens Record a call for it, and **Join the call** beside the one on now or next;
right-click one to ignore it. The sidebar's **Record a call** button is beside it, or **Return to
the call** during a call. When a call's series has earlier meetings with a summary, the call has
its [brief](#1-record) under it: **Write brief** asks the model on your Mac for it, as Record a
call does, and once it's written, what was agreed last time sits beside what's still open, each
point linked to the meeting it comes from, as one piece of text to select and copy. Opening Home
never loads the model by itself. Below the
calls are your three latest meetings, each with the first line of its summary (**All meetings**
lists every one), and, when to-dos are enabled, your own open to-dos, the three due soonest, with
how many you have. Add or tick off to-dos on Home, or choose **View all to-dos** to manage the
full list.

Until there's a meeting (none recorded, imported or waiting under Who's who), Home says there are
no meetings yet, with an arrow to the sidebar's **Record a call** (or, with the sidebar hidden,
the button itself). It goes once the first meeting is there. Your name, which labels your side of
every transcript, starts as the name on your Mac's account and is in Settings › General; connect
a calendar in Settings › Calendars; and bring in a recording made elsewhere with File › Import
Recording….

⌘N opens **Record a call**, and ⌥⌘F (or the search button over the meeting list) opens search over
the window. It finds meetings by their title, folder, summary, to-dos, notes and transcript as you
type, newest first, with the words marked; one found by its text shows the line with them. It says
**Searching…** until every meeting's text has been looked through, then how many it found. ↑ and
↓ choose a meeting, Return or a click opens it on the tab where the words are, with them in Find and
marked, and Escape or a click outside closes search. Search keeps its words and results: open it
again and ↓ goes on to the next. ⌘F finds words on the tab you're reading, marked wherever they are;
on the transcript, ⌘G and ⇧⌘G step through the lines with every word. After following a link (a
to-do's, a citation in Ask or in a brief, a search result, a person's name), ⌘[ goes back to where you
were and ⌘] forward again.

The window's commands are in the menus: File (New Folder, Refresh Calendars, Import Recording…, Move to Trash), Edit (Find, Search
Meetings, Ask About Your Meetings, Ask a Saved Question), View (the meeting's tabs, the To-dos page's Open, Done and All,
and Bigger Text, Smaller Text and Actual Size for what you read and type), Go (Back, Forward,
Home, To-dos, All Meetings), Meeting (everything in the open meeting's **⋯** menu), Recording
(Record a Call…, Pause Recording or Resume Recording, Stop Recording…, Join Call, Show Live Notes, Copy Recording Notice) and Help, which opens these pages. [Keyboard shortcuts](keyboard-shortcuts.md)
lists the keys. Bigger Text (⌘+), Smaller Text (⌘-) and Actual Size (⌘0) change the size of
summaries, transcripts (the meeting's, the live one and Who's who's), notes, answers, the meeting
list, to-dos, times and section headings.

Oatcake follows the Mac's accessibility settings (System Settings › Accessibility › Display). With
**Reduce motion**, the recording dot doesn't pulse, the refresh arrow doesn't turn, notes at the
bottom of the window fade rather than slide in, and a transcript or Ask jumps to a line rather than
scrolling smoothly to it. With **Increase contrast**, the edges of fields and cards are darker, and
notices and times get an edge of their own. An error's symbol is an octagon, not the warning's
triangle, so the two differ in more than colour. VoiceOver reads out each note at the bottom of
the window (an error's note goes when you press it) and says when an answer in Ask or a brief on
Record a call or Home is ready, and
the menu bar item says the time until the next call, how long a call has been recorded, or that
its recording is paused.

By default, closing the window keeps Oatcake running in the background, checking for calls and
sending reminders. It stops appearing as a running app in the Dock and stays in the menu bar.
Choose **Open Oatcake** there to bring back the window and Dock icon. Turn off **Run in the
background** in Settings › General to quit when the last window closes, once any recording or work
has finished. **Quit Oatcake** (⌘Q) stops Oatcake and its call checks regardless of this setting.

## 1. Record

**Record a call**, or click an event under Upcoming. Pick the folder (a calendar event picks the
folder named like it, or the one its earlier meetings are in, or offers a new one for a recurring
event); leave the title blank to use the folder's name. The screen shows the event's attendees
(their names, and the email addresses the invite has for them, stay with the recording until it's
saved, for [Who's who](#3-review-whos-who)) and its **Join the call** button, the open to-dos
from the latest earlier meeting in that folder
that has any (ticking one updates its `todo.md`), and takes prep notes, which open the call's
notes: type them one at a time or paste a list, which becomes a note per line. They're kept for
that call until it's recorded (for about 30 days), so you can write them ahead and come back.

When the call's series has earlier meetings with a summary, the screen has a **Brief** section
too. **Write a brief** asks the model on your Mac what was agreed last time and what's still open,
in a few points each, every point linked to the meeting it comes from. The model gets the
summaries and to-dos (not the transcripts or your notes, so a summary goes without its **Your
notes** section and its times) of the latest three meetings that have a summary, looked for among
the series' latest eight. A calendar call's brief only comes from its own series, never from
other meetings that share its folder or its title (everyone's "1:1"):

- A call recorded from a recurring calendar event keeps that event's series with its meeting (in
  `meeting.json`; see [Save](#4-save)). The series' later calls are briefed from those meetings,
  whatever they've been renamed and wherever they've been moved, and never from one recorded from
  another series, whatever its title or folder.
- A meeting that doesn't say which series it was (saved before Oatcake kept series, imported, or
  not from a recurring event) counts when it has the call's title, capitals and punctuation aside,
  or is in the folder named like the call: "John & Jane 1-1" is the series "John & Jane 1:1".
- A one-off calendar event has no series to tell apart, so it goes by its title alone.
- A call with no calendar event is briefed from the folder chosen for it: that folder's meetings,
  and not those of the folders inside it. One going to the top level or a new folder has no brief.
- A series changed with Google's "this and following events" (a weekly call moved to another
  time, say) gets a new identifier from then on: the old one with `_R` and the date and time it
  starts from. Oatcake leaves that ending out, so it's still the same series.

A brief is only written when you ask for one, here or with **Write brief** under the call on
Home, and **Write it again** replaces it. It's shown as on Home: named after the newest meeting
it's written from, with what was agreed last time beside what's still open (one above the other in
a narrow window). Each is text to select and copy, and web links in it are shown as text. A link to
a meeting opens it, and ⌘[ comes back to Record a call. Coming back to the call's screen, the
brief, the folder it was written for and your prep notes are there; a title you had typed isn't,
and nor is a brief written for that title. The brief is kept until the call is recorded, however
that's started, or you quit Oatcake. It's never saved, and isn't carried into the call's notes.
Choosing another folder clears it.

If you've set up [summary templates](settings.md#summaries), choose one on **Record a call**.
For a calendar event, Oatcake suggests the template from the latest saved meeting of its series
(failing one, the latest with the same title that isn't another series'), or **Default** if there
isn't a matching template. You can change the choice for this
recording. Oatcake keeps it with the saved meeting and uses it for the first summary, whether
that's written automatically or later. Selecting a template doesn't turn on automatic summaries.
A recording started from a reminder's button or a call notice doesn't pass through **Record a
call**, so it takes the template Oatcake would have suggested there;
[Regenerate Summary](#regenerate-and-summary-templates) can write the summary again with another.

Your microphone is recorded as you; everything the Mac plays (Zoom, Meet, Slack, anything) is
recorded as the other people. The call's screen has its title in the toolbar, with its folder
under it. During the call, type each point into the field at the bottom and press Return: it's
stamped with the time you started typing it (shown at the start of the field), and goes up above
the field, so the points stack upwards with the newest at the bottom. Every point stays editable
where it is. Until the first point, a line just above the field says how it works. The field is
in a strip across the bottom, with the levels of your microphone and the call audio before it and
the microphone menu after it. The recorder is a small helper app (`Sources/OatcakeRecorder`)
inside Oatcake; macOS asks for microphone and system-audio permission in Oatcake's name, once. Until the recorder has sent any audio the toolbar says **Not recording
yet**; if it hasn't started after a few seconds, the call's screen says to look for that prompt,
with **Open System Settings** for the Microphone settings in case it was turned down before. Until
then, **Cancel** throws the recording away (and **Close** does, if it never starts); either asks
first if you've typed notes. The recording starts when the first audio arrives, and so do the
call's clock and every time in it: time spent on macOS's questions isn't in the transcript, the
saved audio or the meeting's start time, and a point typed before then is stamped 00:00.

Pick the microphone on the record screen, from the mic button during the call, or in Settings ›
General: "Same as Mac" follows System Settings › Sound; a chosen mic is used until it's unplugged,
then the Mac's input until it's back. Changing mic mid-call carries on recording, with the switch
filled with silence so your track stays lined up with the call. The call audio is watched the same
way: if it stops arriving (the Mac slept with its lid closed) or its format changes (headphones
connected), it's started again, with the gap filled with silence.

**Pause**, on the call's screen, stops recording until you choose **Resume** (both are in the
Recording menu and the menu bar item's menu too). Nothing is recorded or transcribed in between,
and the call's screen, the sidebar and the menu bar item say **Paused** (the call's screen with
**Resume** beside it too). A pause takes no time in the recording: the call's clock stops, and
what's said after Resume follows straight on from what was said before, in both tracks at the same place, so they stay lined up. Every time in the
transcript, the chapters, your notes and the player is a time in the recording, not on the clock,
and a meeting's length under its title is the time recorded. Nothing marks where a pause was, but
the saved transcript starts a new paragraph there. (One stretch of speech that the speech model
heard as one line across a pause stays one line.)

Pausing doesn't close the microphone or the call audio: the recorder keeps both open, so they're
there the moment you resume and the tracks can't fall out of step, and throws away what arrives
without writing or keeping any of it. So macOS still shows its microphone indicator while a
recording is paused. The recorder looks for Pause and Resume five times a second, so about a fifth
of a second after you choose Pause can still be recorded, and the screen says **Paused** once the
recorder says it has paused, not before. A paused recording stays paused until you resume or stop
it. It isn't stopped for being quiet, however long that lasts, there are no silent-microphone or
no-call-audio warnings, and you aren't reminded; those checks start afresh when you resume.
**Stop** while paused saves the call as usual. As with any recording, the recorder still finishes
by itself before the disk is full, or ten minutes after Oatcake has gone.

You're warned after 30 seconds of a silent mic or no call audio, on the call's screen (with a
warning sign beside that track's meter too) and with a notification, since you're probably looking
at the call (the no-call-audio notification only while a calling app has the microphone:
dictating on your own, there's no call audio to miss). The silent-mic notification comes once a recording, and once more if you change microphone (a headset
that cuts out room noise is silent whenever you aren't talking); the call's screen goes on saying
so for as long as the mic is silent. The recorder stops by itself before the disk is full (with
100 MB left), so there's room to finish and process the call. If the recorder stops or never starts
(no permission, a full disk), Oatcake notices (within a couple of seconds once it stops, or 15
seconds after it was launched if it hasn't started; time spent on macOS's permission questions
isn't counted), says so the same two ways, and keeps and processes whatever was recorded. A
recorder that's stopped part-way still leaves where each track starts, so the two stay lined up;
when it couldn't, Who's who says your lines may be out of step with the call's. Stop asks
first (Return stops), and so does quitting Oatcake while a call is being recorded, analysed or summarised, a draft
for sharing or an answer is being written, or meetings or a recording are being imported. Quitting also asks when
it would lose something you've typed: notes for a call that couldn't be recorded, edits that
couldn't be saved, or names in Who's who. A question asked while another is on screen waits for
that one to be answered.

The call's screen says one thing at a time about the recording, in a band across it just above the
field, the most pressing first: something gone wrong (the recorder failed or stopped), with an
octagon and a red tint, then that recording hasn't started, that it's paused, that it's about to
stop because the call seems to have ended, no call audio, and a silent microphone. If your notes
couldn't be saved, a second band above it says so, whatever else is showing. While the language model downloads during a first call, a quieter line above the
field says so.

### Live transcript

Beside your notes, **Transcript** shows the call as it's said, a moment after each pause (a second
helper, `Oatcake --live`, transcribes the audio as the recorder writes it). Like the points, it
fills from the bottom: the newest line is just above the strip, level with your newest point.
While a recording is paused nothing is transcribed; what was said just before the pause is
shown, and is never run together with what's said after it. Your lines are yours.
Each line from the call side gets a fingerprint, and the name of whoever it sounds like: someone
Oatcake knows by voice, or someone you've named on another line. A line nobody can be sure of gets
an obviously made-up name, a different one every time ("Mystery Guest", "Captain Placeholder"…).
The transcript follows each new line while you're at its end. Scroll up to read back and it stays
where you are, with **Jump to latest** to take you back down.

Each line has its speaker's avatar beside it, as a meeting's transcript does: their photo from
Gravatar if [Settings › People](settings.md#people) has those turned on, or else their initial. A
voice with no name yet has a plain one.

Click a line's name to say who said it: the menu lists the people Oatcake knows by voice and the
people on the calendar invite. Oatcake follows that voice for the rest of the call, and fills in
the earlier lines that sound like it too. Naming a line someone else when Oatcake had put a known
person's name on it puts that person's saved voiceprint aside for this call. **Not Jane Doe** (or
whoever it was) in the same menu undoes a name you gave. The names you give are kept in the recording (`live-names.json`), and Who's who
starts from them after the call (see [Review](#3-review-whos-who)).

One line gives a rougher fingerprint than a whole call, and can hold two people, so the live names
are for following the call; the voices are told apart properly once it's over. When the live
transcript starts again partway through a call (Name voices turned on, or Oatcake reopened), it
catches up from the start two minutes at a time, showing lines as it goes. If its helper stops,
the pane says so; turning the live transcript off and on again starts another. Matching uses the same rule
as review (see [Accuracy](models.md#accuracy)). Settings › General turns the live transcript off,
or only the naming of voices, which saves about 180 MB of memory during a call.

### Calls are noticed

When a calling app or a browser has been using your microphone for a few seconds and nothing is
being recorded, a notification offers **Start recording** (under the calendar event happening
now, or starting in the next ten minutes, if there is one: of two that overlap, the one that
started last, so a call inside a day-long block is the call). The calling apps are Zoom, Microsoft
Teams, Slack, FaceTime, Discord, WhatsApp, Webex, Skype, Signal, Telegram and Tuple; the browsers
are Chrome, Chromium, Safari, Firefox, Arc, Dia, Edge, Brave, Vivaldi and Opera. When a recording has had a calling app on the microphone, and that app has let go and the
call audio has been quiet for 15 seconds, a notification says the call seems to have ended; 30
seconds later the recording stops and starts processing, unless you choose **Keep recording** (on
the notification or the call's screen, which also has **Stop now** to stop it straight away,
without asking) or the call comes back. Music still playing, or a call
you're only muted on, keeps it going. A paused recording is never stopped this way, and a warning
that was showing is withdrawn when you pause; the 15 seconds start again when you resume. Oatcake
tells which apps have a microphone open from Core
Audio (`Sources/OatcakeCore/CallDetector.swift`); it doesn't listen until you record. Both are
switches in Settings › General.

### The menu bar

While a call is being recorded the menu bar shows its running time, with **Pause Recording** and
**Stop Recording…** (which asks first) in its menu. While it's paused, the red dot gives way to a
pause sign and the word **Paused**, beside the time recorded so far, and the menu has **Resume
Recording**. Until the recorder has done what you chose, the menu says **Pausing…** or
**Resuming…**, greyed out. When not recording, the Oatcake icon is there if **Run in the
background** is on or calendar details are shown. **Show my next call in the menu bar** in Settings
› Calendars › Reminders adds the time until your next call and lists up to six calls today and
tomorrow (click one to open its Record a call screen). The menu offers **Record a Call…** when not
recording, then
**Settings…** in its own section, then **Open Oatcake** and **Quit Oatcake**. The menu bar item is
drawn by a third helper, `Oatcake
--menu-bar`, a menu-bar-only app: macOS doesn't show a Dock app's menu bar menu while another app
is in full screen.

A recording started from a calendar event keeps the event's **Join the call** button at the top of
its screen, for when you press record before joining. Every call's screen has **Copy recording
notice** there too, which puts a sentence saying the call is being recorded on the clipboard, to
paste into the call's chat ("I'm recording this call so I can take notes. Tell me if you'd rather I
didn't.", or [your own wording](settings.md#general)). As a recording starts, however it was
started, the screen asks for it: **Let everyone know you're recording.**, with **Copy recording
notice** in the accent colour and **Dismiss**. That stays until you copy the notice (there or from
the Recording menu) or dismiss it, and then only the button is left. It doesn't come back for that
call, even if Oatcake reopens mid-call, and isn't shown while nothing is being recorded (the
recorder couldn't start). Oatcake has no part in the call, so it can't say it for you: telling
people is yours to do (see [Before you record](install.md#before-you-record)).

## 2. Process

On this Mac, in the background. The speech model (Parakeet unless you've chosen another)
transcribes both tracks, spelling your [jargon](settings.md#summaries) as you listed it where it
hears it (not with SenseVoice). The call audio is split into
voices by FluidAudio's batch diariser (pyannote segmentation, WeSpeaker fingerprints, VBx
clustering). It runs as a helper process (`Oatcake --analyse`), so a problem there can't take the
window or a recording in progress with it. Recordings are analysed one at a time (each loads the
speech models and its whole call), the others waiting their turn; the helper stops when Oatcake
quits, and the analysis starts again from the beginning next time. A track that can't be read
stops the analysis, rather than counting as silence. Mic lines that repeat the call audio (speaker echo) are
dropped. Voices you named in the live transcript get those names (a voice takes the name given to
the lines it said most of); known voices are recognised from saved voiceprints; other names are
suggested from the conversation by the summary model, quoting the words that gave it away (not when
**After a call** is set to save the transcript only: see
[Saving without Who's who](#saving-without-whos-who)). The recording waits under
Who's who, transcribing, with its step (1–5), and the Dock icon's badge counts the recordings
ready to check and any that failed.
When one is ready for Who's who and Oatcake isn't in front, a notification says so. A
failure shows the reason, with **Try again** and **Discard…** (and says when trying again won't help); **Discard…** is in the toolbar while
it's being transcribed and on Who's who as well, and in the menu you get by Control-clicking the
recording in the sidebar. Once it's transcribed, it's **Ready to check**. A recording whose Who's who can't be opened says why, with **Try again**
(it's analysed again) and **Discard…**. A recording whose recorder went without being able to
finish it (the disk was full) still waits here, rather than being hidden until Oatcake reopens.

An audio or video file [imported as a recording](importing.md#an-audio-or-video-file) goes through
the same steps. All of its sound is the call audio and its microphone track is empty, so every
voice in it is told apart, yours included.

## 3. Review (Who's who)

Change the title or the folder it's saved in if you want to. One card per voice: play its clips
(the first words said in each are under it, so voices can be told apart without sound),
confirm or type the name, or pick one of the people on the call's calendar invite (each is offered
until they've been given a voice) (with where the suggestion came from: named by you during the
call, recognised from before, or guessed from the conversation), merge it into another
voice or into you (**Merge With**), say **Several People Share This Voice** ("Several people"), or **Leave Out of This Meeting** when it isn't part of the
call (people talking in the background, say): its lines then stay out of the transcript, the
summary and the to-dos. **Put Back** undoes leaving one out, and **Undo** a merge. Unnamed voices
are saved as "Voice 1", "Voice 2"… The transcript beside it updates as you name voices. Confirmed
voices with 30+ seconds of speech are saved, so they're recognised next time.

A recording imported from a file has no microphone track, so the card with your name has nothing
in it and says so: your own voice is one of the other cards, to name like the rest or to merge
into you. **Undo** on your card puts a voice merged into you back on a card of its own.

When the call came from a calendar event and you confirm a voice under the name the invite has for
someone (picked from the invite or typed; capitals and spaces around it don't matter), that
person also gets the invite's email address for them, as long as Oatcake has a fingerprint for
them (from this call or an earlier one). It's kept with their fingerprints and nowhere else: not
in the meeting, and never given to the language model. A later call whose invite has a different
address for them replaces it.
The [People](#people) page shows it and can remove it, and it's what **Show photos from
Gravatar** in [Settings › People](settings.md#people) asks about, if you turn that on.

### Saving without Who's who

Settings › General › **After a call** can save each call as soon as it's transcribed, instead of
waiting here: **Save with a summary**, or **Save the transcript only** (no summary or to-dos).
Voices you named during the call, and voices Oatcake is sure it recognises from before, keep their
names (a closer match than this screen asks for, since nobody is looking), and every other voice is "Voice 1", "Voice 2"…, whatever the
model guessed from the conversation: a guess, or a match that wasn't sure enough, waits on the
voice's card as a suggestion. **Save the transcript only** doesn't ask the model for names at all, so
the call is saved as soon as it's transcribed and only a match that wasn't sure enough waits as a
suggestion. No voice is remembered from names nobody checked, and no email address is kept for one.

The meeting says it was saved without checking who's who: **Check who's who…** opens this screen for
it, and **Update meeting** writes its transcript and `meeting.json` again in place, puts the new
names where the old ones were in its summary and to-dos (as whole words: each "Voice N" stands for
one voice, so it's an exact swap wherever the model wrote it that way), and leaves your notes
(`notes.md`, and the summary's copy of them) and its title as they are. Name them while the summary is still being written and it's written again
from the named transcript. **Keep these names…** keeps the names it has, once you've confirmed
that its voice clips are deleted. If a call can't be saved by
itself, it waits here as usual, and so does one with audio in which no speech was found (so it
can be checked, and its audio isn't deleted). Quit while names are being suggested, and they're
suggested again (and the call saved) when Oatcake next opens.

## 4. Save

The meeting is a folder in the folder you picked: `2026-11-05 1400 Weekly sync/` with
`summary.md`, `todo.md` (action items, as `- [ ] Task — Owner — due Fri, Oct 30 — [12:34]`),
`transcript.md`, `notes.md` (your own notes, untouched; prep notes have no time) and
`meeting.json` (title, times, participants, for a call that was paused its `length`: the
seconds recorded, and for a call recorded from a recurring calendar event its `series`: the
invite's own identifier, which every occurrence shares, so the series' later calls know the
meeting as theirs), plus `draft.md` once you've written a
[draft for sharing](#draft-for-sharing) and `chapters.md` (the call's topics and the time each
starts, as `- [12:34] Pricing`) for a call of ten minutes or more. A long turn in the transcript
is broken at a pause about every half minute, each part with its own time.

Saving doesn't involve the summary model: the meeting is written straight away with its transcript
and notes, and its summary and to-dos are written in the background and appear in the meeting when
they're ready. Your notes steer what the summary focuses on. If the
summary can't be written (the model's download was interrupted, a server of your own that's down),
the meeting says why in plain words (the raw message is behind Details) and shows **Write summary**
to try again later.

A summary says where its points come from:

- **Each point has the time it rests on.** Whatever the summary instructions or template, the
  model is asked to end each point with the time of the transcript line behind it, as `[12:34]`.
  Click one to go to that line of the transcript, as with a to-do's time. A time is kept only if
  a line of the transcript starts at it. One that isn't a line's is taken out and its point stays:
  it's never moved to a line nearby. A model that gives no times leaves a summary without them,
  and a transcript without times (some imports) isn't asked for any. A time you type into a
  summary yourself is left as you typed it.
- **Your notes are shown as yours.** When the summary is written, Oatcake copies `notes.md` as it
  is then, word for word, to the end of `summary.md` under a **Your notes** heading. The model
  doesn't write that section, and one it writes under that heading itself is dropped. A meeting
  with no notes has no section. It's ordinary Markdown: everything from the `## Your notes` line
  to the end of the file, so write anything of your own above it. Edit or delete it and it stays
  as you left it until the summary is regenerated.

Your notes are for you, so a summary goes to other people without them. The **Your notes**
section is left out of what Copy Summary and Share take, of a meeting's summary dragged into
another app as text, and of what a [draft for sharing](#draft-for-sharing) and a
[brief](#1-record) are written from. Ask (for the meeting that's open) and the
[MCP server](settings.md#other-apps-local-mcp-server) are given your notes as the notes
themselves (`notes.md`), so they get the summary without a second copy; the other meetings Ask
finds are given without their notes, as before. To pass your notes on, use Copy My Notes or Share
on the My notes tab. A meeting dragged out as its folder is all its files, as it always was.

With the summary, the model is asked for the call's chapters: its main topics, twelve at most,
each with the time it starts. A time is kept only as the time of a line in the transcript, and a
topic without one is dropped. They're kept in `chapters.md`, so they're read without the model from
then on, and can be changed there as Markdown. A call under ten minutes has none, and neither has
a transcript without times (some imports). If the model's reply for them can't be read, the
meeting has no chapters; its summary and to-dos are written all the same.

Summaries, to-dos, drafts for sharing and Ask's answers call everyone they/them. The model only
has a name to go on, and guessed wrong: a man with a name it read as a woman's was "she", and
telling it his pronouns still left "she" in about 1 summary in 4. So every he/him/his and
she/her/hers it writes is changed to they/them/their afterwards, with the verb after it agreeing
("she needs" becomes "they need"). That's done for English only; in another language "he" or
"her" can be another word.

### Reading and editing

Tabs, in the toolbar over the meeting: Summary (with the meeting's to-dos at the top), Transcript
and My notes (⌘1–⌘3), and Draft (⌘4) in a meeting that has a [draft for sharing](#draft-for-sharing), each
laid out (**Read**) or as editable Markdown (**Edit**) from the switch at the top right of the tab (saved as you type;
Summary shows `todo.md` and `summary.md`). In **Edit**, the file's box fills the window below the title, and
a long file scrolls inside it; on Summary, the to-dos' box grows with its to-dos up to eight lines, then
scrolls. In a window too short for them, the page scrolls. In **Read**, a summary or draft is one piece of text: a
selection can run across its paragraphs, headings, lists and tables, and copies with its
formatting. If the file changes while you type (its summary
arrives, or it's edited in another app), Oatcake doesn't save over it: it shows the file as it is
now and keeps what you typed beside it, as `summary (your version).md` and so on, and says so.
Everything else that can be done to the meeting is in
the **⋯** menu at the right of the toolbar, and the same commands are in the Meeting menu and the
meeting's right-click menu in the list. Those for one tab (**Regenerate Summary**, **Change
Summary…**, **Draft for Sharing…**) are greyed out on a tab they don't apply to, and in the
right-click menu of a meeting that isn't open. Copy is named for the tab you're on (**Copy Summary**, **Copy Transcript**,
**Copy My Notes**, **Copy Draft**) and puts that tab (the summary with its
to-dos and without its **Your notes** section, the transcript, your notes or the draft) on the clipboard under the meeting's title and date,
formatted for Google Docs, Pages or mail and as Markdown for anything that only takes plain text,
and **Share** sends the same text with Mail, Messages or another app.

A web link in a summary or a draft is a link, and resting the pointer on it shows its whole
address. The model wrote the text from what was said on the call, so a link's words needn't match
where it goes. A link whose text is its address (`example.com/page`, with or without `https://`,
`www.` or a slash at the end) opens in your browser when clicked. Any other asks first, showing
the site it opens and the whole address, with **Open link** and **Cancel**. When the text is
itself another site's address, the question says both, and Return doesn't open it. Only `http`
and `https` addresses are ever opened.

A meeting with chapters lists them above its transcript, under **Chapters**: each topic with the
time it starts. Click one to go to that line of the transcript; with saved audio, the player goes
to that moment too. A meeting without chapters shows no list. Search, Ask and the
[MCP server](settings.md#other-apps-local-mcp-server) don't read chapters, and Copy and Share leave them out.

### Listening to the recording

If a meeting has saved audio, a player sits below its title, with the recording's length. Use the
slider or click a time in the rendered transcript to jump to that point in the recording, before or
after pressing play. Space plays and pauses while no text field has the keyboard, and ⌥← and ⌥→ go
back and on 15 seconds. If playback is paused, it
stays paused at the new time. In a meeting with chapters, a small mark under the slider shows where
each one starts; rest the pointer on a mark for its title, and click the chapter in the list above
the transcript to go there. Playback stops when you leave the meeting. For calls recorded in
Oatcake, turn on [Keep call audio after saving](settings.md#storage) to make audio available for
future meetings.

### Regenerate and summary templates

To write a summary or its to-dos again (after changing the instructions in Settings › Summaries,
say), choose **Regenerate Summary** or **Regenerate To-dos** from the **⋯** menu on the Summary
tab and confirm. With [summary templates](settings.md#summaries) set up, Regenerate Summary
lists them: the meeting's summary is written with the one you pick, and the meeting keeps it for
any summary written of it later. Only that part is asked for and replaced, edits and ticks
included; the rest of the meeting stays as it is. The old one stays until the new one is ready,
and stays if it fails or is changed somewhere else meanwhile. A regenerated summary ends with
your notes as they are now under **Your notes**, whatever was done to that section before.
Regenerate Summary asks for the
meeting's chapters again too: the new ones take the place of those in `chapters.md`, and if none
come back, the ones there stay.

### Change a summary by asking

For one change rather than a whole new summary, choose **Change Summary…** from the **⋯** menu on
the Summary tab, say what should change ("shorter", "add the numbers we agreed") and press
**Change**. It's there whenever Regenerate Summary is. The model is given the summary as it
stands, with your edits, and the transcript and your notes, so it can add something that was
said. It's told to make that change and leave the rest as it is, with the same headings and
style, and not to list to-dos, which stay as they are. It follows the summary's reasoning switch
and your jargon, but not your summary instructions or a template: the summary keeps the shape it
has. The **Your notes** section isn't the model's to change: it's taken off before the model is
given the summary and put back exactly as it was, so a request can't reword your notes. A point
the model adds is asked for with its time, which is checked like any other; times the summary had
already are kept. A call too long for the model to read whole beside its summary is given as
[Ask](#5-ask) gives one, the parts of the transcript nearest what you asked for, and Oatcake says
so when the change arrives.

The summary that's there stays until the changed one is ready, and stays if the request fails or
the summary is edited meanwhile; the meeting says why, with **Try again**. Edit › Undo (⌘Z) puts
the old summary back, and Redo the changed one, unless the summary has been edited since.

### Draft for sharing

**Draft for Sharing…** (⇧⌘D) in the **⋯** menu on the Summary tab has the model write the meeting's
summary and
to-dos again for other people to read, following your
[draft for sharing instructions](settings.md#summaries), plus anything you ask for that draft alone
("shorter, and leave out the budget"). It's given the summary and to-dos as they are, with your
edits, the meeting's title, its people and your jargon, and nothing else: not the transcript and
not your notes (the summary's **Your notes** section is left out, and so are its times in the
call, which mean nothing to someone who wasn't on it), so it can't bring back anything you took out of the summary. The draft goes in the meeting's `draft.md` and opens in a **Draft** tab
(⌘4), which only meetings with a draft have; edit it there, then **Copy** or
**Share** it. Asking again replaces the draft, edits included, and says so first; the old draft
stays until the new one is ready, and stays if it fails or is edited meanwhile. Renaming speakers
renames them in the draft too.

### To-dos

Tick to-dos off in place, and ⌘Z ticks one back; a due date can be a date ("Fri, Oct 30") or a
day as it was said ("Friday", "tomorrow", "end of the week"), counted from the day of the meeting;
a to-do's time (on the line under it, after its owner and due date) jumps to that moment in the
transcript. **To-dos** at the top of the sidebar gathers every meeting's to-dos (open and overdue
counts beside it): Open / Done / All, grouped by due date, folder or owner, and everyone's, yours
("Mine" is your name from Settings) or one person's. It keeps those choices while Oatcake is open.
Click a to-do's owner there for [that person's page](#the-window).
Ticking one there updates that meeting's `todo.md`, and under Open it leaves the list a moment
later, once its tick and line have been seen (⌘Z brings it back, and it's under Done too). Add a to-do under a meeting's Summary and it goes in that
meeting's `todo.md`; add one on the To-dos page and it goes in the Meetings folder's own
`todo.md`, owned by you unless you name someone. Type owner and due date after dashes, as the
page says under the field: `Send the deck - Jane - due Fri, Nov 6`. Only the last piece that isn't
a due date is the owner, so a task can have a dash of its own (`Compare A - B pricing - Jane`).
Right-click one of your own list's to-dos to **Edit** it in place (Return saves, Escape doesn't)
or **Delete** it. If you keep your tasks somewhere else, turn off
[Collect to-dos](settings.md#general) in Settings › General.

### Organising meetings

Organise meetings by dragging them onto folders, or with **Move To** in a meeting's menus, which
lists every folder; ⌘-click or ⇧-click selects several, and they all move. Right-click a meeting for
the same commands as its **⋯** menu, among them **Rename…**, **Move To**, **Show in Finder** and
**Move to Trash**; right-click several for **Move 3 Meetings To**, **Show in Finder** or **Move 3
Meetings to Trash…** (with however many are selected), which asks first.
⌘⌫ (File › Move to Trash) moves the meetings selected in the list to the Trash (asking first for
several) and opens the next one, as in Mail, and ⌘Z puts back what was just moved. Renaming a meeting changes its title (in
`meeting.json`) and its folder's name, which keeps its date. Dragged out of Oatcake, a meeting is
its folder (into Finder or a mail, say), or its summary where only text goes.
Folders can hold folders. Click the arrow next to a folder's name, or press → and ←, to show or hide
its subfolders. Right-click a folder for **New Folder Inside…**, **Rename…** (or press Return),
**Show in Finder** or **Move to Trash** (or ⌘⌫, which asks first if it holds meetings). A folder
or meeting that can't be created or renamed (another already has the name, say) is asked about
again with what you typed, and the note at the bottom of the window says why. Finder and
the app stay in step: a folder or meeting that goes from Finder while it's open gives way to the
nearest folder that's still there. The meeting list's width drags, like the sidebar's.

### Rename People

**Rename People…** in a meeting's **⋯** menu puts a wrong name right after the meeting is saved,
or
names a "Voice 2": it lists the transcript's speakers, each with their first words, and a field for
another name. Only that meeting changes: the transcript's labels (never what was said), the names
in its summary and to-dos, and its people in `meeting.json`. Your notes keep your words, in
`notes.md` and in the summary's **Your notes** section. Two names can swap, and giving two
speakers one name makes them one, which the sheet says before you choose Rename, since it can't be
undone; "Several people" stays as it is. The fingerprint saved from that
call goes with the name, so the next call isn't recognised as the wrong person too. It stays only
when the new name is the old one spelt out ("John" → "John Smith") and the voice clearly matches
their other calls (the People page renames a person for the calls that follow; meetings already
saved keep the name they have). A meeting saved without checking
who's who has **Check who's who…** instead.

## 5. Ask

Choose **Ask** at the right of the toolbar, on Home or a meeting, or press ⌘L: Ask opens in a column
down the right of the window, with the keyboard in its field at the bottom, and the page stays in
view beside it. From Home, ask across saved meetings without opening one first ("when did Jane Doe
first raise the launch date?"). Beside a meeting, Ask starts with that call alone, so you can ask
"what did we decide about hiring?" without naming the meeting. The model
gets the open call’s summary, to-dos, notes and transcript (or the closest parts of a long transcript).
If the question reaches beyond the open call, the model chooses up to four phrases to search other
meetings for, and Oatcake gives it up to five that match them best. A word few meetings have counts
for more than one most of them have, a meeting that says it more often counts for more, and a long
meeting needs to say it more often than a short one. Meetings in the same folder as the open call
count for more. From Home it searches the whole library without favouring a folder. Search results
include summaries, to-dos and matching transcript lines. The model never opens a file or runs
anything itself. Answers link to the meetings they
draw on, and a time in an answer opens the transcript at that moment, on another meeting if that's
where it is. The line it goes to is marked with a tint, and the time's chip in the answer is filled
in, until you click another or start a new chat. An answer is one piece of
text: select any stretch of it, or all of it, and copy. Web links in an answer are shown as text,
not made clickable. Follow-ups continue the same conversation as you move between Home and meetings.
Choose **New chat** to start over. **Stop** ends an answer early. The toggle at the top right of
the column, ⌘L or Escape closes it; the conversation is still there when you open it again. It
shows on Home and beside a meeting; drag its edge to make it wider or narrower, and it keeps that
width. The first question about a call takes longest, while the model reads it; follow-ups about
the same call are quicker.

**What Ask looks through.** The menu under Ask's title says which meetings a question may draw
on: **This meeting** (only the meeting you have open), one folder (**Folder: Clients**), **All
meetings** or one person (**Person: Jane Doe**). A conversation starts on **This meeting** beside
a meeting and on **All meetings** from Home, and **New chat** starts again the same way. A folder
takes in the folders inside it. A person's meetings are the ones that list them as a participant,
whatever the capitals. The meeting you have open is read first whichever you choose; from Home,
only the folder's or the person's meetings are searched. The folder offered is the open meeting's,
or from Home the one the meeting list last showed. The people offered are the others in the open
meeting, or from Home the twelve people in the most meetings. The choice lasts for the
conversation, as you move between meetings; going to Home with **This meeting** chosen changes it
to **All meetings**, as there's no meeting open to read. If nothing is saved in the folder or with
the person, a question from Home is told so without the model being asked; one about an open
meeting is answered from that meeting alone.

**Saved questions.** A question you ask often can be kept under a name in
[Settings › Summaries](settings.md#summaries). Pick one from the bookmark button on the Ask field
at any time, from **Edit › Ask a Saved Question** (which opens Ask's column to show the answer), or
from a new chat, where yours are listed by name above Oatcake's own suggestions. Picking one asks
it straight away, about the meeting that's open or from Home. **Edit Saved Questions…** in the
bookmark's menu opens Settings on them.
