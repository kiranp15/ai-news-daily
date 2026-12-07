import AppKit
import CoreImage.CIFilterBuiltins
import Foundation
import Network

@MainActor
final class IPhoneCompanionServer: ObservableObject {
    @Published var isRunning = false
    @Published var port: UInt16 = 8765
    @Published var localURLString: String = ""

    private var listener: NWListener?
    private weak var store: NewsStore?

    func start(store: NewsStore) {
        self.store = store
        guard listener == nil else {
            updateLocalURL()
            return
        }

        do {
            let nwPort = NWEndpoint.Port(rawValue: port) ?? 8765
            let newListener = try NWListener(using: .tcp, on: nwPort)
            newListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    switch state {
                    case .ready:
                        self?.isRunning = true
                        self?.updateLocalURL()
                    case .failed, .cancelled:
                        self?.isRunning = false
                    default:
                        break
                    }
                }
            }
            newListener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }
            newListener.start(queue: .global(qos: .utility))
            self.listener = newListener
        } catch {
            isRunning = false
        }
    }

    func updateLocalURL() {
        let ip = LocalIPHelper.getWiFiIPAddress() ?? "localhost"
        localURLString = "http://\(ip):\(port)"
    }

    private nonisolated func handleConnection(_ connection: NWConnection) {
        connection.start(queue: .global(qos: .utility))
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
            guard let self, let data, let request = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }

            let firstLine = request.components(separatedBy: "\r\n").first ?? ""
            let path = firstLine.components(separatedBy: " ").dropFirst().first ?? "/"

            Task { @MainActor in
                let responseData: Data
                if path.hasPrefix("/api/days") {
                    let json = self.buildDaysJSON()
                    responseData = self.httpResponse(status: "200 OK", contentType: "application/json; charset=utf-8", body: json)
                } else {
                    let html = Data(Self.mobileHTML.utf8)
                    responseData = self.httpResponse(status: "200 OK", contentType: "text/html; charset=utf-8", body: html)
                }
                connection.send(content: responseData, completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }
    }

    private func buildDaysJSON() -> Data {
        struct DayPayload: Encodable {
            let key: String
            let label: String
            let articles: [AIArticle]
        }

        let keys = store?.availableDayKeys ?? []
        let payload = keys.map { key in
            DayPayload(
                key: key,
                label: DayKeyFormatter.displayLabel(for: key),
                articles: store?.dailyTop20[key] ?? []
            )
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(payload)) ?? Data("[]".utf8)
    }

    private func httpResponse(status: String, contentType: String, body: Data) -> Data {
        let header = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Connection: close",
            "Access-Control-Allow-Origin: *",
            "",
            ""
        ].joined(separator: "\r\n")
        var data = Data(header.utf8)
        data.append(body)
        return data
    }

    private static let mobileHTML = """
    <!DOCTYPE html>
    <html lang="en">
    <head>
      <meta charset="utf-8" />
      <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover" />
      <meta name="apple-mobile-web-app-capable" content="yes" />
      <meta name="apple-mobile-web-app-status-bar-style" content="black-translucent" />
      <meta name="apple-mobile-web-app-title" content="AI Daily" />
      <title>AI Daily — Top 20</title>
      <style>
        :root {
          color-scheme: light dark;
          --bg: #f3f5fa;
          --card: #ffffff;
          --text: #0f172a;
          --muted: #64748b;
          --border: rgba(15, 23, 42, 0.08);
          --accent: #2563eb;
          --input-bg: rgba(15, 23, 42, 0.05);
        }
        @media (prefers-color-scheme: dark) {
          :root {
            --bg: #080c14;
            --card: #121826;
            --text: #f8fafc;
            --muted: #94a3b8;
            --border: rgba(248, 250, 252, 0.08);
            --accent: #60a5fa;
            --input-bg: rgba(248, 250, 252, 0.07);
          }
        }
        * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
        body {
          margin: 0;
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "SF Pro Display", sans-serif;
          background: var(--bg);
          color: var(--text);
          padding-bottom: calc(36px + env(safe-area-inset-bottom));
        }
        header {
          position: sticky;
          top: 0;
          z-index: 20;
          backdrop-filter: blur(18px);
          -webkit-backdrop-filter: blur(18px);
          background: color-mix(in srgb, var(--bg) 84%, transparent);
          border-bottom: 1px solid var(--border);
          padding: calc(12px + env(safe-area-inset-top)) 16px 10px;
        }
        .title-row {
          display: flex;
          justify-content: space-between;
          align-items: center;
          margin-bottom: 10px;
        }
        .brand {
          display: flex;
          align-items: center;
          gap: 8px;
        }
        .logo {
          width: 28px;
          height: 28px;
          border-radius: 8px;
          background: linear-gradient(135deg, #f97316, #ec4899);
          display: grid;
          place-items: center;
          color: #fff;
          font-size: 14px;
          font-weight: 700;
        }
        h1 { font-size: 19px; font-weight: 700; margin: 0; letter-spacing: -0.02em; }
        button.refresh {
          background: var(--accent);
          color: #fff;
          border: none;
          border-radius: 999px;
          padding: 7px 14px;
          font-size: 13px;
          font-weight: 600;
        }
        .search-box {
          width: 100%;
          border: 1px solid var(--border);
          background: var(--input-bg);
          color: var(--text);
          border-radius: 10px;
          padding: 9px 12px;
          font-size: 14px;
          margin-bottom: 10px;
          outline: none;
        }
        .scroll-row {
          display: flex;
          gap: 7px;
          overflow-x: auto;
          padding-bottom: 6px;
          scrollbar-width: none;
          -webkit-overflow-scrolling: touch;
        }
        .scroll-row::-webkit-scrollbar { display: none; }
        .pill {
          white-space: nowrap;
          border: 1px solid var(--border);
          background: var(--card);
          color: var(--muted);
          border-radius: 999px;
          padding: 6px 12px;
          font-size: 12.5px;
          font-weight: 600;
        }
        .pill.active {
          background: var(--accent);
          color: #fff;
          border-color: var(--accent);
        }
        .pill.cat.active {
          background: color-mix(in srgb, var(--accent) 18%, var(--card));
          color: var(--accent);
          border-color: color-mix(in srgb, var(--accent) 45%, transparent);
        }
        main {
          padding: 14px 14px;
          display: flex;
          flex-direction: column;
          gap: 12px;
          max-width: 680px;
          margin: 0 auto;
        }
        .card {
          background: var(--card);
          border: 1px solid var(--border);
          border-radius: 16px;
          padding: 15px 16px;
          text-decoration: none;
          color: inherit;
          display: block;
          box-shadow: 0 2px 10px rgba(0, 0, 0, 0.03);
          transition: transform 0.12s ease;
        }
        .card:active { transform: scale(0.985); }
        .card.top3 {
          border-color: color-mix(in srgb, #f97316 32%, var(--border));
        }
        .meta {
          display: flex;
          align-items: center;
          gap: 8px;
          font-size: 12px;
          color: var(--muted);
          margin-bottom: 8px;
          flex-wrap: wrap;
        }
        .rank {
          font-weight: 700;
          font-size: 11.5px;
          padding: 3px 8px;
          border-radius: 999px;
          background: var(--input-bg);
          color: var(--muted);
        }
        .rank.top3 {
          background: linear-gradient(135deg, #f97316, #ec4899);
          color: #fff;
        }
        .source {
          font-weight: 600;
          color: var(--text);
        }
        .headline {
          font-size: 16.5px;
          font-weight: 700;
          line-height: 1.35;
          letter-spacing: -0.01em;
          margin: 0 0 7px;
        }
        .summary {
          font-size: 14px;
          line-height: 1.5;
          color: var(--muted);
          margin: 0 0 10px;
          display: -webkit-box;
          -webkit-line-clamp: 3;
          -webkit-box-orient: vertical;
          overflow: hidden;
        }
        .card-footer {
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 8px;
          font-size: 12px;
        }
        .cat-badge {
          font-size: 11.5px;
          font-weight: 600;
          padding: 3px 9px;
          border-radius: 999px;
          background: color-mix(in srgb, var(--accent) 14%, transparent);
          color: var(--accent);
        }
        .read-link {
          font-weight: 600;
          color: var(--accent);
        }
        .empty {
          text-align: center;
          color: var(--muted);
          padding: 48px 16px;
          font-size: 15px;
        }
      </style>
    </head>
    <body>
      <header>
        <div class="title-row">
          <div class="brand">
            <div class="logo">✦</div>
            <h1>AI Daily • Top 20</h1>
          </div>
          <button class="refresh" onclick="loadData()">Refresh</button>
        </div>
        <input id="search" class="search-box" type="search" placeholder="Search OpenAI, Claude, Gemini, Llama..." oninput="renderList()" />
        <div id="days" class="scroll-row"></div>
        <div id="cats" class="scroll-row"></div>
      </header>
      <main id="list"><div class="empty">Loading AI updates...</div></main>

      <script>
        let daysData = [];
        let selectedKey = null;
        let selectedCat = 'All';
        const categories = ['All', 'Frontier Labs', 'Open Source', 'AI Engineering', 'Industry & Enterprise'];

        async function loadData() {
          try {
            const res = await fetch('/api/days');
            daysData = await res.json();
            if (!selectedKey && daysData.length > 0) {
              selectedKey = daysData[0].key;
            }
            renderDays();
            renderCats();
            renderList();
          } catch (e) {
            document.getElementById('list').innerHTML = '<div class="empty">Could not reach Mac app. Make sure AI Daily is open on your Mac.</div>';
          }
        }

        function renderDays() {
          const el = document.getElementById('days');
          el.innerHTML = daysData.map(d =>
            `<button class="pill ${d.key === selectedKey ? 'active' : ''}" onclick="selectDay('${d.key}')">${d.label} (${d.articles.length})</button>`
          ).join('');
        }

        function renderCats() {
          const el = document.getElementById('cats');
          el.innerHTML = categories.map(c =>
            `<button class="pill cat ${c === selectedCat ? 'active' : ''}" onclick="selectCat('${c}')">${c}</button>`
          ).join('');
        }

        function selectDay(key) {
          selectedKey = key;
          renderDays();
          renderList();
        }

        function selectCat(cat) {
          selectedCat = cat;
          renderCats();
          renderList();
        }

        function renderList() {
          const el = document.getElementById('list');
          const day = daysData.find(d => d.key === selectedKey);
          const q = (document.getElementById('search').value || '').trim().toLowerCase();
          if (!day || day.articles.length === 0) {
            el.innerHTML = '<div class="empty">No updates for this day yet.</div>';
            return;
          }
          const filtered = day.articles
            .map((a, idx) => ({ ...a, rank: idx + 1 }))
            .filter(a => selectedCat === 'All' || a.category === selectedCat)
            .filter(a => !q || a.title.toLowerCase().includes(q) || a.summary.toLowerCase().includes(q) || a.sourceName.toLowerCase().includes(q));

          if (filtered.length === 0) {
            el.innerHTML = '<div class="empty">No matching updates found.</div>';
            return;
          }

          el.innerHTML = filtered.map(a => {
            const isTop3 = a.rank <= 3;
            let domain = a.sourceName;
            try { domain = new URL(a.url).hostname.replace(/^www\\./, ''); } catch (_) {}
            return `
              <a class="card ${isTop3 ? 'top3' : ''}" href="${a.url}" target="_blank" rel="noopener noreferrer">
                <div class="meta">
                  <span class="rank ${isTop3 ? 'top3' : ''}">#${a.rank}</span>
                  <span class="source">${escapeHTML(a.sourceName)}</span>
                  <span>•</span>
                  <span>${escapeHTML(domain)}</span>
                </div>
                <h2 class="headline">${escapeHTML(a.title)}</h2>
                <p class="summary">${escapeHTML(a.summary)}</p>
                <div class="card-footer">
                  <span class="cat-badge">${escapeHTML(a.category)}</span>
                  <span class="read-link">Read Source ↗</span>
                </div>
              </a>
            `;
          }).join('');
        }

        function escapeHTML(str) {
          return (str || '').replace(/[&<>"']/g, c => ({
            '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'
          }[c]));
        }

        loadData();
      </script>
    </body>
    </html>
    """
}

enum LocalIPHelper {
    static func getWiFiIPAddress() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let interface = ptr.pointee
            let addrFamily = interface.ifa_addr.pointee.sa_family
            if addrFamily == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" || name == "en1" {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(
                        interface.ifa_addr,
                        socklen_t(interface.ifa_addr.pointee.sa_len),
                        &hostname,
                        socklen_t(hostname.count),
                        nil,
                        socklen_t(0),
                        NI_NUMERICHOST
                    )
                    let bytes = hostname.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                    let ip = String(decoding: bytes, as: UTF8.self)
                    if !ip.isEmpty {
                        address = ip
                        if name == "en0" { break }
                    }
                }
            }
        }
        return address
    }
}

enum QRCodeGenerator {
    static func image(from string: String) -> NSImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: 180, height: 180))
    }
}
