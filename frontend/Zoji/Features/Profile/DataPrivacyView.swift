import SwiftUI
import UniformTypeIdentifiers

struct DataPrivacyView: View {
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @Environment(\.appColorTheme) private var theme
    @State private var backupDocument: ZojiBackupDocument?
    @State private var isExportingBackup = false
    @State private var isPreparingBackup = false
    @State private var isImportingBackup = false
    @State private var backupMessage: String?
    @State private var backupMessageIsError = false
    @State private var legalDocument: LegalDocument?
    @State private var isAMapPrivacyPresented = false
    @AppStorage(AMapPrivacyConsent.storageKey) private var amapPrivacyStatusRaw = AMapPrivacyConsent.Status.undetermined.rawValue

    var body: some View {
        List {
            Section("数据保存") {
                privacyRow(
                    title: "本地优先",
                    detail: "无需注册爪记账号。新增和修改会先写入当前设备，即使暂时没有网络也能使用。",
                    symbol: "iphone"
                )
                privacyRow(
                    title: "私有 iCloud",
                    detail: "启用后由 Apple 在同一 Apple 账号的设备间同步，数据不会进入公开数据库。",
                    symbol: "icloud.fill"
                )
                privacyRow(
                    title: "家庭共享",
                    detail: "只有接受邀请的成员才能访问指定宠物；拥有者可以撤销成员权限。",
                    symbol: "person.2.fill"
                )
            }

            Section("设备能力") {
                privacyRow(
                    title: "通知",
                    detail: "提醒规则可以同步，通知由每台设备分别安排。家人共享的宠物，可以在共享详情里打开或关掉通知。",
                    symbol: "bell.fill"
                )
                privacyRow(
                    title: "病例识别",
                    detail: "图片文字识别优先在设备端通过 Apple Vision 完成。",
                    symbol: "doc.text.viewfinder"
                )
                privacyRow(
                    title: "附近医院",
                    detail: "仅在使用医院功能时，把必要的位置范围交给地图服务查询。",
                    symbol: "location.fill"
                )
            }

            Section {
                Button {
                    prepareBackup()
                } label: {
                    if isPreparingBackup {
                        Label("正在准备完整备份…", systemImage: "hourglass")
                    } else {
                        Label("导出完整备份", systemImage: "square.and.arrow.up.fill")
                    }
                }
                .disabled(store.pets.isEmpty || isPreparingBackup)

                Button {
                    isImportingBackup = true
                } label: {
                    Label("从文件恢复备份", systemImage: "square.and.arrow.down.fill")
                }
            } header: {
                Text("手动备份")
            } footer: {
                Text("备份包含宠物、健康记录、提醒以及图片/PDF。恢复采用合并方式：相同数据会更新，当前设备独有的数据不会被删除。请妥善保管备份文件。")
            }

            Section(LegalCopy.text("政策与服务", "Policies and Services")) {
                Button {
                    legalDocument = .privacyPolicy
                } label: {
                    Label(LegalCopy.text("隐私政策", "Privacy Policy"), systemImage: "hand.raised.fill")
                }

                Button {
                    legalDocument = .termsOfUse
                } label: {
                    Label(LegalCopy.text("用户协议", "Terms of Use"), systemImage: "doc.text.fill")
                }

                if AMapPrivacyConsent.Status(rawValue: amapPrivacyStatusRaw) != .undetermined {
                    Button {
                        isAMapPrivacyPresented = true
                    } label: {
                        HStack {
                            Label(LegalCopy.text("高德医院搜索", "AMap Hospital Search"), systemImage: "map.fill")
                            Spacer()
                            Text(amapPrivacyStatusRaw == AMapPrivacyConsent.Status.agreed.rawValue
                                 ? LegalCopy.text("已启用", "Enabled")
                                 : LegalCopy.text("未启用", "Disabled"))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

        }
        .scrollContentBackground(.hidden)
        .background(theme.background)
        .navigationTitle("数据与隐私")
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(
            isPresented: $isExportingBackup,
            document: backupDocument,
            contentType: .json,
            defaultFilename: backupFilename
        ) { result in
            switch result {
            case .success:
                showBackupMessage(L10n.string("完整备份已导出。"), isError: false)
            case .failure(let error):
                showBackupMessage(L10n.string("导出失败：\(error.localizedDescription)"), isError: true)
            }
        }
        .fileImporter(
            isPresented: $isImportingBackup,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let url = urls.first else {
                if case .failure(let error) = result {
                    showBackupMessage(L10n.string("无法选择备份：\(error.localizedDescription)"), isError: true)
                }
                return
            }
            importBackup(from: url)
        }
        .alert(
            backupMessageIsError ? "备份操作失败" : "备份操作完成",
            isPresented: Binding(
                get: { backupMessage != nil },
                set: { if !$0 { backupMessage = nil } }
            )
        ) {
            Button("知道了", role: .cancel) { backupMessage = nil }
        } message: {
            Text(backupMessage ?? "")
        }
        .sheet(item: $legalDocument) { document in
            LegalDocumentView(document: document)
        }
        .sheet(isPresented: $isAMapPrivacyPresented) {
            AMapPrivacyConsentView {
                amapPrivacyStatusRaw = AMapPrivacyConsent.Status.agreed.rawValue
            } onDecline: {
                amapPrivacyStatusRaw = AMapPrivacyConsent.Status.declined.rawValue
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
    }

    private var backupFilename: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let date = formatter.string(from: Date())
        return L10n.usesEnglish
            ? "Zoji-Full-Backup-\(date)"
            : "爪记完整备份-\(date)"
    }

    private func prepareBackup() {
        guard !isPreparingBackup else { return }
        isPreparingBackup = true
        Task { @MainActor in
            defer { isPreparingBackup = false }
            do {
                let archive = try await store.makeBackupArchive()
                backupDocument = ZojiBackupDocument(archive: archive)
                isExportingBackup = true
            } catch {
                showBackupMessage(L10n.string("导出失败：\(error.localizedDescription)"), isError: true)
            }
        }
    }

    private func importBackup(from url: URL) {
        Task { @MainActor in
            let didAccess = url.startAccessingSecurityScopedResource()
            defer {
                if didAccess { url.stopAccessingSecurityScopedResource() }
            }

            do {
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                let archive = try ZojiBackupDocument.decode(data)
                try await store.importBackupArchive(archive)
                showBackupMessage(
                    L10n.string("已合并恢复 \(archive.pets.count) 只宠物、\(archive.records.count) 条记录和 \(archive.reminders.count) 个提醒。"),
                    isError: false
                )
                // Sends what was restored to the family, before another device
                // of the owner sees it as deleted.
                await store.reloadPersistedAndFamilyData(using: familyStore)
            } catch {
                showBackupMessage(L10n.string("恢复失败：\(error.localizedDescription)"), isError: true)
            }
        }
    }

    private func showBackupMessage(_ message: String, isError: Bool) {
        backupMessageIsError = isError
        backupMessage = message
    }

    private func privacyRow(title: String, detail: String, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: symbol)
                .foregroundStyle(theme.accent)
                .frame(width: 28, height: 28)
                .background(theme.accentSoft, in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.dynamic(title))
                    .font(.subheadline.weight(.semibold))
                Text(L10n.dynamic(detail))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }
}
