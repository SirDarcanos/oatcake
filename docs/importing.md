# Importing

An audio or video file recorded anywhere else, and the meetings you have in Granola or Quill.

## An audio or video file

A recording made somewhere else (a voice memo, a call recorded in another app, a video of a
meeting) becomes a meeting like one Oatcake recorded. Open Settings › Storage › Import a recording ›
**Import…**, or File › **Import Recording…**, and pick the file: anything macOS can play, such as
`.m4a`, `.mp3`, `.wav`, `.aiff`, `.flac`, `.mp4` or `.mov`. Of a video, only the sound is used. One
file at a time, each up to 8 hours long.

Oatcake reads the file and makes its own copy of the sound (about 115 MB an hour, in its own data
folder, until the meeting is saved). The file you picked isn't changed or moved. While the copy is
made, the sidebar shows the file under Who's who as **Importing**, and Settings shows how far it
has got. From there it's [processed](how-it-works.md#2-process) like a call that has just ended:
transcribed, split into voices, and then it waits in [Who's who](how-it-works.md#3-review-whos-who),
or is saved by itself when [After a call](settings.md#general) says so. Nothing leaves the Mac: it's
the same speech models, given a file instead of a call.

A file is one track, so nobody in it is taken to be you. Every voice gets a card in Who's who, your
own included, and the card with your name has nothing in it and says so. Name your voice like
the others, or choose **Merge With** and your name on its card to have its lines saved as yours
(**Undo** on your card puts it back). You're listed among the meeting's participants only once one
of its voices is yours.

The meeting's title starts as the file's name without its extension, and its date is when the
file was created (or last changed, when that isn't known). It's saved into the folder the meeting
list is showing when you import; the title and the folder can be changed in Who's who. With
**Keep call audio after saving** on, the sound is kept in the meeting as `audio.m4a`, as a call's is.

Oatcake says why, and imports nothing, when a file has no sound in it, can't be read, is longer
than 8 hours, or needs more room than the disk has free. Quit while a file is being imported and
the part-made copy is cleared away the next time Oatcake opens: import the file again. **Discard…**
deletes Oatcake's copy and transcript, never the file. The import is in
`Sources/OatcakeCore/ImportRecording.swift`.

## Granola

Export your notes from Granola (it gives you a `.zip` holding a CSV), then in Oatcake open
Settings › Storage › Import from Granola › **Import…** and pick the `.zip` (or the CSV inside it). Each
note becomes a meeting folder with `summary.md`, `transcript.md`, `notes.md` (when Granola kept
your notes) and `meeting.json`, under a **Granola** folder in your Meetings folder. Notes that
share a title, like a weekly meeting, are grouped in a subfolder named after it; drag folders
wherever you like afterwards. Each meeting remembers its Granola note, so importing the same
export again (or a newer one) skips meetings that are already there, wherever you've moved them.

Granola's export has no speaker names or timestamps in its transcripts, so they show as plain
paragraphs, and it has no participants or end times. An imported meeting is marked Granola in the
meeting list and says it was imported. The import is in `Sources/OatcakeCore/Granola.swift`.

## Quill

Make a backup in Quill (it gives you a `QuillBackup-<date>.zip`), then in Oatcake open
Settings › Storage › Import from Quill › **Import…** and pick the `.zip`. Each meeting becomes a meeting
folder under a **Quill** folder, with meetings that share a title grouped in a subfolder as for
Granola. The folder holds:

- `transcript.md`, with times and speakers: your microphone is you, and voices on the call carry
  the names Quill matched to them, or "Voice 1", "Voice 2"…
- `summary.md`, made from Quill's notes on the meeting, if it wrote any.
- `audio.m4a`, the combined recording, whatever **Keep call audio after saving** is set to. Quill's separate
  mic and system tracks are left out.
- `meeting.json`, with the start and end times and the people named in the transcript.

Quill's search index (`vector_store.db`), contacts, threads and settings aren't imported, and
neither is a meeting with nothing in it (no words, notes or recording). Importing again skips
meetings already there. The import is in `Sources/OatcakeCore/Quill.swift`.
