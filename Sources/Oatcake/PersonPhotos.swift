// The photos avatars show for people Oatcake recognises, while Settings › People › Show photos from
// Gravatar is on. The asking and the keeping are the core's (Gravatar.swift): this runs its passes
// in the background and holds what they found for Avatar to draw.

import AppKit
import OatcakeCore
import SwiftUI

@MainActor @Observable
final class PersonPhotos {
    /// By the person's name, trimmed and in lower case: Avatar is only ever given a name.
    private var images: [String: NSImage] = [:]
    /// The same photos as their files' bytes, to tell when a pass has changed nothing.
    @ObservationIgnored private var shown: [String: Data] = [:]
    @ObservationIgnored var config: @MainActor () -> Config = { Config.defaults() }
    @ObservationIgnored private var pass: Task<Void, Never>?
    @ObservationIgnored private var lastPass = Date.distantPast

    /// The photo for someone of this name, if one is kept for them. Nobody has one while the switch is off.
    func image(for name: String) -> NSImage? {
        images.isEmpty ? nil : images[name.trimmed.lowercased()]
    }

    /**
     * Looks again at who has an email address and which photos are kept, and asks Gravatar about
     * anyone who's due (none of it on the main thread). Run at launch, when the switch changes, and
     * whenever the people Oatcake recognises do. One pass at a time: a pass still asking is stopped
     * and this one follows it, so nothing more is asked for once the switch is off, and a photo
     * fetched for an address that has just been removed is cleared away by the pass behind it.
     */
    func refresh() {
        let config = config()
        let earlier = pass
        earlier?.cancel()
        lastPass = Date()
        pass = Task {
            await earlier?.value
            let files = await AvatarCache().refresh(config)
            let loaded = await Self.read(files)
            guard !Task.isCancelled, loaded != shown else { return }
            shown = loaded
            images = loaded.reduce(into: [:]) { images, photo in images[photo.key.trimmed.lowercased()] = NSImage(data: photo.value) }
        }
    }

    /// Called every half minute by the app's timer. An hour after the last pass there's another, so
    /// a lookup that failed (the Mac was offline) is tried again, and a photo is asked about again
    /// once its 30 days are up, without Oatcake being reopened. A pass with nothing due asks nothing.
    func refreshIfStale() {
        if config().gravatarPhotos, Date().timeIntervalSince(lastPass) >= 3_600 { refresh() }
    }

    @concurrent private nonisolated static func read(_ files: [String: URL]) async -> [String: Data] {
        files.compactMapValues { try? Data(contentsOf: $0) }
    }
}
