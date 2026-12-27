//
//  LinkIconFinder.swift
//  ClipboardKit
//
//  Finds where a site keeps its sharpest icon. The system's own preview often returns a 16 or 32 pixel favicon.
//

import Foundation

enum LinkIconFinder
{
    /// Enough for a page's head. The rest of the page isn't downloaded.
    private static let maximumHeadLength = 600_000

    private static let maximumImageLength = 8_000_000

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 20
        return URLSession(configuration: configuration)
    }()

    /// The site's icons, best first: home screen icons, the web app's icons, then favicons from large to small.
    static func iconURLs(for page: URL) async -> [URL]
    {
        guard let (html, baseURL) = await self.head(of: page) else { return self.conventionalIconURLs(for: page) }

        let links = self.links(in: html, baseURL: baseURL)
        var icons = links.filter { $0.relations.contains("apple-touch-icon") || $0.relations.contains("apple-touch-icon-precomposed") }
            // One without a size is 180 pixels by convention.
            .sorted { ($0.size ?? 180) > ($1.size ?? 180) }
            .map(\.url)

        if let manifest = links.first(where: { $0.relations.contains("manifest") })
        {
            icons += await self.manifestIconURLs(at: manifest.url)
        }

        icons += self.conventionalIconURLs(for: baseURL)
        icons += links.filter { $0.relations.contains("icon") }.sorted { ($0.size ?? 0) > ($1.size ?? 0) }.map(\.url)

        // UIImage can't read SVG files.
        var seen = Set<URL>()
        return icons.filter { $0.scheme == "https" && $0.pathExtension.lowercased() != "svg" && seen.insert($0).inserted }
    }

    static func data(from url: URL) async -> Data?
    {
        guard url.scheme == "https", let (bytes, response) = try? await self.session.bytes(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              response.expectedContentLength <= Int64(self.maximumImageLength) else { return nil }

        return await self.read(bytes, limit: self.maximumImageLength)
    }

    /// The App Store artwork for a link: the app itself for an App Store link, or the site's own app, such as GitHub for github.com.
    static func appArtworkURL(for page: URL) async -> URL?
    {
        guard let host = page.host()?.lowercased() else { return nil }

        if host == "apps.apple.com", let component = page.pathComponents.last(where: { $0.hasPrefix("id") && Int($0.dropFirst(2)) != nil })
        {
            // An app that isn't sold in the US is only found in its own store.
            let country = page.pathComponents.dropFirst().first.flatMap { $0.count == 2 ? $0 : nil } ?? "us"
            return await self.apps(path: "lookup", query: ["id": String(component.dropFirst(2)), "country": country]).first?.artworkUrl512
        }

        // A subdomain can be a different product, such as Maps on maps.google.com, so its own icon is the safer choice.
        guard let brand = self.brand(in: host), self.mainSite(of: host).hasPrefix(brand + ".") else { return nil }
        let apps = await self.apps(path: "search", query: ["term": brand, "entity": "software", "limit": "5", "country": "us"])

        // The name alone matches unrelated apps, and the address alone matches small developers whose page is on the site.
        return apps.first { $0.isOperated(by: host) && $0.isNamed(brand) }?.artworkUrl512
    }
}

extension LinkIconFinder
{
    struct PageLink
    {
        var relations: Set<String>
        var url: URL
        var size: Int?
    }

    struct App: Decodable
    {
        var trackName: String?
        var sellerName: String?
        var sellerUrl: URL?
        var artworkUrl512: URL?

        /// Whether the developer's website and the link are on the same site.
        func isOperated(by host: String) -> Bool
        {
            guard let sellerHost = self.sellerUrl?.host()?.lowercased() else { return false }
            let site = LinkIconFinder.mainSite(of: host), sellerSite = LinkIconFinder.mainSite(of: sellerHost)
            return site == sellerSite || site.hasSuffix("." + sellerSite) || sellerSite.hasSuffix("." + site)
        }

        /// Whether the brand is a whole word in the app's name or seller name.
        func isNamed(_ brand: String) -> Bool
        {
            return [self.trackName, self.sellerName].contains { name in
                name?.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains { $0 == brand } == true
            }
        }
    }

    /// The `<link>` tags in a page's head.
    static func links(in html: String, baseURL: URL) -> [PageLink]
    {
        return html.matches(of: #/<link\b[^>]*>/#.ignoresCase()).compactMap { match in
            var attributes = [String: String]()
            for attribute in String(match.output).matches(of: #/([a-zA-Z-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))/#)
            {
                let value = attribute.output.2 ?? attribute.output.3 ?? attribute.output.4 ?? ""
                attributes[attribute.output.1.lowercased()] = value.replacingOccurrences(of: "&amp;", with: "&")
            }

            guard let relation = attributes["rel"], let href = attributes["href"], let url = URL(string: href, relativeTo: baseURL)?.absoluteURL else { return nil }
            return PageLink(relations: Set(relation.lowercased().split(separator: " ").map(String.init)), url: url, size: self.size(in: attributes["sizes"]))
        }
    }

    static func mainSite(of host: String) -> String
    {
        let prefix = ["www.", "m.", "mobile."].first { host.hasPrefix($0) }
        return String(host.dropFirst(prefix?.count ?? 0))
    }
}

private extension LinkIconFinder
{
    struct AppResponse: Decodable
    {
        var results: [App]
    }

    struct Manifest: Decodable
    {
        struct Icon: Decodable
        {
            var src: String
            var sizes: String?
            var purpose: String?
        }

        var icons: [Icon]?
    }

    /// The largest width in a `sizes` value, such as "16x16 32x32".
    static func size(in sizes: String?) -> Int?
    {
        return sizes?.lowercased().split(separator: " ").compactMap { $0.split(separator: "x").first.flatMap { Int($0) } }.max()
    }

    static func brand(in host: String) -> String?
    {
        let labels = host.split(separator: ".")
        guard labels.count >= 2 else { return nil }

        // Skip the second part of endings such as co.uk.
        var index = labels.count - 2
        if index > 0, ["co", "com", "org", "net", "gov", "ac"].contains(labels[index]) { index -= 1 }
        return labels[index].count >= 3 ? String(labels[index]) : nil
    }

    static func conventionalIconURLs(for page: URL) -> [URL]
    {
        return [URL(string: "/apple-touch-icon.png", relativeTo: page)?.absoluteURL].compactMap { $0 }
    }

    static func manifestIconURLs(at url: URL) async -> [URL]
    {
        guard let data = await self.data(from: url), let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else { return [] }

        return (manifest.icons ?? [])
            .filter { $0.purpose?.contains("monochrome") != true && (self.size(in: $0.sizes) ?? 0) >= 180 }
            .sorted { (self.size(in: $0.sizes) ?? 0) < (self.size(in: $1.sizes) ?? 0) }
            .compactMap { URL(string: $0.src, relativeTo: url)?.absoluteURL }
    }

    static func apps(path: String, query: [String: String]) async -> [App]
    {
        var components = URLComponents(string: "https://itunes.apple.com/" + path)
        components?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }

        guard let url = components?.url, let data = await self.data(from: url) else { return [] }
        return (try? JSONDecoder().decode(AppResponse.self, from: data))?.results ?? []
    }

    static func head(of page: URL) async -> (html: String, baseURL: URL)?
    {
        guard page.scheme == "https", let (bytes, response) = try? await self.session.bytes(from: page),
              response.mimeType?.contains("html") == true else { return nil }

        let data = await self.read(bytes, limit: self.maximumHeadLength, until: Data("</head>".utf8))
        return (String(decoding: data ?? Data(), as: UTF8.self), response.url ?? page)
    }

    static func read(_ bytes: URLSession.AsyncBytes, limit: Int, until marker: Data? = nil) async -> Data?
    {
        var data = Data()

        do
        {
            for try await byte in bytes
            {
                data.append(byte)

                if let marker, byte == marker.last, data.suffix(marker.count) == marker { break }
                if data.count >= limit { return marker == nil ? nil : data }
            }
        }
        catch
        {
            return nil
        }

        return data
    }
}
