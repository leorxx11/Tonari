import SwiftUI

/// The cloud drive accounts by their own icons, each opening its sign-in
/// page. WebDAV servers aren't accounts and keep their own settings row.
struct CloudDrivesView: View {
    var body: some View {
        List(RemoteAccount.allCases) { account in
            NavigationLink(value: account.settingsRoute) {
                Label {
                    Text(account.name)
                } icon: {
                    ServiceLogo(name: account.logo, size: 29)
                }
            }
        }
        .navigationTitle("网盘")
        .navigationBarTitleDisplayMode(.inline)
    }
}
