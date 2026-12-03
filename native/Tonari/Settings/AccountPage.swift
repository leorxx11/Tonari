import SwiftUI
import TonariCore

/// The page every signed-in service shares. Signed in: who it is, how full
/// the drive is, a note on how Tonari uses it, and signing out; the account
/// is read once a launch. 115's isn't read at all, to keep requests to what
/// browsing needs. Signed out: the service, what it is for, and the way in.
struct AccountPage<SignIn: View>: View {
    let title: String
    /// The service's icon in the asset catalog; DLsite has none.
    let logo: String?
    let signedIn: Bool
    let hasStorage: Bool
    let purpose: String
    var signedInNote: String?
    var signedOutNote: String?
    let profile: (() async throws -> AccountProfile)?
    let logout: () -> Void
    @ViewBuilder let signIn: () -> SignIn

    @State private var loaded: Result<AccountProfile, any Error>?

    var body: some View {
        List {
            if signedIn {
                Section {
                    if profile == nil {
                        hero(detail: "已登录")
                    } else {
                        header
                    }
                } footer: {
                    if !hasStorage, let signedInNote { note(signedInNote) }
                }
                .listRowBackground(Color.clear)
                if hasStorage {
                    Section {
                        StorageRow(storage: account?.storage)
                    } footer: {
                        if let signedInNote { Text(signedInNote) }
                    }
                }
                Section {
                    Button("退出登录", role: .destructive, action: logout)
                        .frame(maxWidth: .infinity)
                }
            } else {
                Section {
                    VStack(spacing: 10) {
                        hero(detail: purpose)
                        signIn()
                            .buttonStyle(CapsuleButtonStyle())
                            .padding(.top, 12)
                    }
                } footer: {
                    if let signedOutNote { note(signedOutNote) }
                }
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: signedIn) {
            loaded = AccountCache.profiles[title].map { .success($0) }
            guard signedIn, let profile, loaded == nil else { return }
            do {
                let account = try await profile()
                AccountCache.profiles[title] = account
                loaded = .success(account)
            } catch is CancellationError {
            } catch {
                loaded = .failure(error)
            }
        }
    }

    private var account: AccountProfile? {
        try? loaded?.get()
    }

    /// Loading shows placeholder text; a failure says why under the name.
    private var header: some View {
        let (name, detail) = switch loaded {
        case .success(let account): (account.name, account.detail)
        case .failure(let error): ("无法读取账号信息", error.localizedDescription)
        case nil: ("示例用户名", "正在读取")
        }
        return VStack(spacing: 4) {
            AsyncImage(url: account?.avatar) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Circle()
                    .fill(Color(.systemGray3))
                    .overlay {
                        Text(account.map { String($0.name.prefix(1)).uppercased() } ?? "")
                            .font(.system(size: 32, weight: .semibold))
                            .foregroundStyle(.white)
                    }
            }
            .frame(width: 76, height: 76)
            .clipShape(.circle)
            .overlay(alignment: .bottomTrailing) {
                if let logo {
                    ServiceLogo(name: logo, size: 26).offset(x: 4, y: 4)
                }
            }
            .padding(.bottom, 8)
            Text(name).font(.title2.bold())
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .redacted(reason: loaded == nil ? .placeholder : [])
    }

    /// The service itself, for a page that shows no account.
    private func hero(detail: String) -> some View {
        VStack(spacing: 10) {
            if let logo {
                ServiceLogo(name: logo, size: 76)
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 76))
                    .foregroundStyle(.secondary)
            }
            Text(title).font(.title2.bold())
            Text(detail)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private func note(_ text: String) -> some View {
        Text(text).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Each service's account as read this launch, by page title. Signing in or
/// out forgets it, since the next account may be someone else.
enum AccountCache {
    static var profiles: [String: AccountProfile] = [:]
}

/// Used of the quota, as the services themselves count it (1 TB = 1024 GB).
private struct StorageRow: View {
    let storage: AccountProfile.Storage?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent("存储空间", value: label)
            if let storage, let total = storage.total {
                ProgressView(value: Double(storage.used), total: Double(total)).tint(.primary)
            }
        }
    }

    private var label: String {
        guard let storage else { return "—" }
        let used = storage.used.formatted(.byteCount(style: .binary))
        return storage.total.map { "\(used) / \($0.formatted(.byteCount(style: .binary)))" } ?? "已用 \(used)"
    }
}

/// The monochrome sign-in button: only the seal carries color.
private struct CapsuleButtonStyle: ButtonStyle {
    func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Color(.systemBackground))
            .frame(width: 240, height: 50)
            .background(.primary, in: .capsule)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
