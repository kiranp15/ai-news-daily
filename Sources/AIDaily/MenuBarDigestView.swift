import SwiftUI

struct MenuBarDigestView: View {
    @EnvironmentObject var store: NewsStore
    let openMainWindow: () -> Void

    private var topArticles: [AIArticle] {
        Array(store.todayArticles.prefix(8))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(LinearGradient(colors: [.orange.opacity(0.24), .pink.opacity(0.2)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 28, height: 28)
                    Image(systemName: "sparkles")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.orange)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("AI Daily")
                        .font(.headline)
                    Text("Today's Top \(store.todayArticles.count) Updates")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if store.isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button {
                        Task { await store.refreshAll(notifyIfNew: false) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help("Refresh")
                }

                Button("Open Reader") {
                    openMainWindow()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(12)
            .background(.ultraThinMaterial)

            Divider()

            if topArticles.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("No updates for today yet")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Fetch Today's Top 20") {
                        Task { await store.refreshAll(notifyIfNew: false) }
                    }
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(topArticles.enumerated()), id: \.element.id) { idx, article in
                            Button {
                                store.markRead(article.id, read: true)
                                if let url = URL(string: article.url) {
                                    NSWorkspace.shared.open(url)
                                }
                            } label: {
                                HStack(alignment: .top, spacing: 9) {
                                    Text("#\(idx + 1)")
                                        .font(.caption2)
                                        .fontWeight(.bold)
                                        .monospacedDigit()
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(
                                            idx < 3
                                            ? AnyShapeStyle(LinearGradient(colors: [.orange, .pink], startPoint: .leading, endPoint: .trailing))
                                            : AnyShapeStyle(Color.secondary.opacity(0.15))
                                        )
                                        .foregroundStyle(idx < 3 ? .white : .secondary)
                                        .clipShape(Capsule())
                                        .padding(.top, 1)

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(article.title)
                                            .font(.system(size: 13, weight: article.isRead ? .regular : .semibold))
                                            .foregroundStyle(article.isRead ? .secondary : .primary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)

                                        HStack(spacing: 6) {
                                            Text(article.sourceName)
                                                .font(.caption2)
                                                .fontWeight(.semibold)
                                                .foregroundStyle(.secondary)
                                            Text("•")
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                            Text(article.category.rawValue)
                                                .font(.caption2)
                                                .foregroundStyle(article.category.badgeColor)
                                            Spacer()
                                            Text(article.relativeTimeString)
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                }
                                .padding(9)
                                .background(
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.7))
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(10)
                }
                .frame(maxHeight: 400)
            }

            Divider()

            HStack {
                if let last = store.lastRefreshed {
                    Text("Updated \(last.formatted(.relative(presentation: .named)))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Not yet refreshed")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(width: 410)
    }
}
