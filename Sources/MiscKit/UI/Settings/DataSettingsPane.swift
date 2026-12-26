import MiscKitCore
import SwiftUI

/// 全局页只放跨功能能力：用户内容整包备份与系统权限。
/// 功能专属配置（例如 OTP 备份）留在各自功能的管理页里，不再挂到这里。
struct DataSettingsPane: View {
    var body: some View {
        Form {
            Section(L10n.Settings.UserContent.section) {
                UserContentBackupSettingsContent()
            }
            Section(L10n.Settings.Tab.permissions) {
                PermissionsSettingsContent()
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}
