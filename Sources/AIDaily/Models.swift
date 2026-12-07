import Foundation
import SwiftUI

enum AICategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case frontierLabs = "Frontier Labs"
    case openSource = "Open Source"
    case engineeringAndTools = "AI Engineering"
    case industryAndDeals = "Industry & Enterprise"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .frontierLabs: return "sparkles"
        case .openSource: return "chevron.left.forwardslash.chevron.right"
        case .engineeringAndTools: return "wrench.and.screwdriver"
        case .industryAndDeals: return "building.2"
        }
    }

    var badgeColor: Color {
        switch self {
        case .frontierLabs: return .purple
        case .openSource: return .green
        case .engineeringAndTools: return .blue
        case .industryAndDeals: return .orange
        }
    }
}

enum SourceKind: String, Codable, Sendable {
    case rss
    case hackerNewsAPI
    case stayingAhead
}

struct FeedSource: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var url: String
    var kind: SourceKind
    var category: AICategory
    var priorityWeight: Int
    var isEnabled: Bool
    var isCustom: Bool

    static let defaults: [FeedSource] = [
        FeedSource(
            id: "stayingahead-daily",
            name: "Staying Ahead (Vaibhav)",
            url: "https://payloadcms.stayingahead.ai/api/dispatches?limit=15&sort=-publishedDate",
            kind: .stayingAhead,
            category: .engineeringAndTools,
            priorityWeight: 58,
            isEnabled: true,
            isCustom: false
        ),
        FeedSource(
            id: "vaibhav-sisinty-yt",
            name: "Vaibhav Sisinty",
            url: "https://www.youtube.com/feeds/videos.xml?channel_id=UClXAalunTPaX1YV185DWUeg",
            kind: .rss,
            category: .engineeringAndTools,
            priorityWeight: 55,
            isEnabled: true,
            isCustom: false
        ),
        FeedSource(
            id: "openai-news",
            name: "OpenAI",
            url: "https://openai.com/news/rss.xml",
            kind: .rss,
            category: .frontierLabs,
            priorityWeight: 50,
            isEnabled: true,
            isCustom: false
        ),
        FeedSource(
            id: "deepmind-blog",
            name: "Google DeepMind",
            url: "https://deepmind.google/blog/rss.xml",
            kind: .rss,
            category: .frontierLabs,
            priorityWeight: 48,
            isEnabled: true,
            isCustom: false
        ),
        FeedSource(
            id: "google-ai-blog",
            name: "Google AI Blog",
            url: "https://blog.google/technology/ai/rss/",
            kind: .rss,
            category: .frontierLabs,
            priorityWeight: 45,
            isEnabled: true,
            isCustom: false
        ),
        FeedSource(
            id: "huggingface-blog",
            name: "Hugging Face",
            url: "https://huggingface.co/blog/feed.xml",
            kind: .rss,
            category: .openSource,
            priorityWeight: 44,
            isEnabled: true,
            isCustom: false
        ),
        FeedSource(
            id: "simon-willison",
            name: "Simon Willison",
            url: "https://simonwillison.net/atom/everything/",
            kind: .rss,
            category: .engineeringAndTools,
            priorityWeight: 42,
            isEnabled: true,
            isCustom: false
        ),
        FeedSource(
            id: "techcrunch-ai",
            name: "TechCrunch AI",
            url: "https://techcrunch.com/category/artificial-intelligence/feed/",
            kind: .rss,
            category: .industryAndDeals,
            priorityWeight: 32,
            isEnabled: true,
            isCustom: false
        ),
        FeedSource(
            id: "theverge-ai",
            name: "The Verge AI",
            url: "https://www.theverge.com/rss/ai-artificial-intelligence/index.xml",
            kind: .rss,
            category: .industryAndDeals,
            priorityWeight: 30,
            isEnabled: true,
            isCustom: false
        ),
        FeedSource(
            id: "venturebeat-ai",
            name: "VentureBeat AI",
            url: "https://venturebeat.com/category/ai/feed/",
            kind: .rss,
            category: .industryAndDeals,
            priorityWeight: 32,
            isEnabled: true,
            isCustom: false
        ),
        FeedSource(
            id: "mit-tech-review-ai",
            name: "MIT Tech Review",
            url: "https://www.technologyreview.com/topic/artificial-intelligence/feed",
            kind: .rss,
            category: .industryAndDeals,
            priorityWeight: 36,
            isEnabled: true,
            isCustom: false
        ),
        FeedSource(
            id: "arstechnica-ai",
            name: "Ars Technica AI",
            url: "https://feeds.arstechnica.com/arstechnica/technology-lab",
            kind: .rss,
            category: .engineeringAndTools,
            priorityWeight: 34,
            isEnabled: true,
            isCustom: false
        ),
        FeedSource(
            id: "hn-ai-top",
            name: "Hacker News AI",
            url: "https://hn.algolia.com/api/v1/search_by_date?query=OpenAI%20OR%20Anthropic%20OR%20Claude%20OR%20Gemini%20OR%20Llama%20OR%20LLM%20OR%20Mistral%20OR%20DeepSeek%20OR%20AI&tags=story&numericFilters=points%3E=25&hitsPerPage=40",
            kind: .hackerNewsAPI,
            category: .engineeringAndTools,
            priorityWeight: 28,
            isEnabled: true,
            isCustom: false
        )
    ]
}

struct AIArticle: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let url: String
    let sourceName: String
    let sourceID: String
    let category: AICategory
    let summary: String
    let publishedAt: Date
    let author: String?
    var isRead: Bool
    var isBookmarked: Bool
    let points: Int?
    var relevanceScore: Int

    var dayKey: String {
        DayKeyFormatter.string(from: publishedAt)
    }

    var isToday: Bool {
        Calendar.current.isDateInToday(publishedAt)
    }

    var relativeTimeString: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: publishedAt, relativeTo: Date())
    }
}

enum DayKeyFormatter {
    static func string(from date: Date) -> String {
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 2026
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    static func date(from key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var comps = DateComponents()
        comps.year = parts[0]
        comps.month = parts[1]
        comps.day = parts[2]
        return Calendar.current.date(from: comps)
    }

    static func displayLabel(for key: String) -> String {
        guard let date = date(from: key) else { return key }
        if Calendar.current.isDateInToday(date) {
            return "Today (\(date.formatted(.dateTime.month(.abbreviated).day())))"
        }
        if Calendar.current.isDateInYesterday(date) {
            return "Yesterday (\(date.formatted(.dateTime.month(.abbreviated).day())))"
        }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}

enum SidebarSelection: Hashable, Identifiable {
    case day(String)
    case saved

    var id: String {
        switch self {
        case .day(let key): return "day-\(key)"
        case .saved: return "saved"
        }
    }

    var title: String {
        switch self {
        case .day(let key): return DayKeyFormatter.displayLabel(for: key)
        case .saved: return "Saved Updates"
        }
    }
}

enum RefreshInterval: String, Codable, CaseIterable, Identifiable, Sendable {
    case hourly = "Every Hour"
    case fourHours = "Every 4 Hours"
    case twelveHours = "Every 12 Hours"
    case daily = "Once a Day"

    var id: String { rawValue }

    var seconds: TimeInterval {
        switch self {
        case .hourly: return 3600
        case .fourHours: return 4 * 3600
        case .twelveHours: return 12 * 3600
        case .daily: return 24 * 3600
        }
    }
}
