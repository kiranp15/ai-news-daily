import Foundation
import SwiftUI
import UserNotifications

@MainActor
final class NewsStore: ObservableObject {
    @Published var dailyTop20: [String: [AIArticle]] = [:]
    @Published var sources: [FeedSource] = FeedSource.defaults
    @Published var isRefreshing = false
    @Published var lastRefreshed: Date?
    @Published var statusMessage: String?
    @Published var refreshInterval: RefreshInterval = .hourly {
        didSet {
            UserDefaults.standard.set(refreshInterval.rawValue, forKey: "refreshInterval")
            scheduleAutoRefresh()
        }
    }
    @Published var notificationsEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(notificationsEnabled, forKey: "notificationsEnabled")
            if notificationsEnabled {
                requestNotificationPermission()
            }
        }
    }
    @Published var cloudURL: String = "" {
        didSet {
            UserDefaults.standard.set(cloudURL, forKey: "cloudURL")
        }
    }

    private var allRawArticlesByID: [String: AIArticle] = [:]
    private let feedService = FeedService()
    private var refreshTask: Task<Void, Never>?

    private var appSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("AIDaily", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var archiveURL: URL {
        appSupportDirectory.appendingPathComponent("daily_archive_v2.json")
    }

    private var sourcesURL: URL {
        appSupportDirectory.appendingPathComponent("sources_v2.json")
    }

    init() {
        loadSettings()
        loadCachedData()
        scheduleAutoRefresh()
    }

    var todayKey: String {
        DayKeyFormatter.string(from: Date())
    }

    var availableDayKeys: [String] {
        var keys = Set(dailyTop20.keys)
        keys.insert(todayKey)
        return keys.sorted(by: >)
    }

    var todayArticles: [AIArticle] {
        dailyTop20[todayKey] ?? []
    }

    var unreadTodayCount: Int {
        todayArticles.filter { !$0.isRead }.count
    }

    var bookmarkedArticles: [AIArticle] {
        allRawArticlesByID.values
            .filter { $0.isBookmarked }
            .sorted { $0.publishedAt > $1.publishedAt }
    }

    func articles(for selection: SidebarSelection, searchText: String) -> [AIArticle] {
        let base: [AIArticle]
        switch selection {
        case .day(let key):
            base = dailyTop20[key] ?? []
        case .saved:
            base = bookmarkedArticles
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return base }

        return base.filter { article in
            article.title.lowercased().contains(query)
            || article.summary.lowercased().contains(query)
            || article.sourceName.lowercased().contains(query)
        }
    }

    func article(byID id: String?) -> AIArticle? {
        guard let id else { return nil }
        return allRawArticlesByID[id]
    }

    func refreshAll(notifyIfNew: Bool = false) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        statusMessage = "Fetching Top 20 AI updates..."

        let enabledSources = sources.filter { $0.isEnabled }
        var fetched: [AIArticle] = []
        var failedCount = 0

        await withTaskGroup(of: Result<[AIArticle], Error>.self) { group in
            for source in enabledSources {
                group.addTask { [feedService] in
                    await feedService.fetchSource(source)
                }
            }
            for await result in group {
                switch result {
                case .success(let items):
                    fetched.append(contentsOf: items)
                case .failure:
                    failedCount += 1
                }
            }
        }

        var newlyAddedCount = 0
        for item in fetched {
            if let existing = allRawArticlesByID[item.id] {
                let updated = AIArticle(
                    id: item.id,
                    title: item.title,
                    url: item.url,
                    sourceName: item.sourceName,
                    sourceID: item.sourceID,
                    category: item.category,
                    summary: item.summary,
                    publishedAt: item.publishedAt,
                    author: item.author,
                    isRead: existing.isRead,
                    isBookmarked: existing.isBookmarked,
                    points: item.points,
                    relevanceScore: item.relevanceScore
                )
                allRawArticlesByID[item.id] = updated
            } else {
                allRawArticlesByID[item.id] = item
                if item.isToday {
                    newlyAddedCount += 1
                }
            }
        }

        // Prune unbookmarked articles older than 45 days
        let cutoff = Date().addingTimeInterval(-45 * 24 * 3600)
        allRawArticlesByID = allRawArticlesByID.filter { _, article in
            article.isBookmarked || article.publishedAt >= cutoff
        }

        rebuildDailyTop20()

        lastRefreshed = Date()
        UserDefaults.standard.set(lastRefreshed, forKey: "lastRefreshed")
        isRefreshing = false

        if failedCount > 0 {
            statusMessage = "Updated (\(failedCount) source\(failedCount == 1 ? "" : "s") unreachable)"
        } else if newlyAddedCount > 0 {
            statusMessage = "\(newlyAddedCount) new update\(newlyAddedCount == 1 ? "" : "s") today"
        } else {
            statusMessage = "Top 20 up to date"
        }

        saveCachedData()

        if notifyIfNew && newlyAddedCount > 0 && notificationsEnabled {
            sendNewUpdatesNotification(count: newlyAddedCount)
        }
    }

    private func rebuildDailyTop20() {
        let grouped = Dictionary(grouping: allRawArticlesByID.values) { $0.dayKey }
        var result: [String: [AIArticle]] = [:]

        for (dayKey, dayArticles) in grouped {
            let sorted = dayArticles.sorted { lhs, rhs in
                if lhs.relevanceScore != rhs.relevanceScore {
                    return lhs.relevanceScore > rhs.relevanceScore
                }
                return lhs.publishedAt > rhs.publishedAt
            }

            // Deduplicate near-identical headlines and cap per source for diversity
            var seenNormalized: Set<String> = []
            var countBySource: [String: Int] = [:]
            var top: [AIArticle] = []
            var overflow: [AIArticle] = []

            for article in sorted {
                let norm = normalizeHeadline(article.title)
                if seenNormalized.contains(norm) { continue }
                seenNormalized.insert(norm)

                let currentSourceCount = countBySource[article.sourceID, default: 0]
                if currentSourceCount < 4 {
                    top.append(article)
                    countBySource[article.sourceID] = currentSourceCount + 1
                    if top.count == 20 { break }
                } else {
                    overflow.append(article)
                }
            }

            // Backfill up to 20 only if fewer than 20 diverse stories exist for this day
            if top.count < 20 {
                for article in overflow {
                    top.append(article)
                    if top.count == 20 { break }
                }
            }

            result[dayKey] = top
        }

        dailyTop20 = result
    }

    private func normalizeHeadline(_ title: String) -> String {
        let words = title.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 2 }
        return words.prefix(6).joined(separator: " ")
    }

    func markRead(_ articleID: String, read: Bool = true) {
        guard var article = allRawArticlesByID[articleID] else { return }
        if article.isRead != read {
            article.isRead = read
            allRawArticlesByID[articleID] = article
            rebuildDailyTop20()
            saveCachedData()
        }
    }

    func markAllRead(for selection: SidebarSelection) {
        let targets = articles(for: selection, searchText: "").map { $0.id }
        for id in targets {
            if var article = allRawArticlesByID[id] {
                article.isRead = true
                allRawArticlesByID[id] = article
            }
        }
        rebuildDailyTop20()
        saveCachedData()
    }

    func toggleBookmark(_ articleID: String) {
        guard var article = allRawArticlesByID[articleID] else { return }
        article.isBookmarked.toggle()
        allRawArticlesByID[articleID] = article
        rebuildDailyTop20()
        saveCachedData()
    }

    func toggleSource(_ sourceID: String) {
        guard let idx = sources.firstIndex(where: { $0.id == sourceID }) else { return }
        sources[idx].isEnabled.toggle()
        saveSources()
    }

    func addCustomSource(name: String, url: String, category: AICategory) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedURL.isEmpty else { return }

        let newSource = FeedSource(
            id: "custom-\(UUID().uuidString.prefix(8))",
            name: trimmedName,
            url: trimmedURL,
            kind: .rss,
            category: category,
            priorityWeight: 40,
            isEnabled: true,
            isCustom: true
        )
        sources.append(newSource)
        saveSources()
        Task {
            await refreshAll(notifyIfNew: false)
        }
    }

    func removeCustomSource(_ sourceID: String) {
        sources.removeAll { $0.id == sourceID && $0.isCustom }
        allRawArticlesByID = allRawArticlesByID.filter { $0.value.sourceID != sourceID }
        rebuildDailyTop20()
        saveSources()
        saveCachedData()
    }

    func formattedDailyDigestText(for dayKey: String) -> String {
        let items = dailyTop20[dayKey] ?? []
        let label = DayKeyFormatter.displayLabel(for: dayKey)
        var lines: [String] = [
            "AI Daily — Top \(items.count) Updates for \(label)",
            ""
        ]
        for (idx, item) in items.enumerated() {
            lines.append("\(idx + 1). \(item.title)")
            lines.append("   Source: \(item.sourceName) • \(item.category.rawValue)")
            lines.append("   \(item.url)")
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private func scheduleAutoRefresh() {
        refreshTask?.cancel()
        let intervalSeconds = refreshInterval.seconds
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(intervalSeconds))
                guard !Task.isCancelled else { break }
                await self?.refreshAll(notifyIfNew: true)
            }
        }
    }

    private func loadSettings() {
        if let rawInterval = UserDefaults.standard.string(forKey: "refreshInterval"),
           let parsed = RefreshInterval(rawValue: rawInterval) {
            refreshInterval = parsed
        }
        if UserDefaults.standard.object(forKey: "notificationsEnabled") != nil {
            notificationsEnabled = UserDefaults.standard.bool(forKey: "notificationsEnabled")
        }
        cloudURL = UserDefaults.standard.string(forKey: "cloudURL") ?? ""
        lastRefreshed = UserDefaults.standard.object(forKey: "lastRefreshed") as? Date
    }

    private func loadCachedData() {
        if let data = try? Data(contentsOf: sourcesURL),
           let decoded = try? JSONDecoder().decode([FeedSource].self, from: data),
           !decoded.isEmpty {
            // Merge any newly added default sources and sync updated URLs for built-in sources
            var merged = decoded.filter { $0.id != "vaibhav-staying-ahead" }
            let defaultByID = Dictionary(uniqueKeysWithValues: FeedSource.defaults.map { ($0.id, $0) })
            for i in merged.indices where !merged[i].isCustom {
                if let def = defaultByID[merged[i].id] {
                    merged[i].url = def.url
                    merged[i].kind = def.kind
                }
            }
            let existingIDs = Set(merged.map { $0.id })
            for def in FeedSource.defaults where !existingIDs.contains(def.id) {
                merged.append(def)
            }
            sources = merged
        }

        if let data = try? Data(contentsOf: archiveURL),
           let decoded = try? JSONDecoder().decode([AIArticle].self, from: data) {
            var map: [String: AIArticle] = [:]
            for item in decoded {
                map[item.id] = item
            }
            allRawArticlesByID = map
            rebuildDailyTop20()
        }
    }

    private func saveCachedData() {
        let allItems = Array(allRawArticlesByID.values)
        if let data = try? JSONEncoder().encode(allItems) {
            try? data.write(to: archiveURL, options: .atomic)
        }
    }

    private func saveSources() {
        if let data = try? JSONEncoder().encode(sources) {
            try? data.write(to: sourcesURL, options: .atomic)
        }
    }

    private func requestNotificationPermission() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    private func sendNewUpdatesNotification(count: Int) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = "AI Daily Updates"
        content.body = "\(count) new AI industry \(count == 1 ? "update" : "updates") in today's Top 20."
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "aidaily-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}
