import SwiftUI

@main
struct AIDailyApp: App {
    @StateObject private var store = NewsStore()
    @StateObject private var companionServer = IPhoneCompanionServer()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup("AI Daily", id: "main") {
            MainReaderView()
                .environmentObject(store)
                .environmentObject(companionServer)
                .frame(minWidth: 960, minHeight: 620)
                .task {
                    companionServer.start(store: store)
                    if store.todayArticles.isEmpty {
                        await store.refreshAll(notifyIfNew: false)
                    }
                }
        }
        .defaultSize(width: 1160, height: 740)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Refresh Updates") {
                    Task { await store.refreshAll(notifyIfNew: false) }
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }

        MenuBarExtra {
            MenuBarDigestView(openMainWindow: {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            })
            .environmentObject(store)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "sparkles")
                if store.unreadTodayCount > 0 {
                    Text("\(store.unreadTodayCount)")
                        .font(.caption2)
                        .monospacedDigit()
                }
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(store)
        }
    }
}
