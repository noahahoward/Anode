import AppKit
import PowerKit

/// What the charger gave, over time: View → Charger History.
///
/// Top graph, watts: what came in from the charger, what the charger announced it could give (its USB-PD contract),
/// what the Mac used, and the battery's own flow (above zero charging, below it losing charge with the charger on).
/// Middle graph: the battery level, and the share of each moment the lid was shut, both in percent.
/// Below: each stretch on the charger in one line (`ChargerSessions`), newest first.
///
/// Everything comes from the history store's rows (`HistoryStore.chargerSeries`); nothing here samples anything.
/// Rows recorded before this build have no charger columns and show as gaps.
final class ChargerHistoryWindowController: NSWindowController {

    private let store: HistoryStore
    private let wattsGraph = HistoryGraphView()
    private let levelGraph = HistoryGraphView()
    private let range = NSPopUpButton()
    private let summary = NSTextField(labelWithString: "")
    private let sessionsView = NSTextView()

    private static let ranges: [(String, TimeInterval)] = [
        ("Last 6 hours", 6 * 3600), ("Last 24 hours", 86_400), ("Last 7 days", 7 * 86_400), ("Last 30 days", 30 * 86_400),
    ]

    init(store: HistoryStore) {
        self.store = store
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 720),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "Charger History"
        window.minSize = NSSize(width: 560, height: 480)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        build()
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func build() {
        guard let content = window?.contentView else { return }
        content.wantsLayer = true
        content.layer?.backgroundColor = Palette.background.cgColor

        range.addItems(withTitles: Self.ranges.map(\.0))
        range.selectItem(at: 1)
        range.target = self
        range.action = #selector(reload)
        let refresh = NSButton(title: "Refresh", target: self, action: #selector(reload))
        summary.textColor = Palette.text
        summary.font = .systemFont(ofSize: 12)
        summary.lineBreakMode = .byTruncatingTail
        let controls = NSStackView(views: [range, refresh, summary])
        controls.spacing = 10

        wattsGraph.yAxisLabel = "watts"
        levelGraph.yAxisLabel = "%"
        levelGraph.yMax = 100

        sessionsView.isEditable = false
        sessionsView.isSelectable = true
        sessionsView.drawsBackground = false
        sessionsView.textColor = Palette.text
        sessionsView.font = .systemFont(ofSize: 12)
        sessionsView.textContainerInset = NSSize(width: 0, height: 4)
        let scroll = NSScrollView()
        scroll.documentView = sessionsView
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        sessionsView.autoresizingMask = [.width]
        sessionsView.isVerticallyResizable = true
        sessionsView.textContainer?.widthTracksTextView = true

        let sessionsTitle = NSTextField(labelWithString: "On the charger")
        sessionsTitle.font = .boldSystemFont(ofSize: 12)
        sessionsTitle.textColor = Palette.text

        let stack = NSStackView(views: [controls, wattsGraph, levelGraph, sessionsTitle, scroll])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            wattsGraph.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            levelGraph.widthAnchor.constraint(equalTo: wattsGraph.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: wattsGraph.widthAnchor),
            levelGraph.heightAnchor.constraint(equalTo: wattsGraph.heightAnchor, multiplier: 0.7),
            scroll.heightAnchor.constraint(equalTo: wattsGraph.heightAnchor, multiplier: 0.6),
        ])
    }

    func show() {
        showWindow(nil)
        window?.bringForward()
        reload()
    }

    @objc private func reload() {
        let span = Self.ranges[max(0, range.indexOfSelectedItem)].1
        let store = self.store
        DispatchQueue.global(qos: .userInitiated).async {
            let now = Date()
            let start = now.addingTimeInterval(-span)
            let points = store.chargerSeries(since: start, until: now, maxPoints: 700)
            let sessions = ChargerSessions.sessions(points, now: now)
            DispatchQueue.main.async { self.apply(points, sessions, start: start, end: now) }
        }
    }

    private func apply(_ points: [HistoryStore.ChargerPoint], _ sessions: [ChargerSessions.Session],
                       start: Date, end: Date) {
        func line(_ value: (HistoryStore.ChargerPoint) -> Double?) -> [HistoryGraphView.Point] {
            points.compactMap { p in value(p).map { .init(time: p.time, value: $0) } }
        }
        wattsGraph.timeDomain = (start, end)
        levelGraph.timeDomain = (start, end)
        wattsGraph.series = [
            .init(name: "from the charger", color: Palette.chargeLine, points: line(\.inputW), filled: true),
            .init(name: "charger's rating", color: Palette.faint, points: line(\.ratedW)),
            .init(name: "the Mac used", color: Palette.accent, points: line(\.systemW)),
            .init(name: "into the battery (below 0: out of it)", color: Palette.violet,
                  points: line { $0.onBattery ? nil : $0.batteryW }),
        ]
        levelGraph.series = [
            .init(name: "battery", color: Palette.chargeLine, points: line(\.socPercent), filled: true),
            .init(name: "lid shut", color: Palette.drainTrendLine, points: line { $0.lidClosed.map { $0 * 100 } }),
        ]
        let time: (Date) -> String = { d in
            let f = DateFormatter()
            f.dateStyle = Calendar.current.isDateInToday(d) ? .none : .short
            f.timeStyle = .short
            return f.string(from: d)
        }
        let recorded = points.contains { $0.inputW != nil || $0.ratedW != nil || $0.lidClosed != nil }
        sessionsView.string = sessions.isEmpty
            ? "No time on the charger in this range."
            : sessions.reversed().map { ChargerSessions.line($0, time: time) }.joined(separator: "\n")
        summary.stringValue = recorded
            ? ""
            : "The charger is recorded from this version of Anode on; earlier times show the battery only."
    }
}
