import CoreGraphics
import Foundation
import ImageIO
import MapKit
import PDFKit
import Vision
import WebKit
import os

/// A restaurant that isn't one of Tally's chains, found in Apple Maps.
struct Restaurant: Hashable, Sendable {
    var name: String
    /// "1658 Market St, San Francisco"
    var address: String?
    var website: URL?
}

/// Finds a restaurant by the words said ("zuni cafe", "joe's pizza in new york") in Apple Maps. Only those words, and
/// roughly where you are when Tally may know it, are sent.
enum RestaurantFinder {
    static func find(_ said: String, near: CLLocationCoordinate2D?) async -> Restaurant? {
        // "Nations restaurant" finds an Irie Nation Restaurant; "nations" finds the Nation's meant.
        let telling = said.split(separator: " ").filter { !common.contains(FoodSearch.singular(FoodSearch.tokens(String($0)).joined())) }.joined(separator: " ")
        var tries = [(said, near)]
        if telling != said, !telling.isEmpty, !RestaurantLookup.namesCity(said) { tries.append((telling, near)) }
        if near != nil { tries.append((said, nil)) }
        var loose: MKMapItem?
        for (words, near) in tries {
            guard !Task.isCancelled else { return nil }
            let items = await search(words, near: near)
            if let match = items.first(where: { starts($0.name ?? "", said: said) }) { return restaurant(match) }
            loose = loose ?? items.first { isNamed($0.name ?? "", said: said) }
        }
        if let loose { return restaurant(loose) }
        log.info("Maps has nothing by that name")
        return nil
    }

    private static let log = Logger(subsystem: "com.tally", category: "restaurant")

    private static func search(_ said: String, near: CLLocationCoordinate2D?) async -> [MKMapItem] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = said
        request.resultTypes = .pointOfInterest
        if let near {
            request.region = MKCoordinateRegion(center: near, latitudinalMeters: 40_000, longitudinalMeters: 40_000)
        }
        guard let response = try? await MKLocalSearch(request: request).start() else { return [] }
        return response.mapItems.filter { item in item.pointOfInterestCategory.map { !notFood.contains($0) } ?? true }
    }

    private static func restaurant(_ match: MKMapItem) -> Restaurant {
        Restaurant(name: match.name ?? "", address: match.address?.shortAddress ?? match.address?.fullAddress, website: RestaurantMenu.secure(match.url))
    }

    private static let notFood: Set<MKPointOfInterestCategory> = [
        .airport, .atm, .bank, .carRental, .evCharger, .fireStation, .fitnessCenter, .gasStation, .hospital, .laundry,
        .library, .parking, .pharmacy, .police, .postOffice, .publicTransport, .restroom, .school, .university,
    ]
    /// Words in many names, which don't tell one place from another.
    private static let common: Set<String> = ["the", "cafe", "restaurant", "bar", "grill", "kitchen", "house", "diner",
                                              "pizza", "pizzeria", "bakery", "coffee", "shop", "and", "of", "in"]

    /// Maps answers with something nearby even when nothing has the name, so a telling word of it must have been said.
    static func isNamed(_ name: String, said: String) -> Bool {
        if starts(name, said: said) { return true }
        let words = Set(FoodSearch.tokens(name).map(FoodSearch.singular)), said = Set(FoodSearch.tokens(said).map(FoodSearch.singular))
        let telling = words.subtracting(common)
        guard !telling.isEmpty else { return words.isSubset(of: said) }
        return telling.intersection(said).count * 2 >= telling.count
    }

    /// People say the start of a name: "Nations" is Nation's Giant Hamburgers. The city isn't part of it.
    static func starts(_ name: String, said: String) -> Bool {
        let ordered = FoodSearch.tokens(name).map(FoodSearch.singular)
        let words = Set(ordered)
        let start = Set(FoodSearch.tokens(said).prefix { $0 != "in" }.map(FoodSearch.singular)).subtracting(common)
        return !start.isEmpty && start.isSubset(of: words) && ordered.first { !common.contains($0) }.map(start.contains) == true
    }
}

/// Reads a restaurant's website for its menu: its pages, PDFs, and pictures of menus.
enum RestaurantMenu {
    private static let log = Logger(subsystem: "com.tally", category: "restaurant")

    struct Page: Sendable {
        var url: URL
        var lines: [String]
        var links: [URL] = []
        var images: [Picture] = []
        /// Read by `RenderedPage`.
        var rendered = false
    }

    struct Picture: Hashable, Sendable {
        var url: URL
        /// What the page calls it, with its file name.
        var label: String
    }

    static let maxPages = 6

    /// Everything on the site that looks like a menu, the front page included.
    static func read(_ website: URL) async -> [Page] {
        guard let front = await page(website) else { return [] }
        var pages = [front]
        var seen: Set<URL> = [website, front.url]
        // A "Menus" page often only links to the menus, so go one step further.
        var next = front.links
        for _ in 0..<2 {
            let todo = next.filter { seen.insert($0).inserted }.prefix(maxPages - pages.count)
            guard !todo.isEmpty else { break }
            let found = await withTaskGroup(of: (Int, Page?).self) { group in
                for (i, url) in todo.enumerated() { group.addTask { (i, await page(url)) } }
                var all: [(Int, Page)] = []
                for await (i, page) in group { if let page { all.append((i, page)) } }
                return all.sorted { $0.0 < $1.0 }.map(\.1)
            }
            pages += found
            next = found.flatMap(\.links)
        }
        return pages
    }

    // MARK: Finding the dish

    /// The dish as this menu lists it, or nil when no line has the words said.
    static func dish(_ said: String, in pages: [Page]) -> (name: String, text: String, page: URL)? {
        let words = FoodSearch.queryWords(said).map(FoodSearch.singular)
        guard !words.isEmpty else { return nil }
        var best: (score: Double, page: Page, line: Int)?
        for page in pages {
            for (i, line) in page.lines.enumerated() {
                let have = FoodSearch.tokens(line).map(FoodSearch.singular)
                // "Morning Bun Latte" isn't a morning bun.
                guard !have.isEmpty, drinks.intersection(have).isSubset(of: words) else { continue }
                let hits = words.filter { word in have.contains { $0 == word || (word.count > 4 && $0.hasPrefix(word)) } }.count
                // Every word said, or for a long name all but one, with its kind (the last word) among them.
                guard hits == words.count || (words.count >= 3 && hits == words.count - 1 && have.contains(words.last!)) else { continue }
                var score = Double(hits) / Double(words.count)
                // A menu line is short: the closer it is to just the name, the better; prose hardly counts.
                score += Double(hits) / Double(have.count)
                if have.count > 40 { score -= 1 }
                if price(line) || (i + 1 < page.lines.count && price(page.lines[i + 1])) || (i + 2 < page.lines.count && price(page.lines[i + 2])) { score += 0.3 }
                // The description follows; a navigation link has other links after it.
                if i + 1 < page.lines.count, FoodSearch.tokens(page.lines[i + 1]).count >= 4 { score += 0.3 }
                if score > best?.score ?? 0 { best = (score, page, i) }
            }
        }
        guard let best, best.score > 0.6 else { return nil }
        let lines = best.page.lines
        let line = lines[best.line]
        var text = line
        for next in lines[(best.line + 1)...].prefix(3) where text.count < 300 { text += "\n" + next }
        // "Roast chicken, bread salad, currants 32" is a name and a description on one line.
        let name = FoodSearch.tokens(line).count <= 7 ? line : said
        return (tidy(name), String(text.prefix(500)), best.page.url)
    }

    private static let drinks: Set<String> = ["latte", "coffee", "tea", "mocha", "martini", "margarita", "cocktail", "beer", "ale", "wine",
                                              "soda", "lemonade", "smoothie", "shake", "milkshake"]

    /// "Carbonara ......... $24" → "Carbonara"
    static func tidy(_ name: String) -> String {
        var s = name.replacingOccurrences(of: #"[\s.…·•|\-–—:*]*\$?\s?\d+([.,]\d{1,2})?\s*$"#, with: "", options: .regularExpression)
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " .…·•|-–—:*®™,"))
        if s.count > 3, s == s.uppercased() { s = s.capitalized }
        return s.isEmpty ? name : s
    }

    private static func price(_ line: String) -> Bool {
        line.range(of: #"\$\s?\d|\d+\.\d\d\b"#, options: .regularExpression) != nil
    }

    /// The site's picture of the dish, when one is labeled with every word of it.
    static func photo(of name: String, in pages: [Page]) async -> CGImage? {
        let words = Set(FoodSearch.queryWords(name).map(FoodSearch.singular))
        guard !words.isEmpty else { return nil }
        let match = pages.flatMap(\.images).first { picture in
            words.isSubset(of: Set(FoodSearch.tokens(picture.label).map(FoodSearch.singular)))
        }
        guard let match, let (data, _, _) = await load(match.url) else { return nil }
        return image(data, maxSize: 768)
    }

    // MARK: Pages

    static func page(_ url: URL) async -> Page? {
        guard let (data, type, final) = await load(url) else { return nil }
        return await page(data, type: type, url: final)
    }

    static func page(_ data: Data, type: String, url final: URL) async -> Page? {
        if type.contains("pdf") || data.starts(with: Array("%PDF".utf8)) {
            guard let pdf = PDFDocument(data: data) else { return nil }
            let text = pdf.string ?? ""
            if FoodSearch.tokens(text).count > 20 { return Page(url: final, lines: lines(text)) }
            // Scanned: read the picture of the first pages.
            var read: [String] = []
            for i in 0..<min(pdf.pageCount, 3) {
                if let page = pdf.page(at: i)?.pageRef, let picture = render(page) { read += await words(in: picture) }
            }
            return Page(url: final, lines: read)
        }
        if type.hasPrefix("image/") {
            guard let picture = image(data, maxSize: 2400) else { return nil }
            return Page(url: final, lines: await words(in: picture))
        }
        let html = String(decoding: data, as: UTF8.self)
        var page = parse(html, url: final)
        // A menu that's only a picture.
        if final.path.lowercased().contains("menu"), page.lines.count < 60 {
            for picture in page.images.filter({ $0.label.lowercased().contains("menu") }).prefix(2) {
                if let (data, _, _) = await load(picture.url), let image = image(data, maxSize: 2400) {
                    page.lines += await words(in: image)
                }
            }
        }
        return page
    }

    /// The page's text line by line, its links to menus, and its pictures.
    static func parse(_ html: String, url: URL) -> Page {
        var links: [URL] = []
        for match in groups(#"(?is)<a\b[^>]*?href\s*=\s*["']([^"']+)["'][^>]*>(.*?)</a>"#, in: html) {
            let label = strip(match[1]).lowercased(), href = decode(match[0])
            let path = href.lowercased()
            guard isMenu(label) || isMenu(path) || path.contains(".pdf"), !path.hasPrefix("mailto:"), !path.hasPrefix("tel:"),
                  !path.hasPrefix("javascript:"), let link = secure(URL(string: href, relativeTo: url)),
                  !links.contains(link) else { continue }
            links.append(link)
        }
        // The nutrition guide first: it has the real numbers. Then food before drinks, private events and catering.
        links = links.filter(isNutrition) + links.filter { !isNutrition($0) && !isSideMenu($0) }
            + links.filter { !isNutrition($0) && isSideMenu($0) }

        var images: [Picture] = []
        for tag in groups(#"(?is)(<img\b[^>]*>)"#, in: html).map({ $0[0] }) {
            let source = attribute("data-src", in: tag) ?? attribute("src", in: tag)
            guard let source, let link = secure(URL(string: source, relativeTo: url)) else { continue }
            let file = (link.deletingPathExtension().lastPathComponent.removingPercentEncoding ?? "")
                .replacingOccurrences(of: #"[-_+]"#, with: " ", options: .regularExpression)
            images.append(Picture(url: link, label: (attribute("alt", in: tag) ?? "") + " " + file))
        }

        // Menus kept for search engines list each dish with its description.
        var structured: [String] = []
        for json in groups(#"(?is)<script[^>]*application/ld\+json[^>]*>(.*?)</script>"#, in: html).map({ $0[0] }) {
            if let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) {
                collect(object, page: url, lines: &structured, images: &images)
            }
        }
        return Page(url: url, lines: structured + text(html), links: links, images: images)
    }

    static func text(_ html: String) -> [String] {
        var s = html.replacingOccurrences(of: #"(?is)<!--.*?-->|<(script|style|noscript|svg|head|template)\b.*?</\1\s*>"#, with: " ",
                                          options: .regularExpression)
        // Line breaks in the source mean nothing; tags that start a new block do.
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?i)</?(p|div|li|ul|ol|h[1-6]|br|tr|td|th|table|section|article|header|footer|nav|a|button|dt|dd|dl|option)\b[^>]*>"#,
                                   with: "\n", options: .regularExpression)
        return lines(decode(s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)))
    }

    private static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(4000).map { $0 }
    }

    private static func collect(_ object: Any, page: URL, lines: inout [String], images: inout [Picture]) {
        if let list = object as? [Any] { list.forEach { collect($0, page: page, lines: &lines, images: &images) } }
        guard let item = object as? [String: Any] else { return }
        let type = (item["@type"] as? String) ?? (item["@type"] as? [String])?.first
        if type == "MenuItem", let name = item["name"] as? String {
            lines.append(strip(name))
            if let about = item["description"] as? String, !about.isEmpty { lines.append(strip(about)) }
            let source = (item["image"] as? String) ?? (item["image"] as? [String])?.first
            if let link = source.flatMap({ secure(URL(string: $0, relativeTo: page)) }) { images.append(Picture(url: link, label: name)) }
        }
        for value in item.values where value is [Any] || value is [String: Any] {
            collect(value, page: page, lines: &lines, images: &images)
        }
    }

    private static func isMenu(_ text: String) -> Bool {
        ["menu", "dinner", "lunch", "brunch", "breakfast", "our-food", "our food", "nutrition"].contains { text.contains($0) }
    }

    static func isNutrition(_ url: URL) -> Bool { url.absoluteString.lowercased().contains("nutrition") }

    private static func isSideMenu(_ url: URL) -> Bool {
        let path = url.absoluteString.lowercased()
        return ["cocktail", "drink", "wine", "beer", "cater", "event", "private", "holiday", "gift", "allerg"].contains { path.contains($0) }
    }

    /// An https address without its #fragment, or nil for anything else.
    static func secure(_ url: URL?) -> URL? {
        guard let url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
              parts.scheme == "https" || parts.scheme == "http", parts.host != nil else { return nil }
        parts.scheme = "https"
        parts.fragment = nil
        return parts.url
    }

    private static func groups(_ pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            (1..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
        }
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        groups("(?is)\\s\(name)\\s*=\\s*[\"']([^\"']*)[\"']", in: tag).first.map { decode($0[0]) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func strip(_ html: String) -> String {
        decode(html.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression))
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    private static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var s = text
        for (name, value) in ["nbsp": " ", "quot": "\"", "apos": "'", "lt": "<", "gt": ">", "eacute": "é", "egrave": "è", "ntilde": "ñ",
                              "ccedil": "ç", "ouml": "ö", "uuml": "ü", "rsquo": "’", "lsquo": "‘", "ldquo": "“", "rdquo": "”",
                              "ndash": "–", "mdash": "—", "hellip": "…", "reg": "®", "trade": "™"] {
            s = s.replacingOccurrences(of: "&\(name);", with: value)
        }
        for match in Set(groups(#"&#(x?[0-9a-fA-F]+);"#, in: s).map { $0[0] }) {
            let code = match.hasPrefix("x") ? UInt32(match.dropFirst(), radix: 16) : UInt32(match)
            if let scalar = code.flatMap(Unicode.Scalar.init) { s = s.replacingOccurrences(of: "&#\(match);", with: String(scalar)) }
        }
        return s.replacingOccurrences(of: "&amp;", with: "&")
    }

    // MARK: Loading

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 10
        config.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (compatible; Tally/1.0)"]
        return URLSession(configuration: config)
    }()

    private static func load(_ url: URL) async -> (data: Data, type: String, url: URL)? {
        guard let url = secure(url) else { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count < 15_000_000 else {
                log.info("\(url.host() ?? "", privacy: .public) answered \((response as? HTTPURLResponse)?.statusCode ?? 0)")
                return nil
            }
            return (data, http.mimeType ?? "", http.url ?? url)
        } catch {
            log.info("Couldn't load \(url.host() ?? "", privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: Pictures

    private static func image(_ data: Data, maxSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSize,
        ] as CFDictionary)
    }

    private static func render(_ page: CGPDFPage) -> CGImage? {
        let box = page.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let scale = min(3, 2400 / max(box.width, box.height))
        guard let context = CGContext(data: nil, width: Int(box.width * scale), height: Int(box.height * scale), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.drawPDFPage(page)
        return context.makeImage()
    }

    /// The text in a picture of a menu.
    private static func words(in image: CGImage) async -> [String] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        let found = (try? await request.perform(on: image)) ?? []
        return found.compactMap { $0.topCandidates(1).first?.string }
    }
}

/// Opens a site the way Safari does, for menus built with JavaScript and sites that only answer a browser. Nothing is
/// shown or kept.
@MainActor
final class RenderedPage {
    private let web: WKWebView

    private init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 402, height: 874), configuration: config)
    }

    static func read(_ url: URL) async -> RestaurantMenu.Page? {
        let one = RenderedPage()
        defer { one.web.stopLoading() }
        return await one.open(url)
    }

    /// The front page, then its nutrition guide and menus.
    static func site(_ url: URL) async -> [RestaurantMenu.Page] {
        let one = RenderedPage()
        defer { one.web.stopLoading() }
        guard let front = await one.open(url) else { return [] }
        var pages = [front]
        let links = front.links.filter { $0 != front.url }.prefix(4)
        // Files first, while the front page is still open to ask for them.
        for link in links where link.pathExtension.lowercased() == "pdf" {
            var page = await one.file(link)
            if page == nil { page = await RestaurantMenu.page(link) }
            if let page { pages.append(page) }
        }
        if pages.contains(where: { !NutritionTable.rows(in: $0.lines).isEmpty }) { return pages }
        for link in links.filter({ $0.pathExtension.lowercased() != "pdf" }).prefix(2) {
            guard !Task.isCancelled else { break }
            if let page = await one.open(link) { pages.append(page) }
        }
        return pages
    }

    private func open(_ url: URL) async -> RestaurantMenu.Page? {
        guard url.scheme == "https" else { return nil }
        web.load(URLRequest(url: url, timeoutInterval: 8))
        var last = 0, still = 0
        // Until the text and links stop growing, at most 8 seconds.
        for _ in 0..<16 {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return nil }
            // The nutrition guide is all it needs.
            let hasGuide = (try? await web.evaluateJavaScript(
                "[...document.links].some(a => /nutrition[^?#]*\\.pdf/i.test(a.href))")) as? Bool ?? false
            if hasGuide { break }
            let size = (try? await web.evaluateJavaScript(
                "document.body ? document.body.innerText.length + document.links.length * 50 : 0")) as? Int ?? 0
            still = size > 600 && size == last ? still + 1 : 0
            if still == 2 { break }
            last = size
        }
        let html = (try? await web.evaluateJavaScript("document.documentElement.outerHTML")) as? String ?? ""
        guard !html.isEmpty else { return nil }
        var page = RestaurantMenu.parse(html, url: web.url ?? url)
        page.rendered = true
        return page
    }

    /// A file on the same site, asked for by the open page.
    private func file(_ url: URL) async -> RestaurantMenu.Page? {
        guard url.host() == web.url?.host() else { return nil }
        let script = """
            const r = await fetch(url);
            if (!r.ok) return null;
            const b = await r.blob();
            if (b.size > 15000000) return null;
            return await new Promise(done => { const f = new FileReader(); f.onload = () => done(f.result); f.readAsDataURL(b); });
            """
        let answer = try? await web.callAsyncJavaScript(script, arguments: ["url": url.absoluteString], contentWorld: .page)
        guard let text = answer as? String, let comma = text.firstIndex(of: ","),
              let data = Data(base64Encoded: String(text[text.index(after: comma)...])) else { return nil }
        return await RestaurantMenu.page(data, type: String(text[..<comma]), url: url)
    }
}
