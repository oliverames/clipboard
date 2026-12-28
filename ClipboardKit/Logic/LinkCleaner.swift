//
//  LinkCleaner.swift
//  ClipboardKit
//
//  Takes the parts out of a link that only say who shared it or where it was tapped. The page stays the same.
//

import Foundation

public enum LinkCleaner
{
    /// Parameters that only track, whatever the site.
    private static let trackers: Set<String> = [
        "fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "twclid", "ttclid", "li_fat_id", "srsltid",
        "igsh", "igshid", "mc_cid", "mc_eid", "mkt_tok", "_hsenc", "_hsmi", "vero_id", "oly_enc_id", "oly_anon_id"
    ]

    /// Names too short or common to remove everywhere, by the site that tracks with them.
    private static let trackersBySite: [(domains: [String], names: Set<String>)] = [
        (["youtube.com", "youtu.be"], ["si", "feature", "pp"]),
        (["spotify.com"], ["si"]),
        (["x.com", "twitter.com"], ["s", "t"]),
        (["tiktok.com"], ["_r", "_t", "is_from_webapp", "sender_device", "web_id"])
    ]

    private static let amazonTrackers: Set<String> = [
        "ref", "ref_", "tag", "ascsubtag", "linkcode", "linkid", "qid", "sr", "crid", "sprefix", "dib", "dib_tag", "_encoding", "content-id", "social_share"
    ]
    private static let amazonPrefixes = ["pd_rd_", "pf_rd_", "cm_sw_", "cm_mmc"]

    public static func clean(_ url: URL) -> URL
    {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host()?.lowercased(),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }

        let queryItems = components.percentEncodedQueryItems ?? []

        // A signed link stops working when any part of it changes.
        guard !queryItems.contains(where: { $0.name.lowercased().contains("signature") }) else { return url }

        let isAmazon = host.wholeMatch(of: #/(.+\.)?amazon\.[a-z]{2,3}(\.[a-z]{2})?/#) != nil
        let siteTrackers = self.trackersBySite.first { $0.domains.contains { host == $0 || host.hasSuffix("." + $0) } }?.names ?? []

        let keptItems = queryItems.filter { (item) in
            let name = item.name.lowercased()
            if name.hasPrefix("utm_") || self.trackers.contains(name) || siteTrackers.contains(name) { return false }
            return !(isAmazon && (self.amazonTrackers.contains(name) || self.amazonPrefixes.contains(where: name.hasPrefix)))
        }

        var path = components.percentEncodedPath
        if isAmazon, let range = path.range(of: "/ref=") { path = String(path[..<range.lowerBound]) }

        // Building the link again can change how it's written, so one with nothing to remove is left alone.
        guard keptItems.count < queryItems.count || path != components.percentEncodedPath else { return url }

        components.percentEncodedPath = path
        components.percentEncodedQueryItems = keptItems.isEmpty ? nil : keptItems
        return components.url ?? url
    }

    /// Cleans every link in the text, or returns nil if there's nothing to clean.
    public static func clean(_ text: String) -> String?
    {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }

        let result = NSMutableString(string: text)
        for match in detector.matches(in: text, range: NSRange(location: 0, length: result.length)).reversed()
        {
            guard let url = URL(string: result.substring(with: match.range)) else { continue }

            let cleanURL = self.clean(url)
            if cleanURL != url { result.replaceCharacters(in: match.range, with: cleanURL.absoluteString) }
        }

        return (result as String) == text ? nil : result as String
    }
}
