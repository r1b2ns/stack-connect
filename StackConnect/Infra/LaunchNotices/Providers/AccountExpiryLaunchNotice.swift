import Combine
import SwiftUI

/// Builds the account expiry sheet (`Modules/AccountExpirySheet`). The sheet
/// disables swipe-to-dismiss itself.
@MainActor
protocol AccountExpirySheetViewBuilding: AnyObject {
    /// - Parameters:
    ///   - isForced: DEBUG `-AccountExpiryForce`: analytics tags it.
    ///   - onClose: the sheet ended ("Not Now", or the re-import was handed to
    ///     the navigation): closes it.
    func makeAccountExpirySheet(subject: AccountExpirySubject, isForced: Bool,
                                onClose: @escaping () -> Void) -> AnyView
}

/// An imported account that expired or expires within 24 hours, as a launch
/// notice (it used to be two Home `.alert`s, shown on every Home load).
///
/// - **Level `required`:** an expired account is locked until its file is
///   re-imported, so it goes before the release notes and every promo, and
///   it doesn't use or spend their budgets. Expiring soon shares the level:
///   its window is at most 24 hours and it is shown once, so a lower level
///   (whose budget a release notes sheet could exclude for the launch) might
///   only get its turn once the account already expired.
/// - **Trigger `anyTime`:** asked at every evaluation (each activation, after
///   any other notice, after a successful foreground sync) and again when the
///   accounts change (`accountsDidChange`: import, re-import, delete).
/// - The rules are `AccountExpiryRules`: one expiry sheet per launch at most,
///   expired before expiring soon, expiring soon once per account and date.
@MainActor
final class AccountExpiryLaunchNotice: LaunchNoticeProviding {

    let id = "accountExpiry"
    let level = LaunchNoticeLevel.required
    let trigger = LaunchNoticeTrigger.anyTime
    weak var center: LaunchNoticeCenter?

    /// The account of the sheet on screen (or about to be). Kept after it
    /// closed, so the sheet's content stays drawn while it slides away.
    private(set) var presentedSubject: AccountExpirySubject?
    /// An expiry sheet was on screen in this launch.
    private(set) var hasShownThisLaunch = false

    private let fetchAccounts: () async -> [AccountModel]
    private let warnings: any AccountExpiryWarningStoring
    private let viewBuilder: any AccountExpirySheetViewBuilding
    private let forcedKind: AccountExpiryKind?
    private var accountChangesCancellable: AnyCancellable?

    /// - Parameters:
    ///   - fetchAccounts: every stored account.
    ///   - accountChanges: the accounts changed (`accountsDidChange`); `nil`
    ///     observes nothing.
    ///   - forcedKind: DEBUG `-AccountExpiryForce <kind>`.
    init(
        fetchAccounts: @escaping () async -> [AccountModel],
        warnings: any AccountExpiryWarningStoring,
        viewBuilder: any AccountExpirySheetViewBuilding,
        accountChanges: AnyPublisher<Void, Never>? = nil,
        forcedKind: AccountExpiryKind? = nil
    ) {
        self.fetchAccounts = fetchAccounts
        self.warnings = warnings
        self.viewBuilder = viewBuilder
        self.forcedKind = forcedKind
        accountChangesCancellable = accountChanges?.sink { [weak self] in
            self?.center?.setNeedsEvaluation()
        }
    }

    func candidate(context: LaunchNoticeContext) async -> LaunchNotice? {
        guard !hasShownThisLaunch else { return nil }
        let accounts = await fetchAccounts()
        guard context.isReady() else {
            // Something took the screen while the accounts were read: ask
            // again once it is free (the center probes the scene meanwhile).
            center?.setNeedsEvaluation()
            return nil
        }
        let subject: AccountExpirySubject?
        if let forcedKind {
            subject = AccountExpiryRules.forcedSubject(in: accounts, kind: forcedKind)
        } else {
            warnings.prune(keeping: Set(accounts.map(\.id)))
            subject = AccountExpiryRules.subject(in: accounts, hasShownThisLaunch: hasShownThisLaunch) { [warnings] id, date in
                warnings.wasWarned(accountId: id, expirationDate: date)
            }
        }
        guard let subject else { return nil }
        presentedSubject = subject
        return LaunchNotice(providerId: id, level: level, presentation: .sheet)
    }

    func didPresent(_ notice: LaunchNotice) {
        guard let subject = presentedSubject else { return }
        hasShownThisLaunch = true
        Log.print.info("[AccountExpiry] Showing the \(subject.kind.rawValue, privacy: .public) sheet")
        // A forced DEBUG presentation records nothing.
        if forcedKind == nil, subject.kind == .expiringSoon, let date = subject.expirationDate {
            warnings.markWarned(accountId: subject.accountId, expirationDate: date)
        }
    }

    func didFinish(_ notice: LaunchNotice, outcome: LaunchNoticeOutcome) {
        // A sheet that lost its slot before presenting is asked again later
        // (`hasShownThisLaunch` is only set once on screen).
        if !hasShownThisLaunch {
            presentedSubject = nil
        }
    }

    func makeView(for notice: LaunchNotice, finish: @escaping (LaunchNoticeOutcome) -> Void) -> AnyView {
        guard let subject = presentedSubject else { return AnyView(EmptyView()) }
        return viewBuilder.makeAccountExpirySheet(subject: subject, isForced: forcedKind != nil) {
            finish(.finished)
        }
    }
}
