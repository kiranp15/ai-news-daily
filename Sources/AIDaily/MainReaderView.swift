import SwiftUI

@MainActor
private final class ReaderUIState: ObservableObject {
    @Published var selection: SidebarSelection = .day(DayKeyFormatter.string(from: Date()))
    @Published var selectedDate: Date = Date()
    @Published var selectedCategoryFilter: AICategory? = nil
    @Published var selectedArticleID: String?
    @Published var searchText = ""
    @Published var showingIPhoneSheet = false
    @Published var copiedDigest = false
}

struct MainReaderView: View {
    @EnvironmentObject var store: NewsStore
    @EnvironmentObject var companionServer: IPhoneCompanionServer
    @StateObject private var uiState = ReaderUIState()

    private var baseArticles: [AIArticle] {
        store.articles(for: uiState.selection, searchText: uiState.searchText)
    }

    private var visibleArticles: [AIArticle] {
        guard let cat = uiState.selectedCategoryFilter else { return baseArticles }
        return baseArticles.filter { $0.category == cat }
    }

    private var selectedArticle: AIArticle? {
        store.article(byID: uiState.selectedArticleID)
    }

    private var activeDayKey: String {
        switch uiState.selection {
        case .day(let key): return key
        case .saved: return store.todayKey
        }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $uiState.selection) {
                Section("Calendar") {
                    DatePicker(
                        "Jump to Date",
                        selection: $uiState.selectedDate,
                        in: ...Date(),
                        displayedComponents: .date
                    )
                    .datePickerStyle(.compact)
                    .labelsHidden()
                    .padding(.vertical, 2)
                    .onChange(of: uiState.selectedDate) { _, newDate in
                        uiState.selection = .day(DayKeyFormatter.string(from: newDate))
                    }

                    ForEach(store.availableDayKeys, id: \.self) { dayKey in
                        let count = store.dailyTop20[dayKey]?.count ?? 0
                        let unread = (store.dailyTop20[dayKey] ?? []).filter { !$0.isRead }.count
                        HStack(spacing: 8) {
                            Image(systemName: dayKey == store.todayKey ? "sun.max.fill" : "calendar")
                                .foregroundStyle(dayKey == store.todayKey ? .orange : .secondary)
                                .frame(width: 18)

                            Text(DayKeyFormatter.displayLabel(for: dayKey))
                                .fontWeight(dayKey == store.todayKey ? .semibold : .regular)

                            Spacer()

                            if unread > 0 {
                                Text("\(unread)")
                                    .font(.caption2)
                                    .fontWeight(.bold)
                                    .monospacedDigit()
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.16))
                                    .foregroundStyle(Color.accentColor)
                                    .clipShape(Capsule())
                            } else {
                                Text("\(count)")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.vertical, 2)
                        .tag(SidebarSelection.day(dayKey))
                    }
                }

                Section("Library") {
                    HStack(spacing: 8) {
                        Image(systemName: "bookmark.fill")
                            .foregroundStyle(.yellow)
                            .frame(width: 18)
                        Text("Saved")
                        Spacer()
                        if !store.bookmarkedArticles.isEmpty {
                            Text("\(store.bookmarkedArticles.count)")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                    .tag(SidebarSelection.saved)
                }
            }
            .navigationSplitViewColumnWidth(min: 225, ideal: 255, max: 300)
        } content: {
            VStack(spacing: 0) {
                DailyBriefingBanner(
                    title: uiState.selection.title,
                    count: baseArticles.count,
                    unreadCount: baseArticles.filter { !$0.isRead }.count,
                    isToday: activeDayKey == store.todayKey && uiState.selection != .saved,
                    lastRefreshed: store.lastRefreshed
                )

                CategoryFilterBar(selectedCategory: $uiState.selectedCategoryFilter)

                Divider()

                if visibleArticles.isEmpty {
                    ContentUnavailableView {
                        Label(
                            store.isRefreshing ? "Curating Top 20..." : "No Updates Match",
                            systemImage: store.isRefreshing ? "arrow.triangle.2.circlepath" : "sparkles"
                        )
                    } description: {
                        Text(
                            store.isRefreshing
                            ? "Ranking the top AI industry news and model releases."
                            : "Try clearing the topic filter, refreshing, or picking another day."
                        )
                    } actions: {
                        if uiState.selectedCategoryFilter != nil {
                            Button("Show All Topics") {
                                uiState.selectedCategoryFilter = nil
                            }
                        } else if !store.isRefreshing {
                            Button("Refresh Now") {
                                Task { await store.refreshAll(notifyIfNew: false) }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(Array(visibleArticles.enumerated()), id: \.element.id, selection: $uiState.selectedArticleID) { index, article in
                        ArticleCardRow(
                            rank: index + 1,
                            article: article,
                            isSelected: uiState.selectedArticleID == article.id
                        )
                        .tag(article.id)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 12))
                        .listRowBackground(Color.clear)
                        .contextMenu {
                            Button(article.isRead ? "Mark as Unread" : "Mark as Read") {
                                store.markRead(article.id, read: !article.isRead)
                            }
                            Button(article.isBookmarked ? "Remove Bookmark" : "Bookmark") {
                                store.toggleBookmark(article.id)
                            }
                            Divider()
                            if let url = URL(string: article.url) {
                                Button("Open Exact Source") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(Color(nsColor: .windowBackgroundColor))
                }
            }
            .navigationTitle(uiState.selection.title)
            .searchable(text: $uiState.searchText, prompt: "Search models, labs, or topics...")
            .navigationSplitViewColumnWidth(min: 360, ideal: 430, max: 540)
            .onChange(of: uiState.selectedArticleID) { _, newValue in
                if let id = newValue {
                    store.markRead(id, read: true)
                }
            }
        } detail: {
            if let article = selectedArticle {
                ArticleDetailView(article: article)
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 46))
                        .foregroundStyle(.linearGradient(
                            colors: [.blue, .purple],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                    Text("Select an AI Update")
                        .font(.title2)
                        .fontWeight(.semibold)
                    Text("Pick any story from the Top 20 briefing to read its summary and jump straight to the exact source.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 320)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let msg = store.statusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button {
                    let digest = store.formattedDailyDigestText(for: activeDayKey)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(digest, forType: .string)
                    uiState.copiedDigest = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                        uiState.copiedDigest = false
                    }
                } label: {
                    Label(
                        uiState.copiedDigest ? "Copied Top 20!" : "Copy Top 20",
                        systemImage: uiState.copiedDigest ? "checkmark" : "doc.on.doc"
                    )
                }
                .help("Copy this day's Top 20 with exact source links")

                Button {
                    companionServer.updateLocalURL()
                    uiState.showingIPhoneSheet = true
                } label: {
                    Label("iPhone", systemImage: "iphone")
                }
                .help("Open on your iPhone")

                Button {
                    store.markAllRead(for: uiState.selection)
                } label: {
                    Label("Mark All Read", systemImage: "checkmark.circle")
                }
                .help("Mark all visible updates as read")

                Button {
                    Task { await store.refreshAll(notifyIfNew: false) }
                } label: {
                    if store.isRefreshing {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(store.isRefreshing)
                .help("Refresh Top 20 updates (⌘R)")

                SettingsLink {
                    Label("Settings", systemImage: "gear")
                }
                .help("Configure sources and refresh schedule")
            }
        }
        .sheet(isPresented: $uiState.showingIPhoneSheet) {
            IPhoneSyncSheet(
                localURLString: companionServer.localURLString,
                isRunning: companionServer.isRunning,
                cloudURL: $store.cloudURL,
                onCopyDigest: {
                    let digest = store.formattedDailyDigestText(for: activeDayKey)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(digest, forType: .string)
                },
                onClose: { uiState.showingIPhoneSheet = false }
            )
        }
    }
}

private struct DailyBriefingBanner: View {
    let title: String
    let count: Int
    let unreadCount: Int
    let isToday: Bool
    let lastRefreshed: Date?

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(
                        LinearGradient(
                            colors: isToday ? [.orange.opacity(0.22), .pink.opacity(0.18)] : [.blue.opacity(0.18), .purple.opacity(0.14)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 38, height: 38)

                Image(systemName: isToday ? "sparkles" : "calendar")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(isToday ? Color.orange : Color.accentColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                HStack(spacing: 6) {
                    Text(isToday ? "Top \(count) updates so far today" : "Top \(count) curated updates")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if unreadCount > 0 {
                        Text("• \(unreadCount) unread")
                            .font(.caption)
                            .fontWeight(.medium)
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }

            Spacer()

            if let last = lastRefreshed {
                Text(last.formatted(.relative(presentation: .named)))
                    .font(.caption2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.quaternary.opacity(0.5))
                    .clipShape(Capsule())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }
}

private struct CategoryFilterBar: View {
    @Binding var selectedCategory: AICategory?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                FilterChip(
                    title: "All",
                    isSelected: selectedCategory == nil,
                    tint: .accentColor
                ) {
                    selectedCategory = nil
                }

                ForEach(AICategory.allCases) { category in
                    FilterChip(
                        title: category.rawValue,
                        isSelected: selectedCategory == category,
                        tint: category.badgeColor
                    ) {
                        selectedCategory = (selectedCategory == category) ? nil : category
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }
}

private struct FilterChip: View {
    let title: String
    let isSelected: Bool
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption)
                .fontWeight(isSelected ? .semibold : .medium)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(isSelected ? tint.opacity(0.2) : Color.secondary.opacity(0.08))
                .foregroundStyle(isSelected ? tint : .secondary)
                .overlay(
                    Capsule()
                        .stroke(isSelected ? tint.opacity(0.45) : Color.clear, lineWidth: 1)
                )
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct ArticleCardRow: View {
    let rank: Int
    let article: AIArticle
    let isSelected: Bool

    private var isTopThree: Bool { rank <= 3 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("#\(rank)")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .monospacedDigit()
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        isTopThree
                        ? AnyShapeStyle(LinearGradient(colors: [.orange, .pink], startPoint: .leading, endPoint: .trailing))
                        : AnyShapeStyle(Color.secondary.opacity(0.14))
                    )
                    .foregroundStyle(isTopThree ? .white : .secondary)
                    .clipShape(Capsule())

                Text(article.sourceName)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary.opacity(0.85))

                Text("•")
                    .font(.caption)
                    .foregroundStyle(.tertiary)

                Text(article.publishedAt.formatted(date: .omitted, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                if !article.isRead {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 7, height: 7)
                }

                if article.isBookmarked {
                    Image(systemName: "bookmark.fill")
                        .font(.caption)
                        .foregroundStyle(.yellow)
                }
            }

            Text(article.title)
                .font(.system(size: 14.5, weight: article.isRead ? .medium : .semibold))
                .lineSpacing(2)
                .lineLimit(2)
                .foregroundStyle(article.isRead ? .secondary : .primary)

            Text(article.summary)
                .font(.system(size: 12.5))
                .lineSpacing(2)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            HStack(spacing: 8) {
                Label(article.category.rawValue, systemImage: article.category.iconName)
                    .font(.caption2)
                    .fontWeight(.medium)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(article.category.badgeColor.opacity(0.14))
                    .foregroundStyle(article.category.badgeColor)
                    .clipShape(Capsule())

                if let points = article.points, points > 0 {
                    Label("\(points) pts", systemImage: "arrow.up")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(isSelected ? Color.accentColor.opacity(0.12) : Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(
                    isSelected ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.07),
                    lineWidth: isSelected ? 1.5 : 1
                )
        )
    }
}

private struct IPhoneSyncSheet: View {
    let localURLString: String
    let isRunning: Bool
    @Binding var cloudURL: String
    let onCopyDigest: () -> Void
    let onClose: () -> Void

    private var activeQRURL: String {
        let trimmed = cloudURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, URL(string: trimmed) != nil {
            return trimmed
        }
        return localURLString
    }

    private var usingCloud: Bool {
        let trimmed = cloudURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && URL(string: trimmed) != nil
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Label("Read on Your iPhone", systemImage: "iphone")
                    .font(.title3)
                    .fontWeight(.semibold)
                Spacer()
                Button("Done", action: onClose)
                    .keyboardShortcut(.cancelAction)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Always-On Cloud URL (works anywhere, even when Mac is off)")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                TextField("https://your-username.github.io/ai-daily/", text: $cloudURL)
                    .textFieldStyle(.roundedBorder)
            }

            if (usingCloud || isRunning), let qr = QRCodeGenerator.image(from: activeQRURL) {
                Image(nsImage: qr)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 170, height: 170)
                    .padding(10)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                Text(activeQRURL)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)

                VStack(alignment: .leading, spacing: 5) {
                    Text(usingCloud ? "Cloud Mode: Updates every hour automatically via GitHub Actions." : "Local Wi-Fi Mode: Mac must be awake on the same Wi-Fi.")
                        .fontWeight(.medium)
                    Text("1. Scan the QR code with your iPhone Camera.")
                    Text("2. In Safari, tap Share → \"Add to Home Screen\" for an iPhone app icon.")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("Companion server is starting...")
                    .foregroundStyle(.secondary)
            }

            Divider()

            HStack {
                Text("Quick offline copy:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Copy Top 20 for Apple Notes") {
                    onCopyDigest()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 450)
    }
}

@MainActor
private final class DetailCopyState: ObservableObject {
    @Published var copied = false
}

private struct ArticleDetailView: View {
    @EnvironmentObject var store: NewsStore
    let article: AIArticle
    @StateObject private var copyState = DetailCopyState()

    private var domainString: String {
        URL(string: article.url)?.host?.replacingOccurrences(of: "www.", with: "") ?? article.sourceName
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Editorial header card
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Label(article.category.rawValue, systemImage: article.category.iconName)
                            .font(.caption)
                            .fontWeight(.semibold)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(article.category.badgeColor.opacity(0.16))
                            .foregroundStyle(article.category.badgeColor)
                            .clipShape(Capsule())

                        Text(article.sourceName)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(.secondary)

                        Spacer()

                        Text(article.publishedAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    Text(article.title)
                        .font(.system(size: 27, weight: .bold))
                        .lineSpacing(4)
                        .textSelection(.enabled)

                    if let author = article.author, !author.isEmpty {
                        Label("By \(author)", systemImage: "person.circle")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 14)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Color.primary.opacity(0.07), lineWidth: 1)
                )

                // Summary body
                Text(article.summary)
                    .font(.system(size: 16))
                    .lineSpacing(7)
                    .textSelection(.enabled)
                    .padding(.horizontal, 4)

                // Exact source card
                HStack(spacing: 12) {
                    Image(systemName: "globe")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Exact Source • \(domainString)")
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(.secondary)
                        Text(article.url)
                            .font(.caption)
                            .foregroundStyle(.blue)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }

                    Spacer()

                    if let url = URL(string: article.url) {
                        Button("Open") {
                            NSWorkspace.shared.open(url)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(.quaternary.opacity(0.4))
                )

                // Action bar
                HStack(spacing: 12) {
                    if let url = URL(string: article.url) {
                        Button {
                            NSWorkspace.shared.open(url)
                        } label: {
                            Label("Read Full Story", systemImage: "safari")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    }

                    Button {
                        store.toggleBookmark(article.id)
                    } label: {
                        Label(
                            article.isBookmarked ? "Saved" : "Save",
                            systemImage: article.isBookmarked ? "bookmark.fill" : "bookmark"
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(article.url, forType: .string)
                        copyState.copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            copyState.copied = false
                        }
                    } label: {
                        Label(copyState.copied ? "Copied!" : "Copy Link", systemImage: copyState.copied ? "checkmark" : "link")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)

                    Spacer()

                    Button {
                        store.markRead(article.id, read: !article.isRead)
                    } label: {
                        Label(
                            article.isRead ? "Mark Unread" : "Mark Read",
                            systemImage: article.isRead ? "envelope.badge" : "envelope.open"
                        )
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(28)
            .frame(maxWidth: 740, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
