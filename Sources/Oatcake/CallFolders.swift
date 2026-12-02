// A call's folder as Record a call's folder picker has it, shared with Home: Home keeps a call's brief
// with the folder Record a call would open on, so a brief written in one is the call's in the other.

import OatcakeCore

/// The folder picker's two choices that aren't a folder's path.
let topLevel = "\u{0}top"
let newFolder = "\u{0}new"

/// A suggested folder as the picker has it.
func pickerValue(_ folder: CallFolder) -> String {
    switch folder {
    case .topLevel: topLevel
    case .existing(let path): path
    case .new: newFolder
    }
}

/// The folder Record a call opens on for a call: the one it suggests, unless the brief kept for the
/// call was written for another, chosen by hand (see folderForRecording).
func folderTaken(suggested: String, brief: CallBrief?, tree: TreeNode?) -> String {
    folderForRecording(suggested: suggested, brief: brief.map { (folder: $0.folder, suggested: $0.suggested) }) {
        $0 == topLevel || $0 == newFolder || tree?.find($0)?.kind == .folder
    }
}

/// A call's earlier meetings (their paths, newest first): its series', whichever folder it goes in
/// (see earlierMeetings).
func earlierMeetingPaths(in tree: TreeNode, title: String, series: String?, named folder: String? = nil) -> [String] {
    earlierMeetings(in: tree, title: title, series: series, named: folder).map(\.path)
}
