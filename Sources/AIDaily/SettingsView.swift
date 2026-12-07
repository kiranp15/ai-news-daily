import SwiftUI

@MainActor
private final class SettingsUIState: ObservableObject {
    @Published var newFeedName = ""
    @Published var newFeedURL = ""
    @Published var newFeedCategory: AICategory = .frontierLabs
}

struct SettingsView: View {
    @EnvironmentObject var store: NewsStore
    @StateObject private var uiState = SettingsUIState()

    var body: some View {
        TabView {
            Form {
                Section("Schedule") {
                    Picker("Auto-Refresh Interval", selection: $store.refreshInterval) {
                        ForEach(RefreshInterval.allCases) { interval in
                            Text(interval.rawValue).tag(interval)
                        }
                    }

                    Toggle("Notify me when new AI updates arrive", isOn: $store.notificationsEnabled)
                }

                Section("Status") {
                    LabeledContent("Today's Top Updates", value: "\(store.todayArticles.count)/20")
                    LabeledContent("Calendar Days Archived", value: "\(store.availableDayKeys.count)")
                    LabeledContent("Active Sources", value: "\(store.sources.filter { $0.isEnabled }.count)")
                    if let last = store.lastRefreshed {
                        LabeledContent("Last Refreshed", value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem {
                Label("General", systemImage: "gear")
            }

            VStack(alignment: .leading, spacing: 14) {
                List {
                    Section("AI News Sources") {
                        ForEach(store.sources) { source in
                            HStack {
                                Toggle(isOn: Binding(
                                    get: { source.isEnabled },
                                    set: { _ in store.toggleSource(source.id) }
                                )) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(source.name)
                                            .fontWeight(.medium)
                                        Text(source.url)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }

                                Spacer()

                                Text(source.category.rawValue)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)

                                if source.isCustom {
                                    Button(role: .destructive) {
                                        store.removeCustomSource(source.id)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                }

                GroupBox("Add Custom RSS / Atom Feed") {
                    HStack(spacing: 10) {
                        TextField("Name (e.g. Anthropic)", text: $uiState.newFeedName)
                            .frame(width: 140)
                        TextField("https://example.com/feed.xml", text: $uiState.newFeedURL)
                        Picker("Topic", selection: $uiState.newFeedCategory) {
                            ForEach(AICategory.allCases) { cat in
                                Text(cat.rawValue).tag(cat)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 150)

                        Button("Add") {
                            store.addCustomSource(
                                name: uiState.newFeedName,
                                url: uiState.newFeedURL,
                                category: uiState.newFeedCategory
                            )
                            uiState.newFeedName = ""
                            uiState.newFeedURL = ""
                        }
                        .disabled(
                            uiState.newFeedName.trimmingCharacters(in: .whitespaces).isEmpty ||
                            URL(string: uiState.newFeedURL.trimmingCharacters(in: .whitespaces)) == nil
                        )
                    }
                    .padding(6)
                }
                .padding(.horizontal)
                .padding(.bottom)
            }
            .tabItem {
                Label("Sources", systemImage: "dot.radiowaves.left.and.right")
            }
        }
        .frame(width: 620, height: 440)
    }
}
