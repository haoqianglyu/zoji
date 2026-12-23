import Foundation

enum PetSpecies: String, Codable, CaseIterable, Sendable {
    case cat
    case dog
    case bird
    case other

    var displayName: String {
        switch self {
        case .cat: L10n.string("猫")
        case .dog: L10n.string("狗")
        case .bird: L10n.string("鸟")
        case .other: L10n.string("其他")
        }
    }

    var avatarSymbol: String {
        switch self {
        case .cat: "cat.fill"
        case .dog: "dog.fill"
        case .bird: "bird.fill"
        case .other: "pawprint.fill"
        }
    }

    var defaultRecordKind: RecordKind { self == .bird ? .feeding : .vaccine }
}

enum PetBreedCatalog {
    static let catBreeds = [
        "中华田园猫",
        "英国短毛猫",
        "美国短毛猫",
        "布偶猫",
        "暹罗猫",
        "缅因猫",
        "异国短毛猫",
        "波斯猫",
        "俄罗斯蓝猫",
        "斯芬克斯猫",
        "德文卷毛猫",
        "苏格兰折耳猫",
        "孟加拉豹猫",
        "橘猫"
    ]

    static let dogBreeds = [
        "中华田园犬",
        "柴犬",
        "金毛寻回犬",
        "拉布拉多寻回犬",
        "威尔士柯基",
        "贵宾犬",
        "比熊犬",
        "博美犬",
        "萨摩耶犬",
        "西伯利亚哈士奇",
        "边境牧羊犬",
        "德国牧羊犬",
        "法国斗牛犬",
        "巴哥犬",
        "雪纳瑞犬",
        "吉娃娃"
    ]

    static let birdBreeds = [
        "虎皮鹦鹉", "玄凤鹦鹉", "牡丹鹦鹉", "和尚鹦鹉", "小太阳鹦鹉",
        "文鸟", "斑胸草雀", "金丝雀", "鸽子"
    ]

    static func breeds(for species: PetSpecies) -> [String] {
        switch species {
        case .cat: catBreeds
        case .dog: dogBreeds
        case .bird: birdBreeds
        case .other: []
        }
    }

    static func localizedName(_ storedBreed: String) -> String {
        L10n.dynamic(storedBreed)
    }
}

enum PetSex: String, Codable, CaseIterable, Sendable {
    case female
    case male
    case unknown

    var displayName: String {
        switch self {
        case .female: L10n.string("妹妹")
        case .male: L10n.string("弟弟")
        case .unknown: L10n.string("未知")
        }
    }

    var symbol: String {
        switch self {
        case .female: "♀"
        case .male: "♂"
        case .unknown: ""
        }
    }
}

enum PetProfileStatus: String, Codable, CaseIterable, Sendable {
    case active
    case archived
    case memorial

    var displayName: String {
        switch self {
        case .active: L10n.string("正常")
        case .archived: L10n.string("已归档")
        case .memorial: L10n.string("纪念")
        }
    }

    var symbol: String {
        switch self {
        case .active: "pawprint.fill"
        case .archived: "archivebox.fill"
        case .memorial: "heart.fill"
        }
    }

    var actionName: String {
        switch self {
        case .active: L10n.string("恢复")
        case .archived: L10n.string("归档")
        case .memorial: L10n.string("设为纪念")
        }
    }

    var isActive: Bool { self == .active }
}

enum RecordKind: String, Codable, CaseIterable, Sendable {
    case life
    case vaccine
    case internalDeworming
    case externalDeworming
    case bathGrooming
    case medicalVisit
    case medication
    case custom
    case feeding
    case waterChange
    case cageCleaning
    case birdBath
    case molting
    case wellnessObservation
    case droppingsObservation

    static let birdCareCases: [RecordKind] = [
        .feeding, .waterChange, .cageCleaning, .birdBath, .molting,
        .wellnessObservation, .droppingsObservation
    ]

    var isBirdCare: Bool { Self.birdCareCases.contains(self) }

    /// Older clients understand custom records, with the original category
    /// preserved in an optional marker by HealthRecord and ReminderItem.
    var legacyCompatibleKind: RecordKind {
        self == .life || isBirdCare ? .custom : self
    }

    var displayName: String {
        switch self {
        case .life: L10n.string("生活记录")
        case .vaccine: L10n.string("疫苗")
        case .internalDeworming: L10n.string("体内驱虫")
        case .externalDeworming: L10n.string("体外驱虫")
        case .bathGrooming: L10n.string("洗澡护理")
        case .medicalVisit: L10n.string("看病就医")
        case .medication: L10n.string("用药")
        case .custom: L10n.string("自定义")
        case .feeding: L10n.string("喂食")
        case .waterChange: L10n.string("更换饮水")
        case .cageCleaning: L10n.string("笼舍清洁")
        case .birdBath: L10n.string("洗浴")
        case .molting: L10n.string("换羽观察")
        case .wellnessObservation: L10n.string("食欲与精神")
        case .droppingsObservation: L10n.string("粪便观察")
        }
    }

    var symbol: String {
        switch self {
        case .life: "camera.fill"
        case .vaccine: "syringe.fill"
        case .internalDeworming, .externalDeworming: "shield.lefthalf.filled"
        case .bathGrooming: "sparkles"
        case .medicalVisit: "cross.case.fill"
        case .medication: "pills.fill"
        case .custom: "square.and.pencil"
        case .feeding: "carrot.fill"
        case .waterChange: "drop.fill"
        case .cageCleaning: "sparkles"
        case .birdBath: "shower.fill"
        case .molting: "bird.fill"
        case .wellnessObservation: "heart.text.square.fill"
        case .droppingsObservation: "magnifyingglass"
        }
    }

    var defaultTitle: String {
        switch self {
        case .life: L10n.string("生活记录")
        case .vaccine: L10n.string("疫苗接种")
        case .internalDeworming: L10n.string("体内驱虫")
        case .externalDeworming: L10n.string("体外驱虫")
        case .bathGrooming: L10n.string("洗澡护理")
        case .medicalVisit: ""
        case .medication: L10n.string("用药记录")
        case .custom: ""
        case .feeding, .waterChange, .cageCleaning, .birdBath, .molting,
             .wellnessObservation, .droppingsObservation: displayName
        }
    }

    /// A name for logging in two taps; every kind has one.
    var suggestedTitle: String { defaultTitle.isEmpty ? displayName : defaultTitle }

    var titlePrompt: String {
        switch self {
        case .life: L10n.string("记录今天的美好瞬间")
        case .vaccine: L10n.string("例如：狂犬疫苗")
        case .internalDeworming: L10n.string("例如：体内驱虫")
        case .externalDeworming: L10n.string("例如：体外驱虫")
        case .bathGrooming: L10n.string("例如：洗澡剪毛")
        case .medicalVisit: L10n.string("例如：拉肚子")
        case .medication: L10n.string("例如：服用益生菌")
        case .custom: L10n.string("简要概括这次记录")
        case .feeding: L10n.string("例如：早间喂食")
        case .waterChange: L10n.string("例如：更换清洁饮水")
        case .cageCleaning: L10n.string("例如：清洁笼底和食水碗")
        case .birdBath: L10n.string("例如：今日洗浴")
        case .molting: L10n.string("例如：记录换羽情况")
        case .wellnessObservation: L10n.string("例如：今天的食欲与精神")
        case .droppingsObservation: L10n.string("例如：记录粪便颜色与形态")
        }
    }

    static var healthCases: [RecordKind] {
        allCases.filter { $0 != .life && !$0.isBirdCare }
    }

    static func healthCases(for species: PetSpecies?, preserving historicalKind: RecordKind? = nil) -> [RecordKind] {
        var kinds = species == .bird
            ? birdCareCases + [.medicalVisit, .medication, .custom]
            : healthCases
        // An existing record must stay editable without silently changing its type.
        if let historicalKind, historicalKind != .life, !kinds.contains(historicalKind) {
            kinds.append(historicalKind)
        }
        return kinds
    }
}

enum ScheduleType: String, Codable, CaseIterable, Sendable {
    case oneOff
    case intervalDays
    case calendarMonths
    case calendarYears
    case preset
}

struct WeightEntry: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    var measuredAt: Date
    var kilograms: Double

    init(id: UUID = UUID(), measuredAt: Date, kilograms: Double) {
        self.id = id
        self.measuredAt = measuredAt
        self.kilograms = kilograms
    }
}

struct Pet: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    var name: String
    var species: PetSpecies
    var breed: String?
    var avatarSymbol: String
    var avatarData: Data?
    var avatarPresetID: String?
    var sex: PetSex?
    var birthday: Date?
    var weightKilograms: Double?
    /// Optional for backward-compatible decoding of older backups and family
    /// sharing snapshots that predate weight history support.
    var weightEntries: [WeightEntry]?
    /// Optional so older backups and family-sharing snapshots decode as active.
    var profileStatus: PetProfileStatus?

    private enum CodingKeys: String, CodingKey {
        case id, name, species, speciesCategory, breed, avatarSymbol, avatarData, avatarPresetID
        case sex, birthday, weightKilograms, weightEntries, profileStatus
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        let storedSpecies = try container.decode(PetSpecies.self, forKey: .species)
        let category = try container.decodeIfPresent(String.self, forKey: .speciesCategory)
        species = category == PetSpecies.bird.rawValue ? .bird : storedSpecies
        breed = try container.decodeIfPresent(String.self, forKey: .breed)
        avatarSymbol = try container.decodeIfPresent(String.self, forKey: .avatarSymbol) ?? species.avatarSymbol
        avatarData = try container.decodeIfPresent(Data.self, forKey: .avatarData)
        avatarPresetID = try container.decodeIfPresent(String.self, forKey: .avatarPresetID)
        sex = try container.decodeIfPresent(PetSex.self, forKey: .sex)
        birthday = try container.decodeIfPresent(Date.self, forKey: .birthday)
        weightKilograms = try container.decodeIfPresent(Double.self, forKey: .weightKilograms)
        weightEntries = try container.decodeIfPresent([WeightEntry].self, forKey: .weightEntries)
        profileStatus = try container.decodeIfPresent(PetProfileStatus.self, forKey: .profileStatus)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        // Older family-sharing clients can still read the entire payload.
        try container.encode(species == .bird ? PetSpecies.other : species, forKey: .species)
        if species == .bird {
            try container.encode(species.rawValue, forKey: .speciesCategory)
        }
        try container.encodeIfPresent(breed, forKey: .breed)
        try container.encode(avatarSymbol, forKey: .avatarSymbol)
        try container.encodeIfPresent(avatarData, forKey: .avatarData)
        try container.encodeIfPresent(avatarPresetID, forKey: .avatarPresetID)
        try container.encodeIfPresent(sex, forKey: .sex)
        try container.encodeIfPresent(birthday, forKey: .birthday)
        try container.encodeIfPresent(weightKilograms, forKey: .weightKilograms)
        try container.encodeIfPresent(weightEntries, forKey: .weightEntries)
        try container.encodeIfPresent(profileStatus, forKey: .profileStatus)
    }

    var resolvedProfileStatus: PetProfileStatus {
        profileStatus ?? .active
    }

    var isActiveProfile: Bool {
        resolvedProfileStatus.isActive
    }

    var sortedWeightEntries: [WeightEntry] {
        (weightEntries ?? []).sorted { $0.measuredAt < $1.measuredAt }
    }

    /// Whether everything but the weights is the same.
    func hasSameProfile(as other: Pet) -> Bool {
        var first = self
        var second = other
        first.weightEntries = nil
        first.weightKilograms = nil
        second.weightEntries = nil
        second.weightKilograms = nil
        return first == second
    }

    var localizedBreed: String? {
        breed.map(PetBreedCatalog.localizedName)
    }

    init(
        id: UUID,
        name: String,
        species: PetSpecies,
        breed: String? = nil,
        avatarSymbol: String? = nil,
        avatarData: Data? = nil,
        avatarPresetID: String? = nil,
        sex: PetSex? = nil,
        birthday: Date? = nil,
        weightKilograms: Double? = nil,
        weightEntries: [WeightEntry]? = nil,
        profileStatus: PetProfileStatus? = nil
    ) {
        self.id = id
        self.name = name
        self.species = species
        self.breed = breed
        self.avatarSymbol = avatarSymbol ?? species.avatarSymbol
        self.avatarData = avatarData
        self.avatarPresetID = avatarPresetID
        self.sex = sex
        self.birthday = birthday
        self.weightKilograms = weightKilograms
        self.weightEntries = weightEntries
        self.profileStatus = profileStatus
    }
}

struct HealthRecord: Identifiable, Hashable, Codable, Sendable {
    static let reminderCompletionNoteMarker = "zoji:system-note:reminder-completion:v1"

    let id: UUID
    let petID: UUID
    var kind: RecordKind
    var title: String
    var occurredAt: Date
    var providerName: String?
    /// Historical name retained for storage compatibility. The value is the
    /// smallest unit of `currencyCode` (for example cents for CNY/USD).
    var costCents: Int?
    var currencyCode: String? = nil
    /// Time zone in which the event date was entered. Optional so records from
    /// older backups and family-sharing payloads continue to decode.
    var timeZoneIdentifier: String? = TimeZone.autoupdatingCurrent.identifier
    var notes: String? = nil
    var attachments: [HealthRecordAttachment] = []

    private enum CodingKeys: String, CodingKey {
        case id
        case petID
        case kind
        case title
        case occurredAt
        case providerName
        case costCents
        case currencyCode
        case timeZoneIdentifier
        case notes
        case attachments
        case recordCategory
    }

    init(
        id: UUID,
        petID: UUID,
        kind: RecordKind,
        title: String,
        occurredAt: Date,
        providerName: String? = nil,
        costCents: Int? = nil,
        currencyCode: String? = nil,
        timeZoneIdentifier: String? = TimeZone.autoupdatingCurrent.identifier,
        notes: String? = nil,
        attachments: [HealthRecordAttachment] = []
    ) {
        self.id = id
        self.petID = petID
        self.kind = kind
        self.title = title
        self.occurredAt = occurredAt
        self.providerName = providerName
        self.costCents = costCents
        self.currencyCode = currencyCode
        self.timeZoneIdentifier = timeZoneIdentifier
        self.notes = notes
        self.attachments = attachments
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        petID = try container.decode(UUID.self, forKey: .petID)
        let storedKind = try container.decode(RecordKind.self, forKey: .kind)
        let category = try container.decodeIfPresent(String.self, forKey: .recordCategory)
        kind = category.flatMap(RecordKind.init(rawValue:)) ?? storedKind
        title = try container.decode(String.self, forKey: .title)
        occurredAt = try container.decode(Date.self, forKey: .occurredAt)
        providerName = try container.decodeIfPresent(String.self, forKey: .providerName)
        costCents = try container.decodeIfPresent(Int.self, forKey: .costCents)
        currencyCode = try container.decodeIfPresent(String.self, forKey: .currencyCode)
        timeZoneIdentifier = try container.decodeIfPresent(String.self, forKey: .timeZoneIdentifier)
        notes = try container.decodeIfPresent(String.self, forKey: .notes)
        attachments = try container.decodeIfPresent([HealthRecordAttachment].self, forKey: .attachments) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(petID, forKey: .petID)
        try container.encode(kind.legacyCompatibleKind, forKey: .kind)
        if kind.legacyCompatibleKind != kind {
            try container.encode(kind.rawValue, forKey: .recordCategory)
        }
        try container.encode(title, forKey: .title)
        try container.encode(occurredAt, forKey: .occurredAt)
        try container.encodeIfPresent(providerName, forKey: .providerName)
        try container.encodeIfPresent(costCents, forKey: .costCents)
        try container.encodeIfPresent(currencyCode, forKey: .currencyCode)
        try container.encodeIfPresent(timeZoneIdentifier, forKey: .timeZoneIdentifier)
        try container.encodeIfPresent(notes, forKey: .notes)
        try container.encode(attachments, forKey: .attachments)
    }

    var resolvedCurrencyCode: String {
        // Records created before currency support always stored Chinese yuan.
        guard let currencyCode else { return "CNY" }
        return RegionalFormat.validatedCurrencyCode(currencyCode) ?? "XXX"
    }

    /// A new date is picked in the zone the user is in now; an untouched one
    /// keeps the zone it was written in.
    func timeZone(afterMovingTo date: Date) -> String? {
        date == occurredAt ? timeZoneIdentifier : TimeZone.autoupdatingCurrent.identifier
    }

    /// Written by completing a reminder, in this version's words or an older one's.
    var hasGeneratedNotes: Bool {
        [Self.reminderCompletionNoteMarker, "由健康提醒完成后自动生成。", "由家庭共享提醒完成后自动生成。"]
            .contains(notes)
    }

    var localizedNotes: String? {
        hasGeneratedNotes ? L10n.string("由健康提醒完成后自动生成。") : notes
    }

    func occurrenceYear(fallbackCalendar: Calendar = .autoupdatingCurrent) -> Int {
        var calendar = fallbackCalendar
        if let timeZoneIdentifier,
           let timeZone = TimeZone(identifier: timeZoneIdentifier) {
            calendar.timeZone = timeZone
        }
        return calendar.component(.year, from: occurredAt)
    }
}

struct HealthRecordAttachment: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    var kind: HealthRecordAttachmentKind
    var data: Data
    var originalName: String
    var createdAt: Date

    init(
        id: UUID = UUID(),
        kind: HealthRecordAttachmentKind = .image,
        data: Data,
        originalName: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.data = data
        self.originalName = originalName ?? Self.defaultName(for: kind)
        self.createdAt = createdAt
    }

    /// Stored in Chinese for every user, so it is translated when shown.
    private static func defaultName(for kind: HealthRecordAttachmentKind) -> String {
        kind == .pdf ? "病例附件.pdf" : "病例图片.jpg"
    }

    /// The user's own file names are never translated.
    var displayName: String {
        originalName == Self.defaultName(for: kind) ? L10n.dynamic(originalName) : originalName
    }
}

enum HealthRecordAttachmentKind: String, Codable, Sendable {
    case image
    case pdf
}

enum HealthRecordAttachmentPolicy {
    static let maximumCount = 9
    static let maximumImageSourceBytes = 60_000_000
    static let maximumStoredImageBytes = 12_000_000
    static let preferredStoredImageBytes = 2_500_000
    static let maximumPDFBytes = 25_000_000
    static let maximumTotalBytes = 75_000_000
    static let maximumImageDimension = 2_048

    static func maximumBytes(for kind: HealthRecordAttachmentKind) -> Int {
        switch kind {
        case .image: maximumStoredImageBytes
        case .pdf: maximumPDFBytes
        }
    }

    static func validate(_ attachments: [HealthRecordAttachment]) throws {
        guard attachments.count <= maximumCount else {
            throw HealthRecordAttachmentValidationError.tooManyAttachments
        }

        var totalBytes = 0
        for attachment in attachments {
            guard !attachment.data.isEmpty else {
                throw HealthRecordAttachmentValidationError.emptyAttachment
            }
            guard attachment.data.count <= maximumBytes(for: attachment.kind) else {
                throw attachment.kind == .pdf
                    ? HealthRecordAttachmentValidationError.pdfTooLarge
                    : HealthRecordAttachmentValidationError.imageTooLarge
            }
            totalBytes += attachment.data.count
            guard totalBytes <= maximumTotalBytes else {
                throw HealthRecordAttachmentValidationError.totalTooLarge
            }
        }
    }

    static func validateAddition(
        kind: HealthRecordAttachmentKind,
        byteCount: Int,
        currentCount: Int,
        currentBytes: Int
    ) throws {
        guard currentCount < maximumCount else {
            throw HealthRecordAttachmentValidationError.tooManyAttachments
        }
        guard byteCount > 0 else {
            throw HealthRecordAttachmentValidationError.emptyAttachment
        }
        guard byteCount <= maximumBytes(for: kind) else {
            throw kind == .pdf
                ? HealthRecordAttachmentValidationError.pdfTooLarge
                : HealthRecordAttachmentValidationError.imageTooLarge
        }
        guard currentBytes <= maximumTotalBytes - byteCount else {
            throw HealthRecordAttachmentValidationError.totalTooLarge
        }
    }

    static func formattedByteCount(_ count: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
    }
}

enum HealthRecordAttachmentValidationError: LocalizedError, Equatable {
    case tooManyAttachments
    case emptyAttachment
    case imageSourceTooLarge
    case imageTooLarge
    case pdfTooLarge
    case totalTooLarge
    case unreadableImage
    case unreadablePDF

    var errorDescription: String? {
        switch self {
        case .tooManyAttachments:
            L10n.string("每条健康记录最多添加 9 个附件。")
        case .emptyAttachment:
            L10n.string("附件内容为空，请重新选择。")
        case .imageSourceTooLarge:
            L10n.string("原始图片超过 60 MB，请先在照片中裁剪或压缩。")
        case .imageTooLarge:
            L10n.string("图片处理后仍超过 12 MB，请换一张尺寸较小的图片。")
        case .pdfTooLarge:
            L10n.string("单个 PDF 不能超过 25 MB。")
        case .totalTooLarge:
            L10n.string("本条记录的附件总计不能超过 75 MB。")
        case .unreadableImage:
            L10n.string("无法读取这张图片，请重新选择。")
        case .unreadablePDF:
            L10n.string("无法读取这个 PDF，文件可能已损坏或受密码保护。")
        }
    }
}

struct ReminderItem: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    let petID: UUID
    var sourceRecordID: UUID?
    var title: String
    var kind: RecordKind
    var dueAt: Date
    var scheduleType: ScheduleType
    var intervalValue: Int?
    var advanceDays: [Int]
    var isEnabled: Bool
    var lastCompletedAt: Date?

    init(
        id: UUID,
        petID: UUID,
        sourceRecordID: UUID? = nil,
        title: String,
        kind: RecordKind,
        dueAt: Date,
        scheduleType: ScheduleType = .oneOff,
        intervalValue: Int? = nil,
        advanceDays: [Int] = [1, 0],
        isEnabled: Bool = true,
        lastCompletedAt: Date? = nil
    ) {
        self.id = id
        self.petID = petID
        self.sourceRecordID = sourceRecordID
        self.title = title
        self.kind = kind
        self.dueAt = dueAt
        self.scheduleType = scheduleType
        self.intervalValue = intervalValue
        self.advanceDays = advanceDays
        self.isEnabled = isEnabled
        self.lastCompletedAt = lastCompletedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, petID, sourceRecordID, title, kind, recordCategory, dueAt
        case scheduleType, intervalValue, advanceDays, isEnabled, lastCompletedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        petID = try container.decode(UUID.self, forKey: .petID)
        sourceRecordID = try container.decodeIfPresent(UUID.self, forKey: .sourceRecordID)
        title = try container.decode(String.self, forKey: .title)
        let storedKind = try container.decode(RecordKind.self, forKey: .kind)
        let category = try container.decodeIfPresent(String.self, forKey: .recordCategory)
        kind = category.flatMap(RecordKind.init(rawValue:)) ?? storedKind
        dueAt = try container.decode(Date.self, forKey: .dueAt)
        scheduleType = try container.decode(ScheduleType.self, forKey: .scheduleType)
        intervalValue = try container.decodeIfPresent(Int.self, forKey: .intervalValue)
        advanceDays = try container.decode([Int].self, forKey: .advanceDays)
        isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
        lastCompletedAt = try container.decodeIfPresent(Date.self, forKey: .lastCompletedAt)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(petID, forKey: .petID)
        try container.encodeIfPresent(sourceRecordID, forKey: .sourceRecordID)
        try container.encode(title, forKey: .title)
        try container.encode(kind.legacyCompatibleKind, forKey: .kind)
        if kind.legacyCompatibleKind != kind {
            try container.encode(kind.rawValue, forKey: .recordCategory)
        }
        try container.encode(dueAt, forKey: .dueAt)
        try container.encode(scheduleType, forKey: .scheduleType)
        try container.encodeIfPresent(intervalValue, forKey: .intervalValue)
        try container.encode(advanceDays, forKey: .advanceDays)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encodeIfPresent(lastCompletedAt, forKey: .lastCompletedAt)
    }

    var isCompleted: Bool {
        !isEnabled && lastCompletedAt != nil
    }

    /// Renaming a finished one-off must not make it due again; a new date does.
    func staysFinished(as newSchedule: ScheduleType, dueAt newDueAt: Date) -> Bool {
        isCompleted && scheduleType == .oneOff && newSchedule == .oneOff && newDueAt == dueAt
    }

    var isOverdue: Bool {
        isEnabled && dueAt < Calendar.current.startOfDay(for: Date())
    }

    /// Done for today: the row shows as completed instead of offering another
    /// circle, so tapping twice never records it twice. From tomorrow on it may
    /// be done again, even ahead of its date.
    func isCompletionLocked(
        at date: Date = Date(),
        calendar: Calendar = .current
    ) -> Bool {
        guard isEnabled else { return true }
        guard let lastCompletedAt, calendar.isDate(lastCompletedAt, inSameDayAs: date) else { return false }
        return calendar.startOfDay(for: dueAt) > calendar.startOfDay(for: date)
    }
}

enum CarePlanLifeStage: String, Codable, Sendable {
    case young
    case adult
    case all
}

struct CarePlanTemplateStep: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let title: String
    let kind: RecordKind
    let dayOffset: Int
    let scheduleType: ScheduleType
    let intervalValue: Int?
    let advanceDays: [Int]

    var localizedTitle: String { L10n.dynamic(title) }

    init(
        id: String,
        title: String,
        kind: RecordKind,
        dayOffset: Int = 0,
        scheduleType: ScheduleType = .oneOff,
        intervalValue: Int? = nil,
        advanceDays: [Int] = [1, 0]
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.dayOffset = dayOffset
        self.scheduleType = scheduleType
        self.intervalValue = intervalValue
        self.advanceDays = advanceDays
    }

    func dueDate(from startDate: Date, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: dayOffset, to: startDate) ?? startDate
    }

    var scheduleDescription: String {
        if dayOffset == 0, scheduleType == .oneOff {
            return L10n.string("首次计划日")
        }
        if scheduleType == .oneOff {
            return String(
                localized: "第 \(dayOffset + 1) 天",
                locale: L10n.locale
            )
        }
        return switch (scheduleType, intervalValue) {
        case (.intervalDays, let days?): String(localized: "每 \(days) 天", locale: L10n.locale)
        case (.calendarMonths, 1), (.preset, 1): L10n.string("每月")
        case (.calendarMonths, let months?), (.preset, let months?): String(localized: "每 \(months) 个月", locale: L10n.locale)
        case (.calendarYears, 1): L10n.string("每年")
        case (.calendarYears, let years?): String(localized: "每 \(years) 年", locale: L10n.locale)
        default: L10n.string("按计划重复")
        }
    }
}

struct CarePlanTemplate: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let title: String
    let summary: String
    let species: PetSpecies
    let lifeStage: CarePlanLifeStage
    let symbol: String
    let steps: [CarePlanTemplateStep]

    var localizedTitle: String { L10n.dynamic(title) }
    var localizedSummary: String { L10n.dynamic(summary) }
}

enum CarePlanTemplateCatalog {
    static let templates: [CarePlanTemplate] = [
        CarePlanTemplate(
            id: "cat-kitten-core-v1",
            title: "幼猫基础免疫",
            summary: "核心疫苗按 4 周间隔建立待办，并安排狂犬疫苗与首年加强评估。",
            species: .cat,
            lifeStage: .young,
            symbol: "syringe.fill",
            steps: [
                .init(id: "cat-core-1", title: "猫核心疫苗第 1 针", kind: .vaccine, advanceDays: [7, 1, 0]),
                .init(id: "cat-core-2", title: "猫核心疫苗第 2 针", kind: .vaccine, dayOffset: 28, advanceDays: [7, 1, 0]),
                .init(id: "cat-core-3", title: "猫核心疫苗第 3 针", kind: .vaccine, dayOffset: 56, advanceDays: [7, 1, 0]),
                .init(id: "cat-rabies-review", title: "狂犬疫苗评估", kind: .vaccine, dayOffset: 56, advanceDays: [7, 1, 0]),
                .init(id: "cat-first-booster", title: "首年免疫加强评估", kind: .vaccine, dayOffset: 365, advanceDays: [7, 1, 0])
            ]
        ),
        CarePlanTemplate(
            id: "cat-adult-review-v1",
            title: "成猫年度免疫评估",
            summary: "每年提醒复核核心疫苗、狂犬疫苗有效期和生活方式风险。",
            species: .cat,
            lifeStage: .adult,
            symbol: "calendar.badge.clock",
            steps: [
                .init(id: "cat-annual-review", title: "年度免疫评估", kind: .vaccine, scheduleType: .calendarYears, intervalValue: 1, advanceDays: [7, 1, 0]),
                .init(id: "cat-rabies-expiry", title: "核对狂犬疫苗有效期", kind: .vaccine, advanceDays: [7, 1, 0])
            ]
        ),
        CarePlanTemplate(
            id: "cat-deworming-v1",
            title: "猫咪常规驱虫",
            summary: "默认体内每 3 个月、体外每月；可生成后按产品和兽医建议调整。",
            species: .cat,
            lifeStage: .all,
            symbol: "shield.lefthalf.filled",
            steps: [
                .init(id: "cat-internal-deworming", title: "体内驱虫", kind: .internalDeworming, scheduleType: .calendarMonths, intervalValue: 3),
                .init(id: "cat-external-deworming", title: "体外驱虫", kind: .externalDeworming, scheduleType: .calendarMonths, intervalValue: 1)
            ]
        ),
        CarePlanTemplate(
            id: "dog-puppy-core-v1",
            title: "幼犬基础免疫",
            summary: "核心联苗按 4 周间隔建立待办，并安排狂犬疫苗与首年加强评估。",
            species: .dog,
            lifeStage: .young,
            symbol: "syringe.fill",
            steps: [
                .init(id: "dog-core-1", title: "犬核心联苗第 1 针", kind: .vaccine, advanceDays: [7, 1, 0]),
                .init(id: "dog-core-2", title: "犬核心联苗第 2 针", kind: .vaccine, dayOffset: 28, advanceDays: [7, 1, 0]),
                .init(id: "dog-core-3", title: "犬核心联苗第 3 针", kind: .vaccine, dayOffset: 56, advanceDays: [7, 1, 0]),
                .init(id: "dog-rabies-review", title: "狂犬疫苗评估", kind: .vaccine, dayOffset: 56, advanceDays: [7, 1, 0]),
                .init(id: "dog-first-booster", title: "首年免疫加强评估", kind: .vaccine, dayOffset: 365, advanceDays: [7, 1, 0])
            ]
        ),
        CarePlanTemplate(
            id: "dog-adult-review-v1",
            title: "成犬年度免疫评估",
            summary: "每年提醒复核核心疫苗、狂犬疫苗有效期及所在地区风险。",
            species: .dog,
            lifeStage: .adult,
            symbol: "calendar.badge.clock",
            steps: [
                .init(id: "dog-annual-review", title: "年度免疫评估", kind: .vaccine, scheduleType: .calendarYears, intervalValue: 1, advanceDays: [7, 1, 0]),
                .init(id: "dog-rabies-expiry", title: "核对狂犬疫苗有效期", kind: .vaccine, advanceDays: [7, 1, 0])
            ]
        ),
        CarePlanTemplate(
            id: "dog-deworming-v1",
            title: "狗狗常规驱虫",
            summary: "默认体内每 3 个月、体外每月；可生成后按产品和兽医建议调整。",
            species: .dog,
            lifeStage: .all,
            symbol: "shield.lefthalf.filled",
            steps: [
                .init(id: "dog-internal-deworming", title: "体内驱虫", kind: .internalDeworming, scheduleType: .calendarMonths, intervalValue: 3),
                .init(id: "dog-external-deworming", title: "体外驱虫", kind: .externalDeworming, scheduleType: .calendarMonths, intervalValue: 1)
            ]
        ),
        CarePlanTemplate(
            id: "bird-daily-care-v1",
            title: "鸟类日常照护",
            summary: "喂食、换水、清洁和状态观察，每项都可单独选择，创建后可调整时间与频率。",
            species: .bird,
            lifeStage: .all,
            symbol: "bird.fill",
            steps: [
                .init(id: "bird-feeding", title: "喂食", kind: .feeding, scheduleType: .intervalDays, intervalValue: 1, advanceDays: [0]),
                .init(id: "bird-water", title: "更换饮水", kind: .waterChange, scheduleType: .intervalDays, intervalValue: 1, advanceDays: [0]),
                .init(id: "bird-cleaning", title: "清洁食水碗与笼底", kind: .cageCleaning, scheduleType: .intervalDays, intervalValue: 1, advanceDays: [0]),
                .init(id: "bird-observation", title: "观察食欲、精神与粪便", kind: .wellnessObservation, scheduleType: .intervalDays, intervalValue: 1, advanceDays: [0])
            ]
        )
    ]

    static func templates(for species: PetSpecies) -> [CarePlanTemplate] {
        templates.filter { $0.species == species }
    }

    static func isRecommended(_ template: CarePlanTemplate, for pet: Pet, now: Date = Date()) -> Bool {
        guard template.lifeStage != .all else { return true }
        guard let birthday = pet.birthday,
              let ageInMonths = Calendar.current.dateComponents([.month], from: birthday, to: now).month else {
            return template.lifeStage == .young
        }
        return ageInMonths < 12 ? template.lifeStage == .young : template.lifeStage == .adult
    }

    static func suggestedStartDate(for pet: Pet, template: CarePlanTemplate, now: Date = Date()) -> Date {
        let calendar = Calendar.current
        let earliest = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        guard template.lifeStage == .young,
              let birthday = pet.birthday,
              let eightWeeksOld = calendar.date(byAdding: .day, value: 56, to: birthday),
              eightWeeksOld > earliest else {
            return earliest
        }
        return calendar.startOfDay(for: eightWeeksOld)
    }
}

enum HospitalDataSource: String, Codable, Sendable {
    case mapKit
    case amap

    var displayName: String {
        switch self {
        case .mapKit: L10n.string("Apple 地图")
        case .amap: L10n.string("高德地图")
        }
    }
}

struct HospitalSummary: Identifiable, Hashable, Codable, Sendable {
    let id: String
    var source: HospitalDataSource
    var name: String
    var address: String
    var latitude: Double
    var longitude: Double
    var distanceMeters: Int
    var phoneNumber: String?
    var websiteURL: String?
    var isFavorite: Bool

    init(
        id: String,
        source: HospitalDataSource = .mapKit,
        name: String,
        address: String,
        latitude: Double,
        longitude: Double,
        distanceMeters: Int,
        phoneNumber: String? = nil,
        websiteURL: String? = nil,
        isFavorite: Bool = false
    ) {
        self.id = id
        self.source = source
        self.name = name
        self.address = address
        self.latitude = latitude
        self.longitude = longitude
        self.distanceMeters = distanceMeters
        self.phoneNumber = phoneNumber
        self.websiteURL = websiteURL
        self.isFavorite = isFavorite
    }

    var distanceText: String {
        RegionalFormat.distanceString(fromMeters: Double(distanceMeters))
    }
}
