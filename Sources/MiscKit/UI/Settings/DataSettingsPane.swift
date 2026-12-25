import MiscKitCore
import SwiftUI

/// 数据安全与系统授权集中管理；功能开关不再决定用户能否导出既有数据。
struct DataSettingsPane: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section(L10n.Settings.UserContent.section) {
                UserContentBackupSettingsContent()
            }
            Section(L10n.OTP.Backup.title) {
                OTPBackupSettingsContent(settings: settings)
            }
            Section(L10n.Settings.Tab.permissions) {
                PermissionsSettingsContent()
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}
