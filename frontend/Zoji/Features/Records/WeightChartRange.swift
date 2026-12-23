import Foundation

enum WeightChartRange: String, CaseIterable, Identifiable {
    case oneMonth
    case threeMonths
    case oneYear
    case all

    var id: Self { self }

    var title: String {
        switch self {
        case .oneMonth: L10n.string("1 个月")
        case .threeMonths: L10n.string("3 个月")
        case .oneYear: L10n.string("1 年")
        case .all: L10n.string("全部")
        }
    }

    var cutoffDate: Date? {
        let calendar = Calendar.current
        switch self {
        case .oneMonth: return calendar.date(byAdding: .month, value: -1, to: Date())
        case .threeMonths: return calendar.date(byAdding: .month, value: -3, to: Date())
        case .oneYear: return calendar.date(byAdding: .year, value: -1, to: Date())
        case .all: return nil
        }
    }
}
