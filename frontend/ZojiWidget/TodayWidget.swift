import SwiftUI
import WidgetKit

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ZojiTodayWidget", provider: TodayProvider()) { entry in
            TodayWidgetView(entry: entry)
        }
        .configurationDisplayName("今天要做的事")
        .description("看今天要为宠物做的事，点一下勾掉。下次打开爪记时才记入记录、同步给家人。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct TodayEntry: TimelineEntry {
    let state: TodayChecklistState
    var theme = AppColorTheme.mint
    var date: Date { state.date }

    static var sample: Self {
        let now = Date()
        let items = [
            (L10n.string("喂食"), L10n.string("啾啾"), true), (L10n.string("更换饮水"), L10n.string("啾啾"), false),
            (L10n.string("体外驱虫"), L10n.string("年糕"), false)
        ].map { TodayChecklist.Item(reminderID: UUID(), title: $0.0, petName: $0.1, dueAt: now, canComplete: true, isDone: $0.2) }
        return Self(state: TodayChecklistState(date: now, content: .items(items)))
    }
}

struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        completion(context.isPreview ? .sample : entries()[0])
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        completion(Timeline(entries: entries(), policy: .never))
    }

    private func entries() -> [TodayEntry] {
        let store = TodayChecklistStore()
        let checklist = store?.checklist()
        let theme = checklist.flatMap { AppColorTheme(rawValue: $0.theme) } ?? .mint
        return TodayChecklistState.timeline(checklist: checklist, pending: store?.pending() ?? [], now: Date())
            .map { TodayEntry(state: $0, theme: theme) }
    }
}

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let entry: TodayEntry
    private var theme: AppColorTheme { entry.theme }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .containerBackground(theme.surface, for: .widget)
            .widgetURL(URL(string: "zoji://today"))
    }

    @ViewBuilder
    private var content: some View {
        switch entry.state.content {
        case .outdated: message("arrow.clockwise", L10n.string("打开爪记更新"))
        case .empty: message("pawprint", L10n.string("今天没有要做的事"))
        case .items(let items):
            if items.allSatisfy({ $0.isDone && !$0.isPending }) {
                message("pawprint.fill", L10n.string("今天的都做完了"))
            } else {
                list(items)
            }
        }
    }

    private func message(_ symbol: String, _ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.title2.weight(.semibold))
                .foregroundStyle(theme.accentText)
                .widgetAccentable()
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func list(_ items: [TodayChecklist.Item]) -> some View {
        let open = items.filter { !$0.isDone }
        let limit = family == .systemSmall ? 1 : dynamicTypeSize >= .xxLarge ? 2 : 3
        // What is left comes first when not everything fits.
        let shown = items.count <= limit ? items : Array((open + items.filter(\.isDone)).prefix(limit))
        let rest = open.count - shown.filter { !$0.isDone }.count
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(open.isEmpty ? "今天的都做完了" : "今天要做的事").lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                if family != .systemSmall, !open.isEmpty { remaining(open.count) }
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(theme.accentText)
            .widgetAccentable()
            ForEach(shown) { row($0) }
            Spacer(minLength: 0)
            if family == .systemSmall, rest > 0 {
                remaining(rest).font(.footnote).foregroundStyle(theme.secondaryText)
            }
        }
    }

    private func remaining(_ count: Int) -> some View {
        Text("还有 \(count) 件").lineLimit(1)
    }

    private func row(_ item: TodayChecklist.Item) -> some View {
        HStack(spacing: 8) {
            Button(intent: CheckTodayItemIntent(itemID: item.id)) {
                ZStack {
                    if item.isDone {
                        Circle().fill(theme.accentFill)
                        Image(systemName: "pawprint.fill").font(.system(size: 10)).foregroundStyle(theme.onAccent)
                    } else {
                        Circle().strokeBorder(
                            item.canComplete ? theme.accentFill : theme.secondaryText.opacity(0.4), lineWidth: 2
                        )
                    }
                }
                .frame(width: 24, height: 24)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!item.canComplete)
            .widgetAccentable()
            .accessibilityLabel(spokenLabel(item))
            .privacySensitive()
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .strikethrough(item.isDone)
                    .foregroundStyle(item.isDone ? theme.secondaryText : Color.primary)
                    .lineLimit(family == .systemSmall ? 2 : 1)
                if family == .systemSmall { petName(item) }
            }
            .privacySensitive()
            .accessibilityHidden(true)
            Spacer(minLength: 4)
            if family != .systemSmall { petName(item).privacySensitive().accessibilityHidden(true) }
        }
        .padding(.leading, -5)
    }

    private func petName(_ item: TodayChecklist.Item) -> some View {
        Text(item.petName).font(.footnote).foregroundStyle(theme.secondaryText).lineLimit(1)
    }

    private func spokenLabel(_ item: TodayChecklist.Item) -> String {
        [
            item.title, item.petName, item.isDone ? L10n.string("已完成") : L10n.string("未完成"),
            item.canComplete ? nil : L10n.string("仅查看")
        ]
        .compactMap { $0 }
        .joined(separator: L10n.string("undo.list.separator"))
    }
}
