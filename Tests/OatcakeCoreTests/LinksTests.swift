import Foundation
@testable import OatcakeCore
import Testing

/// A web link in a summary or a draft: opened straight away only when its text is its address.
@Suite struct LinksTests {
    private func click(_ text: String, _ address: String) throws -> LinkClick {
        linkClick(text: text, url: try #require(URL(string: address)))
    }

    private func question(_ text: String, _ address: String) throws -> LinkQuestion {
        guard case .ask(let question) = try click(text, address) else {
            Issue.record("“\(text)” to \(address) wasn’t asked about")
            return LinkQuestion(title: "", text: "", misleading: false)
        }
        return question
    }

    /// The text is the address, however it's written: with or without the scheme, "www." or a slash
    /// at the end, and whatever the capitals in the site's name.
    @Test func textThatIsTheAddressOpens() throws {
        #expect(try click("https://example.com/page?x=1#top", "https://example.com/page?x=1#top") == .open)
        #expect(try click("example.com", "https://example.com") == .open)
        #expect(try click("example.com", "https://example.com/") == .open)
        #expect(try click("example.com/docs/", "https://example.com/docs") == .open)
        #expect(try click("EXAMPLE.com/Docs", "HTTPS://Example.COM/Docs/") == .open)
        #expect(try click("www.example.com", "https://example.com/") == .open)
        #expect(try click("example.com", "http://www.example.com") == .open)
        #expect(try click("https://example.com:443/a", "https://example.com/a") == .open)
        #expect(try click("example.com:8080/a", "https://example.com:8080/a") == .open)
        #expect(try click("  https://example.com \n", "https://example.com") == .open)
        #expect(try click("192.168.1.20/admin", "http://192.168.1.20/admin") == .open)
    }

    /// Words, or an address that isn't quite the link's, ask first: the site it opens, then the
    /// whole address. Nothing about these is a trick, so opening is the answer Return gives.
    @Test func textThatIsNotTheAddressAsks() throws {
        #expect(try question("Q3 report", "https://example.com/reports/q3?x=1")
                == LinkQuestion(title: "Open this link?", text: "“Q3 report” opens example.com.\n\nhttps://example.com/reports/q3?x=1", misleading: false))
        // The site's name alone, for a page on it: where it goes is no surprise, but which page is.
        #expect(try question("example.com", "https://www.example.com/reports/q3")
                == LinkQuestion(title: "Open this link?", text: "This link opens www.example.com.\n\nhttps://www.example.com/reports/q3", misleading: false))
        // A scheme the text writes has to be the link's.
        #expect(try question("https://example.com", "http://example.com").text == "This link opens example.com.\n\nhttp://example.com")
        // A page's capitals, its query and its fragment are part of the address; so is a port.
        for (text, address) in [("example.com/docs", "https://example.com/Docs"), ("example.com/a?x=1", "https://example.com/a?x=2"),
                                ("example.com/a", "https://example.com/a#pay"), ("example.com/a", "https://example.com:8443/a")] {
            #expect(try question(text, address).misleading == false)
        }
        // A word with a dot in it isn't an address, and nor is a sentence that has one in it.
        #expect(try question("v1.2", "https://example.com").text.hasPrefix("“v1.2” opens example.com."))
        #expect(try question("notes", "https://example.com").text.hasPrefix("“notes” opens example.com."))
        #expect(try question("Sign in at example.org today", "https://example.com").text.hasPrefix("“Sign in at example.org today” opens example.com."))
        // Quoted on one line, without characters that can't be seen, and not at length.
        #expect(try question("Pay\u{202E}\nnow", "https://example.com").text.hasPrefix("“Pay now” opens example.com."))
        #expect(try question(String(repeating: "word ", count: 30), "https://example.com").text.hasPrefix("“word word word word word word word word word word word word…” opens"))
        #expect(try question("", "https://example.com").text.hasPrefix("This link opens example.com."))
    }

    /// The dangerous one: text that is itself an address, and another site's. The question says both,
    /// and opening isn't the answer Return gives.
    @Test func textThatIsAnotherAddressSaysSo() throws {
        #expect(try question("https://bank.example/signin", "https://elsewhere.example/bank.example/signin")
                == LinkQuestion(title: "This link doesn’t go where its text says",
                                text: "Its text says bank.example, but it opens elsewhere.example.\n\nhttps://elsewhere.example/bank.example/signin\n\nOpen it only if you know that site.",
                                misleading: true))
        // The real site is the end of the name, not its start; and another part of the same site is another name.
        #expect(try question("bank.example", "https://bank.example.elsewhere.example").text.hasPrefix("Its text says bank.example, but it opens bank.example.elsewhere.example."))
        #expect(try question("www.bank.example", "https://signin.bank.example").text.hasPrefix("Its text says www.bank.example, but it opens signin.bank.example."))
        #expect(try question("jane@bank.example", "https://elsewhere.example").misleading)
    }

    /// An address written to hide where it goes always asks, even when its text matches it, and is
    /// shown as the site it really opens.
    @Test func disguisedAddressesAlwaysAsk() throws {
        // A sign-in name before the @ reads as the site.
        let signIn = "https://bank.example@elsewhere.example/"
        #expect(try question(signIn, signIn)
                == LinkQuestion(title: "Check where this link goes",
                                text: "This link opens elsewhere.example. The part of the address before the @ is a sign-in name, not the site.\n\n\(signIn)\n\nOpen it only if you know that site.",
                                misleading: true))
        #expect(try question("bank.example", signIn).text.hasPrefix("Its text says bank.example, but it opens elsewhere.example. The part of the address before the @"))
        // A name with a letter from another alphabet (the first letter here is Cyrillic) is shown as it really is.
        let lookalike = "https://\u{430}pple.example/x"
        let other = try question("\u{430}pple.example/x", lookalike)
        #expect(other.title == "Check where this link goes" && other.misleading)
        #expect(other.text.hasPrefix("This link opens xn--pple-43d.example. The site’s name is in letters from another alphabet"))
        #expect(other.text.contains("\n\nhttps://xn--pple-43d.example/x\n\n") && !other.text.contains("\u{430}"))
        #expect(try question("xn--pple-43d.example", "https://xn--pple-43d.example").misleading)
        // A name spelled in % codes.
        #expect(try question("example.com", "https://exa%6dple.com/").text.hasPrefix("This link opens example.com. The site’s name is spelled in % codes"))
    }

    /// Only http and https are ever opened, as before: mail, files and other apps' links are left alone.
    @Test func onlyWebAddressesOpen() throws {
        for address in ["mailto:jane@example.com", "file:///etc/passwd", "tel:+15550100", "ftp://example.com/a", "javascript:alert(1)", "zoommtg://example.com/join",
                        "oatcake-stamp:12:34", "Team/2026-11-09%201000%20Weekly%20sync", "//example.com/a", "https:///a", "https:example.com"] {
            #expect(try click(address, address) == .ignore)
            #expect(linkHint(try #require(URL(string: address))) == nil)
        }
    }

    /// Resting the pointer on a link shows its whole address, after the site it really opens when
    /// the address hides that.
    @Test func hintIsTheWholeAddress() throws {
        let hint = { (address: String) in linkHint(try #require(URL(string: address))) }
        #expect(try hint("https://example.com/reports/q3?x=1#top") == "https://example.com/reports/q3?x=1#top")
        #expect(try hint("https://bank.example@elsewhere.example/") == "Opens elsewhere.example: https://bank.example@elsewhere.example/")
        #expect(try hint("https://\u{430}pple.example") == "Opens xn--pple-43d.example: https://xn--pple-43d.example")
        let long = "https://example.com/" + String(repeating: "a", count: 500)
        #expect(try hint(long) == String(long.prefix(400)) + "… (120 more characters)")
        #expect(try question("here", long).text == "“here” opens example.com.\n\n" + String(long.prefix(400)) + "… (120 more characters)")
    }

    /// What Markdown makes of a link is what's checked: a bare address is a link whose text is
    /// itself, and a name in another alphabet arrives in its real form.
    @Test func linksAsMarkdownReadsThem() throws {
        let markdown = "Docs at https://example.com/docs and [\u{430}pple.example](https://\u{430}pple.example) and [the plan](https://example.com/plan)."
        let parsed = try AttributedString(markdown: markdown, options: .init(allowsExtendedAttributes: false, interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible))
        let links = parsed.runs.compactMap { run in run.link.map { (String(parsed[run.range].characters), $0) } }
        #expect(links.map(\.0) == ["https://example.com/docs", "\u{430}pple.example", "the plan"])
        #expect(linkClick(text: links[0].0, url: links[0].1) == .open)
        guard case .ask(let lookalike) = linkClick(text: links[1].0, url: links[1].1), case .ask(let plan) = linkClick(text: links[2].0, url: links[2].1) else {
            Issue.record("A link whose text isn’t its address wasn’t asked about")
            return
        }
        #expect(lookalike.misleading && lookalike.text.contains("xn--pple-43d.example"))
        #expect(!plan.misleading && plan.text == "“the plan” opens example.com.\n\nhttps://example.com/plan")
    }
}
