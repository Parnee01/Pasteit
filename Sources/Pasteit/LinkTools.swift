import Foundation

/// What can be done with a copied web link without going on the network: take the tracking out, name its site, write it in Markdown.
enum LinkTools {
    /// Query parameters that only say where a click came from (advertising and mail campaigns, share buttons).
    private static let tracking: Set<String> = ["fbclid", "gclid", "gbraid", "wbraid", "dclid", "msclkid", "mc_cid", "mc_eid", "igshid", "yclid",
                                                 "twclid", "ttclid", "_hsenc", "_hsmi", "vero_id", "ref_src"]
    /// "si" is a share id on these sites, and a real parameter on others.
    private static let shareIdHosts: Set<String> = ["youtu.be", "youtube.com", "open.spotify.com", "spotify.link"]

    private static func isTracking(_ name: String, host: String?) -> Bool {
        let name = name.lowercased()
        if name.hasPrefix("utm_") || tracking.contains(name) { return true }
        guard name == "si", let host = host?.lowercased() else { return false }
        return shareIdHosts.contains(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)
    }

    private static func components(_ text: String) -> URLComponents? {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.contains(where: \.isWhitespace), let parts = URLComponents(string: word), let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme), parts.host != nil else { return nil }
        return parts
    }

    /// The link without its tracking parameters; nil if it has none (or is not a web link). Everything else is left as it was,
    /// the fragment and the other parameters in their own spelling.
    static func cleaned(_ text: String) -> String? {
        guard var parts = components(text), let items = parts.percentEncodedQueryItems else { return nil }
        let kept = items.filter { !isTracking($0.name, host: parts.host) }
        guard kept.count != items.count else { return nil }
        parts.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        return parts.string
    }

    /// The site of a web link, without "www.".
    static func domain(of text: String) -> String? {
        guard let host = components(text)?.host?.lowercased() else { return nil } // a site's name is not case-sensitive
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// [example.com](https://example.com/page): the site's name as the words, to be changed by hand (the page's title would
    /// need the network).
    static func markdown(for text: String) -> String? {
        guard let site = domain(of: text) else { return nil }
        return "[\(site)](\(text.trimmingCharacters(in: .whitespacesAndNewlines)))"
    }
}
