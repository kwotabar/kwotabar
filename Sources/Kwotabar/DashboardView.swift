import Charts
import SwiftUI
import KwotabarCore

/// Asks the details window to scroll to one service.
@MainActor
final class DetailsFocus: ObservableObject {
    @Published private(set) var target: Service?
    @Published private(set) var token = 0

    func show(_ service: Service) {
        target = service
        token += 1
    }
}

/// The details window: everything for Claude and for Codex, with history charts.
struct DashboardView: View {
    @ObservedObject var controller: UsageController
    @ObservedObject var codex: CodexController
    @ObservedObject var settings: AppSettings
    let commands: AppCommands
    @ObservedObject var focus: DetailsFocus

    enum Range: Int, CaseIterable, Identifiable {
        case week = 7, month = 30, quarter = 90
        var id: Int { rawValue }
        var title: String { "\(rawValue) days" }
    }

    @State private var range: Range = .week
    @State private var records: [HistoryRecord] = []
    @State private var codexRecords: [CodexHistoryRecord] = []
    @State private var insights = Insights()
    @State private var confirmClear = false

    private let columns = [GridItem(.adaptive(minimum: 320), spacing: 14, alignment: .top)]
    private let chartColumns = [GridItem(.adaptive(minimum: 340), spacing: 14, alignment: .top)]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    if settings.claudeEnabled { claudeSection.id(Service.claude) }
                    if codex.isShown { codexSection.id(Service.codex) }
                    historyFooter
                }
                .padding(20)
            }
            .onChange(of: focus.token) { _, _ in scroll(proxy, animated: true) }
            .onAppear { DispatchQueue.main.async { scroll(proxy, animated: false) } }
        }
        .frame(minWidth: 720, minHeight: 560)
        .tint(Theme.accent)
        .onAppear(perform: reload)
        .onChange(of: controller.historyVersion) { _, _ in reload() }
        .onChange(of: codex.historyVersion) { _, _ in reload() }
        .onChange(of: range) { _, _ in reload() }
        .alert("Clear all saved history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) {
                controller.clearHistory()
                reload()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes the saved numbers used for the charts. It can't be undone. Your current usage isn't affected.")
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let target = focus.target else { return }
        if animated {
            withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(target, anchor: .top) }
        } else {
            proxy.scrollTo(target, anchor: .top)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Kwotabar Details").font(.title2.weight(.semibold))
            Spacer()
            if let u = controller.lastUpdated {
                Text("Updated \(Fmt.ago(u, now: controller.now))").font(.callout).foregroundStyle(.secondary)
            }
            Button {
                commands.refreshNow()
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(controller.isRefreshing)
            Picker("Charts", selection: $range) {
                ForEach(Range.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 250)
            .help("How far back the history charts go")
        }
    }

    private func sectionHeader(_ service: Service, _ title: String, link: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                LogoMark(service: service, size: 20)
                Text(title).font(.title3.weight(.semibold))
                Spacer()
                Button(action: action) {
                    Label(link, systemImage: "safari")
                }
            }
            Divider()
        }
    }

    // MARK: Claude

    private var claudeSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader(.claude, "Claude", link: "Claude Usage Page") { commands.openUsagePage() }
            StatusBanners(controller: controller)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                if controller.status == .signedOut {
                    SignInCard(commands: commands)
                } else if let s = controller.snapshot {
                    if hasDuet {
                        DuetCard(snapshot: s, now: controller.now, promotionOver: controller.promotionOver, amounts: settings.amountStyle)
                    }
                    if let d = s.duet { DailyCard(duet: d, meter: s.meter, now: controller.now, amounts: settings.amountStyle) }
                    PlanCard(snapshot: s, now: controller.now, title: MeterKind.planTitle(settings.claudePlan))
                    VStack(spacing: 10) {
                        BreakdownCard(snapshot: s, showDuet: hasDuet)
                        CreditsRow(status: s.creditsStatus).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            if controller.status != .signedOut, let s = controller.snapshot {
                typicalDay(s)
            }
            if records.count < 2 {
                Card {
                    Text("Not enough history yet").font(.callout.weight(.medium))
                    Caption("Kwotabar saves your numbers each time it refreshes. Charts appear after a few refreshes.")
                }
            } else {
                LazyVGrid(columns: chartColumns, spacing: 14) {
                    if hasDuet {
                        chartCard("Duet credit used this week", "Dollars used since the weekly reset") { duetWeekChart }
                        chartCard("Duet dollars spent per day", "From changes in Duet credit used") { perDayChart }
                    }
                    chartCard("Claude weekly and 5-hour limits", "Percent used") { limitsChart }
                    chartCard("Product breakdown over time", "Share of the weekly limit, by product") { productChart }
                }
            }
        }
    }

    // MARK: Codex

    private var codexSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader(.codex, "Codex", link: "Codex Usage Page") { commands.openCodexUsagePage() }
            CodexBanners(codex: codex)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                CodexSection(codex: codex, settings: settings, commands: commands, title: "Usage limits")
                if codexRecords.count >= 2 {
                    chartCard("Codex limits", "Percent used") { codexChart }
                } else {
                    Card {
                        Text("Not enough Codex history yet").font(.callout.weight(.medium))
                        Caption("A chart appears after a few refreshes.")
                    }
                }
            }
        }
    }

    private var historyFooter: some View {
        HStack {
            Text("\(controller.historyCount) snapshots saved on this Mac. Kept for 90 days. Numbers only, no account details.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Clear History…", role: .destructive) { confirmClear = true }
                .disabled(controller.historyCount == 0)
        }
    }

    private func reload() {
        let now = controller.now
        records = controller.historyRecords(since: now.addingTimeInterval(-Double(Range.quarter.rawValue) * 86_400))
        codexRecords = codex.historyRecords(since: now.addingTimeInterval(-Double(Range.quarter.rawValue) * 86_400))
        insights = Insights.compute(records: records, snapshot: controller.snapshot, now: now, calendar: .current)
    }

    /// Duet only for an account that has (or had) Claude Duet promotional credit; most accounts never do.
    private var hasDuet: Bool { controller.snapshot?.duet != nil || controller.promotionEndsAt != nil }

    // MARK: Typical day

    private func typicalDay(_ s: UsageSnapshot) -> some View {
        Card {
            SectionTitle(text: "Typical day", systemImage: "calendar")
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                if hasDuet {
                    GridRow {
                        stat("Average Duet spend per day",
                             insights.duetTypical.map { Fmt.money($0.averagePerDay) } ?? "Not enough data yet",
                             insights.duetTypical.map { "over \($0.days) day\($0.days == 1 ? "" : "s")" })
                        stat("Per active day",
                             insights.duetTypical?.averagePerActiveDay.map(Fmt.money) ?? "No Duet use yet",
                             insights.duetTypical.map { "\($0.activeDays) active day\($0.activeDays == 1 ? "" : "s")" })
                    }
                }
                GridRow {
                    if hasDuet {
                        stat("Projected Duet use by reset", projectedDuet(s), s.duet?.resetsAt.map { "at \(Fmt.weekdayTime($0))" })
                    }
                    stat("Projected weekly limit at reset",
                         insights.projectedWeeklyAtReset.map { Fmt.percent(min($0, 999)) } ?? "Not enough data yet",
                         (insights.projectedWeeklyAtReset ?? 0) >= 100 ? "would reach the limit before reset" : nil)
                }
            }
            Caption("Estimates from the numbers Kwotabar has saved on this Mac. They get better after a few days.")
        }
    }

    private func projectedDuet(_ s: UsageSnapshot) -> String {
        guard let p = insights.projectedDuetAtReset else { return "Not enough data yet" }
        if let limit = s.duet?.limit, p >= limit { return "\(Fmt.money(limit)) (the full limit)" }
        return s.duet?.limit.map { "\(Fmt.money(p)) of \(Fmt.money($0))" } ?? Fmt.money(p)
    }

    private func stat(_ title: String, _ value: String, _ note: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: History charts

    private func chartCard<C: View>(_ title: String, _ subtitle: String, @ViewBuilder chart: () -> C) -> some View {
        Card {
            Text(title).font(.callout.weight(.semibold))
            Caption(subtitle)
            chart().frame(height: 180)
        }
    }

    private var rangeStart: Date { controller.now.addingTimeInterval(-Double(range.rawValue) * 86_400) }

    /// Thins out long histories so charts stay fast: one point per bucket.
    private func thinned(_ rs: [HistoryRecord]) -> [HistoryRecord] {
        let bucket: TimeInterval = range == .week ? 900 : range == .month ? 3_600 : 3 * 3_600
        var out: [HistoryRecord] = []
        var lastBucket = -1.0
        for r in rs {
            let b = (r.date.timeIntervalSince1970 / bucket).rounded(.down)
            if b == lastBucket { out[out.count - 1] = r } else { out.append(r); lastBucket = b }
        }
        return out
    }

    @ViewBuilder
    private var duetWeekChart: some View {
        let resets = controller.snapshot?.duet?.resetsAt
        let points = records.filter { r in
            guard let resets, let rr = r.duetResets, r.duetUsed != nil else { return false }
            return abs(rr.timeIntervalSince(resets)) < 3_600
        }
        if points.isEmpty {
            emptyChart("No Duet readings this week yet")
        } else {
            Chart(points, id: \.date) { r in
                AreaMark(x: .value("Time", r.date), y: .value("Used", r.duetUsed ?? 0))
                    .foregroundStyle(Theme.claude.opacity(0.18))
                LineMark(x: .value("Time", r.date), y: .value("Used", r.duetUsed ?? 0))
                    .foregroundStyle(Theme.claude)
            }
            .chartXScale(domain: (resets ?? controller.now).addingTimeInterval(-7 * 86_400)...(resets ?? controller.now))
            .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { Text(Fmt.money(v.as(Double.self) ?? 0)) } } }
        }
    }

    @ViewBuilder
    private var perDayChart: some View {
        let days = insights.duetPerDay.filter { $0.day >= Calendar.current.startOfDay(for: rangeStart) }
        if days.isEmpty {
            emptyChart("No Duet spending recorded yet")
        } else {
            Chart(days) { d in
                BarMark(x: .value("Day", d.day, unit: .day), y: .value("Spent", d.amount))
                    .foregroundStyle(Theme.claude)
            }
            .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { Text(Fmt.money(v.as(Double.self) ?? 0)) } } }
        }
    }

    @ViewBuilder
    private var limitsChart: some View {
        let rs = thinned(records.filter { $0.date >= rangeStart })
        Chart {
            ForEach(rs, id: \.date) { r in
                if let w = r.weekly {
                    LineMark(x: .value("Time", r.date), y: .value("Percent", w), series: .value("Limit", "Weekly"))
                        .foregroundStyle(by: .value("Limit", "Weekly"))
                }
            }
            ForEach(rs, id: \.date) { r in
                if let f = r.fiveHour {
                    LineMark(x: .value("Time", r.date), y: .value("Percent", f), series: .value("Limit", "5-hour"))
                        .foregroundStyle(by: .value("Limit", "5-hour"))
                }
            }
        }
        .chartForegroundStyleScale(["Weekly": Theme.claude, "5-hour": Theme.productColor("chat", index: 0)])
        .chartYScale(domain: 0...100)
        .chartYAxis { AxisMarks(values: [0, 25, 50, 75, 100]) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%") } } }
        .chartLegend(position: .top, alignment: .leading)
    }

    @ViewBuilder
    private var codexChart: some View {
        let rs = thinnedCodex(codexRecords.filter { $0.date >= rangeStart })
        Chart {
            ForEach(rs, id: \.date) { r in
                if let w = r.weekly {
                    LineMark(x: .value("Time", r.date), y: .value("Percent", w), series: .value("Limit", "Weekly"))
                        .foregroundStyle(by: .value("Limit", "Weekly"))
                }
            }
            ForEach(rs, id: \.date) { r in
                if let f = r.fiveHour {
                    LineMark(x: .value("Time", r.date), y: .value("Percent", f), series: .value("Limit", "5-hour"))
                        .foregroundStyle(by: .value("Limit", "5-hour"))
                }
            }
        }
        .chartForegroundStyleScale(["Weekly": Color.primary, "5-hour": Theme.productColor("chat", index: 0)])
        .chartYScale(domain: 0...100)
        .chartYAxis { AxisMarks(values: [0, 25, 50, 75, 100]) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%") } } }
        .chartLegend(position: .top, alignment: .leading)
    }

    private func thinnedCodex(_ rs: [CodexHistoryRecord]) -> [CodexHistoryRecord] {
        let bucket: TimeInterval = range == .week ? 900 : range == .month ? 3_600 : 3 * 3_600
        var out: [CodexHistoryRecord] = []
        var lastBucket = -1.0
        for r in rs {
            let b = (r.date.timeIntervalSince1970 / bucket).rounded(.down)
            if b == lastBucket { out[out.count - 1] = r } else { out.append(r); lastBucket = b }
        }
        return out
    }

    private struct ProductPoint: Identifiable {
        var date: Date
        var key: String
        var value: Double
        var id: String { "\(date.timeIntervalSince1970)-\(key)" }
    }

    @ViewBuilder
    private var productChart: some View {
        let rs = thinned(records.filter { $0.date >= rangeStart && !$0.breakdown.isEmpty })
        let keys = (Theme.productOrder + Set(rs.flatMap { $0.breakdown.keys }).subtracting(Theme.productOrder).sorted())
            .filter { hasDuet || $0 != "claude_duet" }
        let points = rs.flatMap { r in keys.compactMap { k in r.breakdown[k].map { ProductPoint(date: r.date, key: k, value: $0) } } }
        if points.isEmpty {
            emptyChart("No product breakdown saved yet")
        } else {
            let used = keys.filter { k in points.contains { $0.key == k } }
            Chart(points) { p in
                AreaMark(x: .value("Time", p.date), y: .value("Percent of limit", p.value), stacking: .standard)
                    .foregroundStyle(by: .value("Product", Theme.productName(p.key)))
            }
            .chartForegroundStyleScale(domain: used.map(Theme.productName),
                                       range: used.enumerated().map { Theme.productColor($0.element, index: $0.offset) })
            .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%") } } }
            .chartLegend(position: .top, alignment: .leading)
        }
    }

    private func emptyChart(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
