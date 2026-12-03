# Security

- Every path the window acts on is checked to stay inside the Meetings folder or the recordings
  folder, with symbolic links followed: a folder in the Meetings folder that's a link to somewhere
  outside it isn't listed, read or written through, even if it holds a meeting, while a link to
  a meeting elsewhere inside it works as that meeting. A meeting's own file (its summary, notes,
  to-dos, transcript, draft, chapters or `meeting.json`) that's a link out of the folder counts as not there:
  it isn't read, shown, searched or listed, and saving replaces the link rather than writing through
  it. The MCP server follows no links at all. The Meetings folder itself is only changed through
  the folder picker. The app itself never records: the recorder app captures audio on its own.
- Summaries and answers are drawn as Markdown with any HTML shown as text. Links in Ask's answers
  and in a brief to anything but a meeting are shown as text, not made clickable. A web link in a
  summary or a draft for sharing stays a link, because you paste your own into them, but the model
  wrote the rest from what was said on the call, so a link's text needn't be where it goes:
  - Resting the pointer on a link shows its whole address.
  - A click opens the browser straight away only when the link's text is its address: the same
    site (whatever the capitals, with or without `www.`), port, page, query and fragment, with or
    without a slash at the end. The text may leave `https://` off; a scheme it does write has to
    be the link's.
  - Any other link asks first, naming the site it opens and showing the whole address (the first
    400 characters of a longer one), with **Open link** and **Cancel**: text that is words, or a
    site's name alone when the link goes to a page on it.
  - Text that is itself another site's address is the dangerous case: the question says both
    ("Its text says bank.example, but it opens elsewhere.example"), and Return doesn't open it.
    Only text that is nothing but an address is read this way, not a sentence with one in it,
    which gets the ordinary question.
  - An address written to hide where it goes always asks, even when its text matches, and Return
    doesn't open it: a sign-in name before an `@` (`https://bank.example@elsewhere.example`), a
    site's name in `%` codes, or a name in another alphabet, whose letters can look like another
    site's. Each is shown as the site it really opens (`xn--…` for the last). A look-alike in
    plain letters (`rn` for `m`) can't be told from a real name: the address in the question is
    there to be read.
  - Only `http` and `https` addresses are ever opened. Mail, file and other apps' links in a
    summary do nothing when clicked, as before.

  The rule is `linkClick` in `Sources/OatcakeCore/Links.swift`. It covers a click in Oatcake: a
  summary copied into another app carries its links with it, as before.
- Speech models are fetched from pinned commits (see [Speech models](models.md#speech-models)).
- The language model and the program that runs it are fixed builds. The model's file is checked
  against its SHA-256 when it's downloaded, and again before the model is started whenever the
  file's size or modification date has changed since it last passed; a file changed without
  changing either isn't noticed. Until Oatcake has its own copy, it may run the model's file from
  Ollama's folder instead (`~/.ollama/models`, or `OLLAMA_MODELS`), where it is: only reading it,
  never changing or removing it, and only once its SHA-256 matches the pinned value. It's read
  through again whenever the file's size, dates or place on the disk change, and the note of what
  was found is kept in Oatcake's own folder, not Ollama's.
  llama.cpp's server comes from a release archive checked against
  its SHA-256 when Oatcake is built (`Scripts/bundle.sh`), and is checked again before each start
  as part of the app (below). It listens only on this Mac's own address, at a port picked each
  time, behind a key made up each time, and is told nothing but text: it can't open files, run
  commands or reach the network through Oatcake. The port is given up for a moment before
  llama.cpp takes it, so an answer there counts only once llama.cpp has said in its log that it's
  listening on that port (one that couldn't take the port says so and stops instead). A model
  server of your own has to be at a local address, and a redirect from it isn't followed (see
  [Language model](models.md#language-model)).
- What's said on a call ends up in front of the model, so its replies are treated as text from a
  stranger: a suggested name is only offered if it was said in the call, to-dos, chapters and
  Ask's first step are held to a fixed shape, a chapter's time is kept only as the time of a line
  in the transcript, a time on a point in a summary is kept only if a line of the transcript
  starts at it (and dropped otherwise, never moved), and links are handled as above.
- Your notes are copied into a summary by Oatcake itself, under **Your notes**, never by the
  model, which isn't shown that section when it changes a summary and can't write one under that
  heading. The section is left out of whatever takes a summary to other people (Copy Summary,
  Share, a meeting's summary dragged into another app as text, a draft for sharing) and of a
  brief. Ask, for the meeting that's open, and the MCP server are given your notes anyway, so they
  get them once, as `notes.md`; the other meetings Ask finds come without their notes, as before.
  The section is recognised by its heading and runs to the end of the summary, so text you add
  below it is treated as your notes too, and a section whose heading you rename is part of the
  summary again. A meeting's folder dragged out, or opened in another app, has all its files.
- Updates are installed only from a `latest.json` signed with Oatcake's release key, only if the
  zip matches its checksum, and only if the new app carries the running app's code-signing
  identity (see [Updates](updates.md)).
- Private calendar addresses are kept in `private.json` in Oatcake's data folder, which only
  your user account can read (mode 0600), and never in `config.json`. Badge colours are chosen in
  Oatcake, with no extra network requests. Call reminders show the title and time in Notification
  Center but don’t attach the invitation, attendee list or call link.
- Calendars added from this Mac are read through macOS's own calendar store (EventKit). Oatcake
  asks for access only when you choose **Add from this Mac…** in Settings › Calendars (or **Allow
  access…** there, when the permission for calendars you'd added has been reset), reads only
  the calendars you add (from a day ago to two weeks ahead), never changes them, and doesn't cache
  their events on disk as it does a feed's: `private.json` holds only each one's name, colour and
  identifier on this Mac. Nothing is fetched or sent for them over the network. Oatcake is signed
  as using calendars (`Resources/Oatcake.entitlements`), which the hardened runtime needs before
  macOS will ask.
- A call's audio, transcript, notes, summary and to-dos never leave your Mac (a model server of
  your own on your network, if you've set one, is sent the transcript and your notes). One thing
  about a person can, and only if you turn it on: **Show photos from Gravatar** (Settings ›
  People, off to start with). With it on, for each person Oatcake recognises by voice who has an email address,
  Oatcake asks `https://gravatar.com/avatar/…` for a photo. The request carries the SHA-256 of
  that address (trimmed, in lower case) and nothing else about them: not the address itself, their
  name, or anything from a call. The hash isn't anonymous: anyone who knows or guesses the
  address can work out the same hash and match it. Gravatar (which Automattic runs) also sees this
  Mac's internet address and when it asked, as any server does, and that the request comes from
  Oatcake; it's asked whether or not the person has a photo there. No cookies are sent or kept, the
  connection keeps nothing on disk, the address has to be `https`, and a redirect is followed only
  to gravatar.com or a host of its own, never anywhere else.
  - **When:** each address is asked about once, then again 30 days later, whether the answer was
    a photo or none. A request that fails (offline, no answer) is tried again after an hour, and
    one whose answer isn't kept (not an image, too large, a redirect elsewhere, an error from the
    server) after a day. Oatcake looks for addresses that are due when it opens,
    when the switch is turned on, when the people it recognises change, and once an hour while
    it's open. Calendar attendees it doesn't recognise by voice are never asked about.
  - **What's kept:** an answer is kept only if it says it's an image, is under 1 MB and can be
    drawn. It goes in `avatars` in Oatcake's data folder, in a file named by the hash, beside
    `checked.json` (each hash, when it was asked about, and whether there was a photo). Only your
    user account can read them (mode 0600, the folder 0700). Turning the switch off stops anything
    still being asked and deletes the folder; forgetting someone, removing their email address or a
    newer address taking its place deletes their photo.
- An email address reaches a person in one way: a call started from a calendar event carries the
  invited people's names and addresses in its working folder in Oatcake's data folder
  (`call.json`, which goes with that folder once the call is saved and its voices have been
  checked), and when you confirm a voice in Who's who under the name the invite has for someone,
  that person's entry in `voiceprints.json` gets the invite's address for them. Never from a name
  the model guessed or one nobody checked, never for you, and only for someone Oatcake has a
  fingerprint for. It's kept there and nowhere else: not in a meeting's files, not in anything
  given to the language model, and not where the MCP server reads. The People page shows it, and
  **Remove Email** takes it away.
- Files Oatcake rewrites (meeting Markdown, config, voiceprints, calendar, the calendar address,
  photos from Gravatar)
  are written to a new temporary file and renamed into place, never through an existing file or
  link.
- `OatcakeRecorder.app` is what uses the microphone and system-audio permissions (macOS gives
  them to Oatcake, which it is inside), so it records only for Oatcake. As it starts it connects to a socket Oatcake gave it, checks from the system's own
  record of the process at the other end that it is Oatcake, signed with the recorder's own
  certificate, and asks whether Oatcake wants this recording; Oatcake says yes once, for a
  recording it has just started. Anything else that launches the recorder gets an error and no
  audio (`RecorderGate` in `Sources/RecorderContract`, `RecorderDoor` in the core). A development
  build signed ad-hoc skips the check: it has no certificate to check against, and no saved
  permissions to guard.
- Pause and Resume reach the recorder the way a change of microphone does: Oatcake writes a file
  in the recording's working folder (`pause.json`, beside `mic.json`), which the recorder reads
  again and again. They add no other way in: no socket, no signal and no argument. While paused,
  the recorder keeps the microphone and the call audio open and throws away what arrives, in
  memory, without writing it anywhere; macOS still shows its microphone indicator. It says in
  `status.json` when it has paused, and Oatcake says **Paused** only then. A file that's missing
  or can't be read changes nothing, so a paused recording isn't resumed by one. Another program
  running as you could write `pause.json` itself and resume a recording you had paused (Oatcake's
  window and menu bar item would then say it's recording, as they show what the recorder says
  it's doing); such a program can already read the audio in that folder. A paused recorder still
  stops as any other does: when it's told to, when its folder is deleted, before the disk is
  full, and ten minutes after Oatcake has gone.
- Recorders before 0.5.0 had no such check, and macOS gives the permissions to Oatcake itself
  (the recorder is inside it), remembered against Oatcake's code-signing requirement: until
  0.5.0, "this identifier, this certificate", which every earlier release meets. So from 0.5.0 the
  requirement also says "0.5.0 or later", and the first time that version opens it withdraws the
  two permissions (`tccutil reset Microphone` and `AudioCapture`, for Oatcake and for the
  recorder's own identifier), to be given again to itself.
  That's why the first recording after updating asks once more. An earlier copy of Oatcake
  started by something else then no longer records quietly: macOS asks first, in Oatcake's name.
  It can't tell you which copy is asking, so if that question appears when you haven't just
  started a recording, choose Don't Allow. Either answer replaces what macOS remembers for
  Oatcake, so afterwards run `tccutil reset Microphone local.oatcake` in Terminal and allow it
  again at your next recording.
- Oatcake itself is signed as using the microphone (`Resources/Oatcake.entitlements`) although
  only the recorder opens it: macOS counts the recorder's use as Oatcake's, and under the hardened
  runtime it won't ask for the permission at all without that.
- The app and the recorder are signed for the hardened runtime, so another program on your Mac
  can't load its own code into them to borrow the recorder's permissions. llama.cpp's server is
  signed for it too, but may load any library beside it (`Resources/Llama.entitlements`: its
  libraries come with it, and the release certificate has no Apple team for macOS to match them
  by), and it runs as Oatcake's child. So before every start of the server Oatcake checks its own
  signature over the whole app, as `codesign --verify --deep --strict` does, and that the app on
  the disk is the copy that's running: if a file in it has been changed, added or taken away (or
  the app signed again since it was opened), the server isn't started and Oatcake says so. That
  leaves a moment, between the check and the server loading its libraries, in which a file could
  still be swapped. A development copy running llama.cpp from `OATCAKE_LLAMA_DIR` isn't checked.
- Once a meeting is saved, the recording's working folder in Oatcake's own data folder is
  deleted: the audio, the analysis with its voice fingerprints, and the working copy of your
  notes. With **Keep call audio after saving** on, the audio goes into the meeting's own folder as
  `audio.m4a` first, so it's in one place and goes to the Trash with the meeting. A meeting saved
  without checking who's who (After a call) keeps its analysis and voice clips there, but not the
  call's full tracks, until its voices are named, you choose Keep these names, or the meeting itself
  goes (to the Trash, or deleted in Finder; that's noticed at launch and after the next save).
- Recording one call at a time is enforced by the app. If Oatcake crashes mid-call, the recorder
  carries on for up to ten minutes; opening Oatcake again in that time picks the recording up,
  and after it the recorder finishes by itself. A recorder that has gone is noticed within a
  couple of seconds and what it captured is kept, so nothing is left recording unseen or stuck.
- Who can publish a release, and what the install line runs, are covered under [Releasing](releasing.md).
