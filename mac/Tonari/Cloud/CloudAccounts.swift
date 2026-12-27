import Observation
import TonariCore

/// Who is signed in, shared by the pages of the main window and the settings
/// window. Read when first asked for: after an update the system wants the
/// login password before the keychain can be read.
@Observable
final class CloudAccounts {
    private(set) var states: [RemoteAccount: RemoteLoginState] = [:]

    func refresh(_ account: RemoteAccount) {
        states[account] = account.loginState
    }

    /// Shows the sign-in page over a login the service no longer honours.
    func signInAgain(_ account: RemoteAccount) {
        states[account] = .loggedOut
    }

    func signOut(_ account: RemoteAccount) {
        account.forgetLogin()
        refresh(account)
    }
}
