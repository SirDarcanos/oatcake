// Web links in a summary or a draft for sharing. Both are written by the model from what was said
// on a call, so an address somebody said, or wanted clicked, can come out as a link whose text
// says something else. A link stays a link, since you paste your own into a summary too, but its
// text is checked against where it goes before the browser is opened: one whose text is its
// address opens straight away, and any other asks first, showing the whole address. The rule is
// here, where it can be tested; the window does the asking (MeetingView.openWebLink).

import Foundation

/// What a click on a link in a summary or a draft does.
public enum LinkClick: Equatable, Sendable {
    /// Its text is its address: the browser opens it.
    case open
    /// Its text isn't its address, or the address hides where it goes: asked about first.
    case ask(LinkQuestion)
    /// Not a web address (mail, a file, another app's own kind of link): never opened.
    case ignore
}

/// The question asked before a link is opened.
public struct LinkQuestion: Equatable, Sendable {
    public var title: String
    /// Where the link goes, the whole address, and what's odd about it when something is.
    public var text: String
    /// The text names another site, or the address is written to look like one: opening it isn't
    /// the answer Return gives.
    public var misleading: Bool
}

/// A web address in the parts it's compared by.
private struct WebAddress: Equatable {
    var scheme: String
    /// In lower case and as it really is: "xn--…" for a name in another alphabet, whatever a "%" in
    /// it stood for, and without "www." or a dot at its end.
    var host: String
    /// nil for the scheme's own port.
    var port: Int?
    /// Without a slash at its end: "/docs/" and "/docs" are one page to anyone reading them.
    var path: String
    var query: String?
    var fragment: String?
    /// The host as it's shown to you: `host` with its "www.".
    var shownHost: String
    /// Has a name or password before an @ ("https://bank.example@elsewhere.example"), which reads
    /// as the site and isn't.
    var hasUserInfo = false
    /// The host was written with "%" codes, which hide a name from the eye.
    var hasCodedHost = false

    /// A name from another alphabet, which can be made to look like a different site's.
    var inAnotherAlphabet: Bool { host.split(separator: ".").contains { $0.hasPrefix("xn--") } }
    var disguised: Bool { hasUserInfo || hasCodedHost || inAnotherAlphabet }
}

/// A URL as a web address, or nil when it isn't one: only http and https, and only with a host.
private func webAddress(_ url: URL) -> WebAddress? {
    guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
          let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
          var host = url.host(percentEncoded: false)?.lowercased() else { return nil }
    while host.hasSuffix(".") { host.removeLast() }
    guard !host.isEmpty else { return nil }
    let ownPort = scheme == "https" ? 443 : 80
    var path = parts.percentEncodedPath
    if path.hasSuffix("/") { path.removeLast() }
    return WebAddress(scheme: scheme, host: host.hasPrefix("www.") ? String(host.dropFirst(4)) : host, port: parts.port == ownPort ? nil : parts.port,
                      path: path, query: parts.percentEncodedQuery, fragment: parts.percentEncodedFragment, shownHost: host,
                      hasUserInfo: parts.user != nil || parts.password != nil, hasCodedHost: (parts.encodedHost ?? "").contains("%"))
}

/// A site's name as people write one: words joined by dots that end in letters, or four numbers.
private let siteName = try! NSRegularExpression(pattern: #"^(?:(?:[a-z0-9-]+\.)+[a-z][a-z0-9-]*[a-z]|\d{1,3}(?:\.\d{1,3}){3})$"#)

/// A link's text as a web address, when that's all it is: "https://example.com/page", or without
/// the scheme, "example.com/page". Words, or words with an address among them, aren't one.
private func addressWritten(_ text: String) -> (address: WebAddress, withScheme: Bool)? {
    let text = text.trimmed
    guard !text.isEmpty, text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
    let withScheme = text.range(of: #"^https?://"#, options: [.regularExpression, .caseInsensitive]) != nil
    guard let url = URL(string: withScheme ? text : "https://" + text), let address = webAddress(url) else { return nil }
    // Without a scheme, only what reads as a site: "notes" or "v1.2" is a word, not an address.
    guard withScheme || firstMatch(siteName, address.host) != nil else { return nil }
    return (address, withScheme)
}

/// The most of an address a question or a hint shows. The site it goes to is said before it, so
/// nothing that matters is in the part left off.
private let longestAddressShown = 400

/// An address in full, as it's shown to you: the form the browser is given, which has no letters
/// that look like others.
private func shown(_ url: URL) -> String {
    let address = url.absoluteString
    guard address.count > longestAddressShown else { return address }
    return "\(address.prefix(longestAddressShown))… (\(address.count - longestAddressShown) more characters)"
}

/// A link's text for quoting in a question: on one line, without characters that can't be seen
/// (some of which turn the text round), and not at length.
private func quoted(_ text: String) -> String {
    let visible = String(String.UnicodeScalarView(text.unicodeScalars.filter { ![.control, .format].contains($0.properties.generalCategory) || $0 == "\n" || $0 == "\t" }))
    let line = visible.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmed
    return line.count > 60 ? String(line.prefix(59)).trimmed + "…" : line
}

/**
 * What a click on a link does, from its text and where it goes.
 *
 * It opens straight away only when the text is the address: the same site (whatever the capitals,
 * with or without "www."), page, query and fragment, with or without a slash at the end. The text
 * can leave "https://" off; if it writes a scheme, it has to be the link's. Everything else asks
 * first: words, a site's name alone when the link goes to a page on it, and above all text that
 * is itself another address, where the question says both. An address with a sign-in name before
 * an @, a host in "%" codes or a name in another alphabet always asks, even when its text matches,
 * and is shown as the site it really goes to. Anything that isn't http or https isn't opened.
 */
public func linkClick(text: String, url: URL) -> LinkClick {
    guard let link = webAddress(url) else { return .ignore }
    let written = addressWritten(text)
    if let written, !link.disguised, !written.address.hasUserInfo,
       !written.withScheme || written.address.scheme == link.scheme,
       written.address.host == link.host, written.address.port == link.port, written.address.path == link.path,
       written.address.query == link.query, written.address.fragment == link.fragment {
        return .open
    }
    let elsewhere = written.flatMap { $0.address.host == link.host ? nil : $0.address.shownHost }
    let said = quoted(text)
    var lines: [String]
    if let elsewhere {
        lines = ["Its text says \(elsewhere), but it opens \(link.shownHost)."]
    } else {
        lines = [said.isEmpty || written != nil ? "This link opens \(link.shownHost)." : "“\(said)” opens \(link.shownHost)."]
    }
    if link.hasUserInfo { lines.append("The part of the address before the @ is a sign-in name, not the site.") }
    if link.inAnotherAlphabet { lines.append("The site’s name is in letters from another alphabet, which can look like a different site’s. It’s written here as it really is.") }
    if link.hasCodedHost { lines.append("The site’s name is spelled in % codes in the address.") }
    let misleading = elsewhere != nil || link.disguised
    var text = lines.joined(separator: " ") + "\n\n" + shown(url)
    if misleading { text += "\n\nOpen it only if you know that site." }
    return .ask(LinkQuestion(title: elsewhere != nil ? "This link doesn’t go where its text says" : link.disguised ? "Check where this link goes" : "Open this link?",
                             text: text, misleading: misleading))
}

/// What resting the pointer on a link shows: its whole address, after the site it really goes to
/// when the address is written to hide that. nil for anything that isn't a web address.
public func linkHint(_ url: URL) -> String? {
    guard let link = webAddress(url) else { return nil }
    return link.disguised ? "Opens \(link.shownHost): \(shown(url))" : shown(url)
}
