import Foundation

public enum Domains {
    /// Turns user input such as "https://www.YouTube.com/watch?v=1" into "youtube.com".
    /// Returns nil if it isn't a plausible domain name.
    public static func normalize(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
        if let i = s.firstIndex(where: { "/?#".contains($0) }) { s = String(s[..<i]) }
        if let at = s.lastIndex(of: "@") { s = String(s[s.index(after: at)...]) }
        if let colon = s.lastIndex(of: ":") { s = String(s[..<colon]) }
        while s.hasPrefix("*.") || s.hasPrefix(".") { s.removeFirst(s.hasPrefix("*.") ? 2 : 1) }
        while s.hasSuffix(".") { s.removeLast() }
        if s.hasPrefix("www.") { s.removeFirst(4) }

        let labels = s.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, s.count <= 253 else { return nil }
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-")
        for label in labels {
            guard !label.isEmpty, label.count <= 63, label.allSatisfy({ allowed.contains($0) }),
                  !label.hasPrefix("-"), !label.hasSuffix("-") else { return nil }
        }
        // A bare IP address is not a domain the hosts file can block.
        if labels.allSatisfy({ $0.allSatisfy(\.isNumber) }) { return nil }
        return s
    }

    /// Subdomains added for every blocked domain. The hosts file has no wildcards, so a
    /// domain only covers its subdomains if they are listed; these are the common ones.
    public static let commonSubdomains = ["www", "m", "mobile", "web", "app", "old", "new", "beta", "touch"]

    /// Every host name written to the hosts file for a list of domains.
    public static func hostNames(for domains: [String]) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for d in domains {
            for name in [d] + commonSubdomains.map({ "\($0).\(d)" }) where seen.insert(name).inserted {
                out.append(name)
            }
        }
        return out
    }
}

/// Editable starter lists.
public enum Presets {
    public static let all: [(name: String, sites: [String])] = [
        ("Social media", ["facebook.com", "instagram.com", "x.com", "twitter.com", "tiktok.com", "reddit.com",
                          "snapchat.com", "threads.net", "pinterest.com", "bsky.app", "tumblr.com", "linkedin.com"]),
        ("Video", ["youtube.com", "youtu.be", "youtube-nocookie.com", "netflix.com", "twitch.tv", "vimeo.com",
                   "primevideo.com", "disneyplus.com", "hulu.com", "max.com", "dailymotion.com"]),
        ("News", ["cnn.com", "bbc.com", "bbc.co.uk", "nytimes.com", "theguardian.com", "foxnews.com",
                  "washingtonpost.com", "news.google.com", "news.yahoo.com", "dailymail.co.uk", "nbcnews.com"]),
    ]
}

/// The marked section the daemon owns inside /etc/hosts.
public enum HostsFile {
    public static let beginMarker = "# >>> DaimonHunter: managed section, do not edit >>>"
    public static let endMarker = "# <<< DaimonHunter <<<"

    /// The file with any DaimonHunter section removed (an unterminated section is dropped to the end).
    public static func stripped(_ contents: String) -> String {
        var lines: [Substring] = []
        var inside = false
        for line in contents.split(separator: "\n", omittingEmptySubsequences: false) {
            if line == beginMarker { inside = true; continue }
            if inside { if line == endMarker { inside = false }; continue }
            lines.append(line)
        }
        while let last = lines.last, last.isEmpty { lines.removeLast() }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func section(for domains: [String]) -> String {
        let names = Domains.hostNames(for: domains)
        guard !names.isEmpty else { return "" }
        var s = beginMarker + "\n"
        for n in names { s += "0.0.0.0 \(n)\n:: \(n)\n" }
        s += endMarker + "\n"
        return s
    }

    /// The full file: the user's own lines followed by our section (if anything is blocked).
    public static func render(base: String, domains: [String]) -> String {
        let clean = stripped(base)
        let sec = section(for: domains)
        return sec.isEmpty ? clean : clean + "\n" + sec
    }

    /// A hosts file that still maps localhost is treated as sane enough to keep.
    public static func looksSane(_ contents: String) -> Bool {
        contents.split(separator: "\n").contains { line in
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            return parts.count >= 2 && parts[0] == "127.0.0.1" && parts.dropFirst().contains("localhost")
        }
    }

    public static let defaultContents = """
    ##
    # Host Database
    #
    # localhost is used to configure the loopback interface
    # when the system is booting.  Do not change this entry.
    ##
    127.0.0.1\tlocalhost
    255.255.255.255\tbroadcasthost
    ::1             localhost

    """
}
