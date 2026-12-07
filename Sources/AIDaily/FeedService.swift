import Foundation

struct FeedService: Sendable {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
            "Accept": "application/rss+xml, application/atom+xml, application/xml, text/xml, application/json, */*"
        ]
        self.session = URLSession(configuration: config)
    }

    func fetchSource(_ source: FeedSource) async -> Result<[AIArticle], Error> {
        guard let url = URL(string: source.url) else {
            return .failure(URLError(.badURL))
        }

        do {
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return .failure(URLError(.badServerResponse))
            }

            switch source.kind {
            case .hackerNewsAPI:
                let articles = try parseHackerNews(data: data, source: source)
                return .success(articles)
            case .rss:
                let parser = RSSAtomParser(source: source)
                let articles = parser.parse(data: data)
                return .success(articles)
            case .stayingAhead:
                let articles = StayingAheadParser.parse(data: data, source: source)
                return .success(articles)
            }
        } catch {
            return .failure(error)
        }
    }

    private func parseHackerNews(data: Data, source: FeedSource) throws -> [AIArticle] {
        struct HNResponse: Decodable {
            struct Hit: Decodable {
                let objectID: String
                let title: String?
                let url: String?
                let story_text: String?
                let author: String?
                let points: Int?
                let created_at: String?
            }
            let hits: [Hit]
        }

        let decoded = try JSONDecoder().decode(HNResponse.self, from: data)
        return decoded.hits.compactMap { hit in
            guard let title = hit.title?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty else {
                return nil
            }
            let link = hit.url ?? "https://news.ycombinator.com/item?id=\(hit.objectID)"
            let domain = URL(string: link)?.host?.replacingOccurrences(of: "www.", with: "") ?? "news.ycombinator.com"
            let displaySource = domain == "news.ycombinator.com" ? "Hacker News" : "HN • \(domain)"
            let date = DateParser.parse(hit.created_at) ?? Date()
            let rawSummary = hit.story_text ?? "Top AI discussion on \(domain) (\(hit.points ?? 0) points on Hacker News)."
            let summary = TextCleaner.cleanHTML(rawSummary)
            let score = RelevanceScorer.score(
                title: title,
                summary: summary,
                sourceWeight: source.priorityWeight,
                points: hit.points
            )

            return AIArticle(
                id: "hn-\(hit.objectID)",
                title: title,
                url: link,
                sourceName: displaySource,
                sourceID: source.id,
                category: source.category,
                summary: summary,
                publishedAt: date,
                author: hit.author,
                isRead: false,
                isBookmarked: false,
                points: hit.points,
                relevanceScore: score
            )
        }
    }
}

private final class RSSAtomParser: NSObject, XMLParserDelegate {
    private let source: FeedSource
    private var articles: [AIArticle] = []

    private var currentElement = ""
    private var inItem = false
    private var isAtom = false

    private var title = ""
    private var link = ""
    private var summary = ""
    private var pubDate = ""
    private var author = ""
    private var guid = ""

    init(source: FeedSource) {
        self.source = source
    }

    func parse(data: Data) -> [AIArticle] {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return articles
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = elementName.lowercased()
        currentElement = name

        if name == "feed" {
            isAtom = true
        } else if name == "item" || name == "entry" {
            inItem = true
            title = ""
            link = ""
            summary = ""
            pubDate = ""
            author = ""
            guid = ""
        } else if inItem && name == "link" {
            if let href = attributeDict["href"], !href.isEmpty {
                let rel = attributeDict["rel"] ?? "alternate"
                if rel == "alternate" || link.isEmpty {
                    link = href
                }
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        appendText(string)
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let str = String(data: CDATABlock, encoding: .utf8) {
            appendText(str)
        }
    }

    private func appendText(_ string: String) {
        guard inItem else { return }
        switch currentElement {
        case "title":
            title += string
        case "link":
            if !isAtom || link.isEmpty {
                link += string
            }
        case "description", "summary", "content", "content:encoded", "media:description":
            summary += string
        case "pubdate", "published", "updated", "dc:date":
            if pubDate.isEmpty || currentElement == "published" || currentElement == "pubdate" {
                pubDate += string
            }
        case "author", "dc:creator", "name":
            author += string
        case "guid", "id":
            guid += string
        default:
            break
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = elementName.lowercased()
        if (name == "item" || name == "entry") && inItem {
            inItem = false
            let cleanTitle = TextCleaner.cleanHTML(title)
            let cleanLink = link.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanTitle.isEmpty, !cleanLink.isEmpty else { return }

            let rawID = guid.trimmingCharacters(in: .whitespacesAndNewlines)
            let articleID = "\(source.id)-\(rawID.isEmpty ? cleanLink : rawID)"
            let cleanSummary = TextCleaner.cleanHTML(summary)
            let date = DateParser.parse(pubDate.trimmingCharacters(in: .whitespacesAndNewlines)) ?? Date()
            let cleanAuthor = author.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalSummary = cleanSummary.isEmpty ? "Open source link to read the full update." : cleanSummary
            let score = RelevanceScorer.score(
                title: cleanTitle,
                summary: finalSummary,
                sourceWeight: source.priorityWeight,
                points: nil
            )

            articles.append(
                AIArticle(
                    id: articleID,
                    title: cleanTitle,
                    url: cleanLink,
                    sourceName: source.name,
                    sourceID: source.id,
                    category: source.category,
                    summary: finalSummary,
                    publishedAt: date,
                    author: cleanAuthor.isEmpty ? nil : cleanAuthor,
                    isRead: false,
                    isBookmarked: false,
                    points: nil,
                    relevanceScore: score
                )
            )
        }
    }
}

enum DateParser {
    private static let rfcFormats = [
        "EEE, dd MMM yyyy HH:mm:ss Z",
        "EEE, dd MMM yyyy HH:mm:ss zzz",
        "dd MMM yyyy HH:mm:ss Z",
        "yyyy-MM-dd'T'HH:mm:ssZ",
        "yyyy-MM-dd HH:mm:ss Z",
        "yyyy-MM-dd"
    ]

    static func parse(_ string: String?) -> Date? {
        guard let str = string?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty else {
            return nil
        }
        let isoWithFractional = ISO8601DateFormatter()
        isoWithFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = isoWithFractional.date(from: str) { return d }

        let isoStandard = ISO8601DateFormatter()
        isoStandard.formatOptions = [.withInternetDateTime]
        if let d = isoStandard.date(from: str) { return d }

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        for format in rfcFormats {
            df.dateFormat = format
            if let d = df.date(from: str) {
                return d
            }
        }
        return nil
    }
}

enum TextCleaner {
    static func cleanHTML(_ raw: String) -> String {
        var text = raw
        // Replace block/break tags with spaces before stripping
        text = text.replacingOccurrences(of: "<br[^>]*>", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "</p>", with: " ", options: .caseInsensitive)
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)

        let entities: [String: String] = [
            "&amp;": "&",
            "&lt;": "<",
            "&gt;": ">",
            "&quot;": "\"",
            "&#39;": "'",
            "&apos;": "'",
            "&nbsp;": " ",
            "&#x27;": "'",
            "&#x2F;": "/",
            "&mdash;": "—",
            "&ndash;": "–",
            "&rsquo;": "’",
            "&lsquo;": "‘",
            "&rdquo;": "”",
            "&ldquo;": "“"
        ]
        for (entity, replacement) in entities {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }

        // Collapse whitespace
        let components = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        let collapsed = components.joined(separator: " ")
        if collapsed.count > 600 {
            let idx = collapsed.index(collapsed.startIndex, offsetBy: 597)
            return String(collapsed[..<idx]) + "..."
        }
        return collapsed
    }
}

enum RelevanceScorer {
    private static let frontierLabs = [
        "openai", "anthropic", "claude", "chatgpt", "gpt-", "o1", "o3", "o4",
        "google", "deepmind", "gemini", "meta", "llama", "mistral", "deepseek",
        "qwen", "xai", "grok", "hugging face", "huggingface", "nvidia", "cohere"
    ]

    private static let engineeringSignals = [
        "release", "launch", "announcing", "introducing", "open source", "open-source",
        "open-weight", "weights", "model", "frontier", "breakthrough", "benchmark",
        "reasoning", "agent", "agents", "coding", "api", "sdk", "mcp", "tool use",
        "multimodal", "inference", "fine-tuning", "rag", "evals", "context window"
    ]

    static func score(title: String, summary: String, sourceWeight: Int, points: Int?) -> Int {
        var total = sourceWeight
        let titleLower = title.lowercased()
        let combined = (title + " " + summary).lowercased()

        for kw in frontierLabs where combined.contains(kw) {
            total += titleLower.contains(kw) ? 20 : 8
        }

        for kw in engineeringSignals where combined.contains(kw) {
            total += titleLower.contains(kw) ? 14 : 5
        }

        if let pts = points {
            total += min(pts / 8, 45)
        }

        return total
    }
}

enum StayingAheadParser {
    private struct PayloadResponse: Decodable {
        struct Doc: Decodable {
            let id: Int
            let title: String?
            let slug: String?
            let publishedDate: String?
            let createdAt: String?
            let excerpt: String?
            let body: String?
        }
        let docs: [Doc]
    }

    static func parse(data: Data, source: FeedSource) -> [AIArticle] {
        guard let decoded = try? JSONDecoder().decode(PayloadResponse.self, from: data) else {
            return []
        }

        var articles: [AIArticle] = []
        var seenURLs: Set<String> = []

        for doc in decoded.docs {
            let publishedAt = DateParser.parse(doc.publishedDate ?? doc.createdAt) ?? Date()
            let dispatchURL = doc.slug.map { "https://www.stayingahead.com/daily-ai-updates/\($0)" }
                ?? "https://www.stayingahead.com/daily-ai-updates"

            if let body = doc.body, !body.isEmpty {
                let extracted = extractStories(from: body, publishedAt: publishedAt, source: source, seenURLs: &seenURLs)
                if !extracted.isEmpty {
                    articles.append(contentsOf: extracted)
                    continue
                }
            }

            // Fallback to the dispatch card itself if no individual story links were found
            if let title = doc.title?.trimmingCharacters(in: .whitespacesAndNewlines),
               !title.isEmpty,
               !seenURLs.contains(dispatchURL) {
                seenURLs.insert(dispatchURL)
                let summary = TextCleaner.cleanHTML(doc.excerpt ?? doc.body ?? "Daily AI update from Staying Ahead.")
                articles.append(
                    AIArticle(
                        id: "sa-doc-\(doc.id)",
                        title: title,
                        url: dispatchURL,
                        sourceName: source.name,
                        sourceID: source.id,
                        category: source.category,
                        summary: summary,
                        publishedAt: publishedAt,
                        author: "Vaibhav Sisinty",
                        isRead: false,
                        isBookmarked: false,
                        points: nil,
                        relevanceScore: RelevanceScorer.score(
                            title: title,
                            summary: summary,
                            sourceWeight: source.priorityWeight,
                            points: nil
                        )
                    )
                )
            }
        }

        return articles
    }

    private static func extractStories(
        from bodyHTML: String,
        publishedAt: Date,
        source: FeedSource,
        seenURLs: inout Set<String>
    ) -> [AIArticle] {
        // Strip <style> blocks first so CSS doesn't leak into summaries
        let cleanedHTML = bodyHTML.replacingOccurrences(
            of: #"<style[\s\S]*?</style>"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )

        let linkPattern = #"<a\b[^>]*href=["'](https?://[^"']+)["'][^>]*>([\s\S]*?)</a>"#
        guard let regex = try? NSRegularExpression(pattern: linkPattern, options: [.caseInsensitive]) else {
            return []
        }

        let nsHTML = cleanedHTML as NSString
        let matches = regex.matches(in: cleanedHTML, range: NSRange(location: 0, length: nsHTML.length))
        var stories: [AIArticle] = []

        for (idx, match) in matches.enumerated() where match.numberOfRanges >= 3 {
            let href = nsHTML.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            let rawTitle = TextCleaner.cleanHTML(nsHTML.substring(with: match.range(at: 2)))

            // Skip tiny utility/unsubscribe/social links
            if rawTitle.count < 16 { continue }
            if href.contains("stayingahead.com") && rawTitle.lowercased().contains("unsubscribe") { continue }
            if seenURLs.contains(href) { continue }
            seenURLs.insert(href)

            // Grab text immediately following this link up to the next link (or 900 chars) as summary
            let afterStart = match.range.location + match.range.length
            let nextLinkStart = (idx + 1 < matches.count) ? matches[idx + 1].range.location : nsHTML.length
            let sliceLength = max(0, min(900, nextLinkStart - afterStart))
            let followingHTML = sliceLength > 0
                ? nsHTML.substring(with: NSRange(location: afterStart, length: sliceLength))
                : ""
            let followingText = TextCleaner.cleanHTML(followingHTML)
            let summary = followingText.count >= 20
                ? followingText
                : "Featured in Vaibhav Sisinty's Staying Ahead Daily AI Updates."

            let domain = URL(string: href)?.host?.replacingOccurrences(of: "www.", with: "") ?? "stayingahead.com"
            stories.append(
                AIArticle(
                    id: "sa-\(href.hashValue)",
                    title: rawTitle,
                    url: href,
                    sourceName: "Staying Ahead • \(domain)",
                    sourceID: source.id,
                    category: source.category,
                    summary: summary,
                    publishedAt: publishedAt,
                    author: "Vaibhav Sisinty",
                    isRead: false,
                    isBookmarked: false,
                    points: nil,
                    relevanceScore: RelevanceScorer.score(
                        title: rawTitle,
                        summary: summary,
                        sourceWeight: source.priorityWeight,
                        points: nil
                    )
                )
            )
        }

        return stories
    }
}
