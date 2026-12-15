import SwiftUI

// The examples of the push pages (prototype `push/Main.dc.html`:
// `profileData()`, `otherProfile()`, `richCatalog()`; plan U10): every
// notification is available to every profile, the profile only picks the
// example that sells the plan and which alerts start on. Names (Checkout,
// checkout-ios, ana) are invented demo data, kept verbatim in every language.

// MARK: - Example notification

/// A notification as the lock screen shows it: `{tile} title / body`.
struct PushExampleNotification: Equatable {
    let monogram: String
    let color: Color
    let title: String
    let body: String
}

// MARK: - Live Activity

/// The Live Activity the intro plays before its notification.
enum PushLiveExample: String, Equatable, Sendable {
    /// A GitHub Actions run, step by step, until it succeeds.
    case ci
    /// App Review, from Waiting for Review to Approved.
    case review
}

/// One frame of the example Live Activity.
struct PushLiveActivityFrame: Equatable {
    let monogram: String
    let iconBackground: Color
    let iconForeground: Color
    let title: String
    let subtitle: String
    let status: String
    let statusColor: Color
    /// Still running: the status pulses (unless Reduce Motion is on).
    let isPulsing: Bool
    /// 0...1.
    let progress: Double
    let step: String
    let elapsed: String
}

// MARK: - Rich notification

/// What a notification shows once pressed (prototype `RichNotifications`).
enum PushRichExample: String, CaseIterable, Equatable, Sendable {
    case approved
    case review
    case build
    case testFlight
    case subscription
}

// MARK: - Intro example

/// The first page for a profile: copy, Live Activity, notification and its
/// expanded form.
struct PushIntroExample: Equatable {
    let title: String
    let body: String
    let foot: String
    /// VoiceOver: what the animation shows.
    let accessibilityLabel: String
    let live: PushLiveExample?
    let notification: PushExampleNotification
    let rich: PushRichExample
}

enum PushOnboardingCatalog {

    // MARK: Intro

    /// The example of the first page: by profile; Other, which has no role
    /// to go by, follows the accounts connected in the onboarding.
    static func intro(for context: PushOnboardingContext) -> PushIntroExample {
        switch context.profile {
        case .developer:
            return PushIntroExample(
                title: Copy.pipelinesTitle,
                body: String(localized: "push.onb.intro.developer.body", defaultValue: "Runs update by themselves until they finish, and alerts arrive when your app moves forward.",
                             comment: "Onboarding push page 1, Developer profile: body under the title."),
                foot: Copy.ciFoot,
                accessibilityLabel: String(localized: "push.onb.intro.developer.a11y", defaultValue: "Example: a GitHub Actions run updates on the Lock Screen, then an alert says Checkout 2.4 was approved and opens with Release Now.",
                                           comment: "Onboarding push page 1, Developer profile: VoiceOver description of the lock-screen animation. Checkout is an invented app name."),
                live: .ci, notification: Notifications.approved, rich: .approved)
        case .support:
            return PushIntroExample(
                title: String(localized: "push.onb.intro.support.title", defaultValue: "Answer reviews the moment they arrive",
                              comment: "Onboarding push page 1, Customer Support profile: title."),
                body: String(localized: "push.onb.intro.support.body", defaultValue: "Every new review on your apps, with the full text, and a reply right from the notification.",
                             comment: "Onboarding push page 1, Customer Support profile: body."),
                foot: String(localized: "push.onb.intro.support.foot", defaultValue: "App Store reviews by country. Google Play reviews are checked in the background.",
                             comment: "Onboarding push page 1, Customer Support profile: footnote under the lock-screen example."),
                accessibilityLabel: String(localized: "push.onb.intro.support.a11y", defaultValue: "Example: a 2-star review notification arrives and opens with the full text and a Reply field.",
                                           comment: "Onboarding push page 1, Customer Support profile: VoiceOver description of the lock-screen animation."),
                live: nil, notification: Notifications.lowReview, rich: .review)
        case .marketing:
            return PushIntroExample(
                title: String(localized: "push.onb.intro.marketing.title", defaultValue: "See every subscription and review as it happens",
                              comment: "Onboarding push page 1, Marketing profile: title."),
                body: String(localized: "push.onb.intro.marketing.body", defaultValue: "New subscriptions, refunds and reviews, from every app you follow.",
                             comment: "Onboarding push page 1, Marketing profile: body."),
                foot: String(localized: "push.onb.intro.marketing.foot", defaultValue: "Revenue alerts for App Store and Google Play.",
                             comment: "Onboarding push page 1, Marketing profile: footnote under the lock-screen example."),
                accessibilityLabel: String(localized: "push.onb.intro.marketing.a11y", defaultValue: "Example: a new yearly subscription notification arrives and opens with today’s totals.",
                                           comment: "Onboarding push page 1, Marketing profile: VoiceOver description of the lock-screen animation."),
                live: nil, notification: Notifications.subscription, rich: .subscription)
        case .manager:
            return PushIntroExample(
                title: String(localized: "push.onb.intro.manager.title", defaultValue: "Follow App Review live, from submission to release",
                              comment: "Onboarding push page 1, Manager profile: title."),
                body: String(localized: "push.onb.intro.manager.body", defaultValue: "The review status stays on your Lock Screen, and you can release the moment it’s approved.",
                             comment: "Onboarding push page 1, Manager profile: body."),
                foot: String(localized: "push.onb.intro.manager.foot", defaultValue: "App Store Connect and TestFlight. iOS 17.2 or later.",
                             comment: "Onboarding push page 1, Manager profile: footnote under the lock-screen example."),
                accessibilityLabel: String(localized: "push.onb.intro.manager.a11y", defaultValue: "Example: App Review moves from Waiting for Review to Approved on the Lock Screen, then the approval alert opens with Release Now.",
                                           comment: "Onboarding push page 1, Manager profile: VoiceOver description of the lock-screen animation."),
                live: .review, notification: Notifications.approved, rich: .approved)
        case .admin:
            return PushIntroExample(
                title: String(localized: "push.onb.intro.admin.title", defaultValue: "Approvals, refunds and billing, as they happen",
                              comment: "Onboarding push page 1, Admin profile: title."),
                body: String(localized: "push.onb.intro.admin.body", defaultValue: "Follow App Review live and hear about refunds and billing problems right away.",
                             comment: "Onboarding push page 1, Admin profile: body."),
                foot: String(localized: "push.onb.intro.admin.foot", defaultValue: "App Store Connect, Google Play and revenue alerts.",
                             comment: "Onboarding push page 1, Admin profile: footnote under the lock-screen example."),
                accessibilityLabel: String(localized: "push.onb.intro.admin.a11y", defaultValue: "Example: App Review moves to Approved on the Lock Screen, then the approval alert opens with Release Now.",
                                           comment: "Onboarding push page 1, Admin profile: VoiceOver description of the lock-screen animation."),
                live: .review, notification: Notifications.approved, rich: .approved)
        case .other:
            return otherIntro(connected: context.connected)
        }
    }

    /// Other: no role to go by, so the example follows the accounts
    /// connected in the onboarding (prototype `otherProfile()`).
    private static func otherIntro(connected: PushConnectedAccounts) -> PushIntroExample {
        switch connected {
        case .code:
            return PushIntroExample(
                title: Copy.pipelinesTitle,
                body: String(localized: "push.onb.intro.code.body", defaultValue: "Runs update by themselves until they finish, and you hear about failures right away.",
                             comment: "Onboarding push page 1, Other profile with only code hosts connected: body."),
                foot: Copy.ciFoot,
                accessibilityLabel: String(localized: "push.onb.intro.code.a11y", defaultValue: "Example: a GitHub Actions run updates on the Lock Screen, then a failed build alert opens with the failing tests and Re-run.",
                                           comment: "Onboarding push page 1, Other profile with only code hosts: VoiceOver description of the lock-screen animation."),
                live: .ci, notification: Notifications.buildFailed, rich: .build)
        case .both:
            return PushIntroExample(
                title: String(localized: "push.onb.intro.both.title", defaultValue: "Know the moment your app moves forward",
                              comment: "Onboarding push page 1, Other profile with stores and code hosts connected: title."),
                body: String(localized: "push.onb.intro.both.body", defaultValue: "Approvals, builds and reviews from every account you connected.",
                             comment: "Onboarding push page 1, Other profile with stores and code hosts: body."),
                foot: Copy.pickAfterSubscribing,
                accessibilityLabel: String(localized: "push.onb.intro.both.a11y", defaultValue: "Example: an alert says Checkout 2.4 was approved and opens with Release Now.",
                                           comment: "Onboarding push page 1, Other profile with stores and code hosts: VoiceOver description of the lock-screen animation."),
                live: nil, notification: Notifications.approved, rich: .approved)
        case .stores:
            return PushIntroExample(
                title: String(localized: "push.onb.intro.stores.title", defaultValue: "Know the moment something happens",
                              comment: "Onboarding push page 1, Other profile with only stores (or nothing) connected: title."),
                body: String(localized: "push.onb.intro.stores.body", defaultValue: "Reviews, approvals and builds from every app you connected.",
                             comment: "Onboarding push page 1, Other profile with only stores: body."),
                foot: Copy.pickAfterSubscribing,
                accessibilityLabel: String(localized: "push.onb.intro.stores.a11y", defaultValue: "Example: a review notification arrives and opens with the full text and a Reply field.",
                                           comment: "Onboarding push page 1, Other profile with only stores: VoiceOver description of the lock-screen animation."),
                live: nil, notification: Notifications.lowReview, rich: .review)
        }
    }

    // MARK: Live Activity frames

    /// The CI run's steps (prototype `names`).
    private static var ciStepNames: [String] {
        [
            String(localized: "push.onb.live.ci.step.checkout", defaultValue: "Checkout", comment: "Onboarding push example Live Activity: name of the CI step that checks out the code (git checkout)."),
            String(localized: "push.onb.live.ci.step.dependencies", defaultValue: "Install dependencies", comment: "Onboarding push example Live Activity: name of a CI step."),
            String(localized: "push.onb.live.ci.step.unitTests", defaultValue: "Unit tests", comment: "Onboarding push example Live Activity: name of a CI step."),
            String(localized: "push.onb.live.ci.step.uiTests", defaultValue: "UI tests", comment: "Onboarding push example Live Activity: name of a CI step."),
            String(localized: "push.onb.live.ci.step.archive", defaultValue: "Archive", comment: "Onboarding push example Live Activity: name of the CI step that archives the app build.")
        ]
    }

    /// The Live Activity at `tick` of the intro's loop.
    static func liveFrame(_ live: PushLiveExample, tick: Int) -> PushLiveActivityFrame {
        switch live {
        case .ci:
            let seconds = [0, 8, 35, 82, 128, 170, 182][min(max(tick, 0), 6)]
            let isDone = tick >= 6
            let step = min(max(tick - 1, 0), 4)
            let status: String
            if isDone {
                status = String(localized: "push.onb.live.ci.succeeded", defaultValue: "Succeeded", comment: "Onboarding push example Live Activity: status of a CI run that passed.")
            } else if tick <= 1 {
                status = String(localized: "push.onb.live.ci.started", defaultValue: "Started", comment: "Onboarding push example Live Activity: status of a CI run that just started.")
            } else {
                status = String(localized: "push.onb.live.ci.running", defaultValue: "Running", comment: "Onboarding push example Live Activity: status of a CI run in progress.")
            }
            let stepText = isDone
                ? String(localized: "push.onb.live.ci.allPassed", defaultValue: "All 5 steps passed", comment: "Onboarding push example Live Activity: the CI run finished.")
                : String(localized: "push.onb.live.ci.step", defaultValue: "Step \(step + 1) of 5 · \(ciStepNames[step])",
                         comment: "Onboarding push example Live Activity: the current CI step. Arguments: step number, step name.")
            return PushLiveActivityFrame(
                monogram: "GH", iconBackground: .white, iconForeground: .pushHex(0x24292F),
                title: "checkout-ios · Build & Test",
                subtitle: String(localized: "push.onb.live.ci.subtitle", defaultValue: "main · #812 · by ana",
                                 comment: "Onboarding push example Live Activity: branch, run number and who started it. 'main' (a branch) and 'ana' (a person) stay as they are."),
                status: status, statusColor: isDone ? .pushHex(0x30D158) : .pushHex(0xFFB340), isPulsing: !isDone,
                progress: isDone ? 1 : (Double(step) + (tick > 0 ? 0.5 : 0)) / 5,
                step: stepText,
                elapsed: Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .narrow,
                                                                    zeroValueUnits: .show(length: 1))))
        case .review:
            let stage = tick <= 2 ? 0 : (tick <= 5 ? 1 : 2)
            let statuses = [
                String(localized: "push.onb.live.review.waiting", defaultValue: "Waiting for Review", comment: "Onboarding push example Live Activity: App Store review status (Apple's wording)."),
                String(localized: "push.onb.live.review.inReview", defaultValue: "In Review", comment: "Onboarding push example Live Activity: App Store review status (Apple's wording)."),
                String(localized: "push.onb.live.review.approved", defaultValue: "Approved", comment: "Onboarding push example Live Activity: the app version was approved by App Review.")
            ]
            let steps = [
                String(localized: "push.onb.live.review.submitted", defaultValue: "Submitted 2h ago", comment: "Onboarding push example Live Activity: when the version was submitted for review."),
                String(localized: "push.onb.live.review.inReviewFor", defaultValue: "In review for 14 min", comment: "Onboarding push example Live Activity: how long the review has been running."),
                String(localized: "push.onb.live.review.ready", defaultValue: "Ready for Distribution", comment: "Onboarding push example Live Activity: App Store status after approval (Apple's wording).")
            ]
            return PushLiveActivityFrame(
                monogram: "AS", iconBackground: .pushHex(0x0062CC), iconForeground: .white,
                title: String(localized: "push.onb.live.review.title", defaultValue: "Checkout 2.4 · App Review",
                              comment: "Onboarding push example Live Activity: app name and version, then 'App Review'. Checkout is an invented app name."),
                subtitle: String(localized: "push.onb.live.review.subtitle", defaultValue: "iOS · build 512", comment: "Onboarding push example Live Activity: platform and build number."),
                status: statuses[stage], statusColor: stage == 2 ? .pushHex(0x30D158) : .pushHex(0x64D2FF), isPulsing: stage != 2,
                progress: [0.2, 0.6, 1][stage], step: steps[stage], elapsed: "")
        }
    }

    // MARK: Rich notifications

    /// The expanded notification (prototype `richCatalog()`).
    static func rich(_ example: PushRichExample) -> StackRichNotificationContent {
        switch example {
        case .approved:
            return StackRichNotificationContent(
                monogram: "AS", color: .pushHex(0x0062CC), app: "App Store Connect",
                title: Copy.approvedTitle,
                meta: [
                    .init(key: Copy.version, value: "2.4 (512)"),
                    .init(key: String(localized: "push.onb.rich.release", defaultValue: "Release", comment: "Example rich notification: row label of how the version is released."),
                          value: String(localized: "push.onb.rich.manual", defaultValue: "Manual", comment: "Example rich notification: the version is released manually (App Store Connect wording).")),
                    .init(key: String(localized: "push.onb.rich.reviewed", defaultValue: "Reviewed", comment: "Example rich notification: row label of how long App Review took."),
                          value: String(localized: "push.onb.rich.reviewedIn", defaultValue: "in 14 min", comment: "Example rich notification: App Review took 14 minutes."))
                ],
                actions: [
                    .init(title: String(localized: "push.onb.rich.releaseNow", defaultValue: "Release Now", comment: "Example rich notification action: releases the approved version."),
                          hint: String(localized: "push.onb.rich.requiresFaceID", defaultValue: "Requires Face ID", comment: "Example rich notification: the action asks for Face ID first.")),
                    .init(title: String(localized: "push.onb.rich.remind", defaultValue: "Remind Me in 1 Hour", comment: "Example rich notification action.")),
                    .init(title: Copy.openInApp)
                ])
        case .review:
            return StackRichNotificationContent(
                monogram: "★", color: .pushHex(0xC2410C),
                app: String(localized: "push.onb.rich.review.app", defaultValue: "Checkout · App Store · Brazil",
                            comment: "Example rich notification: app name, store and the reviewer's country. Checkout is an invented app name."),
                title: "“Trava na compra”", stars: "★★☆☆☆",
                quote: "O app trava ao finalizar a compra com Pix. Já reinstalei duas vezes.",
                meta: [
                    .init(key: Copy.version, value: "2.4"),
                    .init(key: String(localized: "push.onb.rich.reviewer", defaultValue: "Reviewer", comment: "Example rich notification: row label of the reviewer's nickname."), value: "mariana.s")
                ],
                actions: [
                    .init(title: String(localized: "push.onb.rich.reply", defaultValue: "Reply…", comment: "Example rich notification action: answer the review."),
                          hint: String(localized: "push.onb.rich.opensTextField", defaultValue: "Opens a text field", comment: "Example rich notification: what the Reply action does.")),
                    .init(title: Copy.openInApp)
                ])
        case .build:
            return StackRichNotificationContent(
                monogram: "GH", color: .pushHex(0x24292F), app: "GitHub Actions · loyalty-android",
                title: Copy.buildFailedTitle,
                log: [
                    .init(text: "▸ Unit tests", tone: .plain),
                    .init(text: "✕ CartTotalTest.discountRounding", tone: .failure),
                    .init(text: "  expected 9.99, got 9.98", tone: .secondary),
                    .init(text: String(localized: "push.onb.rich.moreFailures", defaultValue: "✕ 2 more failures", comment: "Example rich notification: a CI log line counting the other failing tests."), tone: .failure)
                ],
                meta: [.init(key: String(localized: "push.onb.rich.commit", defaultValue: "Commit", comment: "Example rich notification: row label of the git commit."),
                             value: String(localized: "push.onb.rich.commitBy", defaultValue: "a1f3c9e · by joão", comment: "Example rich notification: commit hash and its author. 'joão' is an invented person: keep it."))],
                actions: [
                    .init(title: String(localized: "push.onb.rich.rerun", defaultValue: "Re-run Failed Jobs", comment: "Example rich notification action: runs the failed CI jobs again.")),
                    .init(title: String(localized: "push.onb.rich.openRun", defaultValue: "Open Run", comment: "Example rich notification action: opens the CI run.")),
                    .init(title: String(localized: "push.onb.rich.mute", defaultValue: "Mute This Workflow", comment: "Example rich notification action: stops alerts for this CI workflow."), isDestructive: true)
                ])
        case .testFlight:
            return StackRichNotificationContent(
                monogram: "TF", color: .pushHex(0x0A7AAF), app: "TestFlight · Checkout",
                title: String(localized: "push.onb.rich.feedbackFrom", defaultValue: "New feedback from ana@…", comment: "Example rich notification: a TestFlight tester sent feedback. 'ana@…' is a cut e-mail address: keep it."),
                screenshotQuote: Copy.feedbackQuote,
                meta: [
                    .init(key: String(localized: "push.onb.rich.build", defaultValue: "Build", comment: "Example rich notification: row label of the app build."), value: "2.4 (512)"),
                    .init(key: String(localized: "push.onb.rich.device", defaultValue: "Device", comment: "Example rich notification: row label of the tester's device."), value: "iPhone SE · iOS 18.2")
                ],
                actions: [
                    .init(title: String(localized: "push.onb.rich.openFeedback", defaultValue: "Open Feedback", comment: "Example rich notification action.")),
                    .init(title: String(localized: "push.onb.rich.copyText", defaultValue: "Copy Text", comment: "Example rich notification action: copies the feedback text."))
                ])
        case .subscription:
            return StackRichNotificationContent(
                monogram: "$", color: .pushHex(0x1F7A3D),
                app: String(localized: "push.onb.rich.revenueApp", defaultValue: "Revenue · Checkout", comment: "Example rich notification: 'Revenue' then the app name. Checkout is an invented app name."),
                title: Copy.newYearlySubscription,
                meta: [
                    .init(key: String(localized: "push.onb.rich.product", defaultValue: "Product", comment: "Example rich notification: row label of the product bought."),
                          value: String(localized: "push.onb.rich.productValue", defaultValue: "Checkout Pro · Yearly", comment: "Example rich notification: an invented subscription product and its period.")),
                    .init(key: String(localized: "push.onb.rich.price", defaultValue: "Price", comment: "Example rich notification: row label of the price paid."), value: "€9.99"),
                    .init(key: String(localized: "push.onb.rich.country", defaultValue: "Country", comment: "Example rich notification: row label of the buyer's country."),
                          value: String(localized: "push.onb.rich.germany", defaultValue: "Germany", comment: "Example rich notification: the buyer's country.")),
                    .init(key: String(localized: "push.onb.rich.today", defaultValue: "Today", comment: "Example rich notification: row label of today's totals."),
                          value: String(localized: "push.onb.rich.todayValue", defaultValue: "14 new · 1 refund", comment: "Example rich notification: today's new subscriptions and refunds."))
                ],
                actions: [
                    .init(title: String(localized: "push.onb.rich.openRevenue", defaultValue: "Open Revenue", comment: "Example rich notification action: opens the app's revenue screen.")),
                    .init(title: String(localized: "push.onb.rich.renewalsOff", defaultValue: "Turn Off Renewal Alerts", comment: "Example rich notification action."))
                ])
        }
    }

    // MARK: Shared copy

    enum Copy {
        static var pipelinesTitle: String {
            String(localized: "push.onb.intro.pipelines.title", defaultValue: "Follow your pipelines live on the Lock Screen",
                   comment: "Onboarding push page 1 (Developer, or Other with only code hosts): title.")
        }
        static var ciFoot: String {
            String(localized: "push.onb.intro.ci.foot", defaultValue: "GitHub Actions, GitLab CI/CD and Azure Pipelines. iOS 17.2 or later.",
                   comment: "Onboarding push page 1: footnote under the CI example. Product names stay as they are.")
        }
        static var pickAfterSubscribing: String {
            String(localized: "push.onb.intro.pickAfter", defaultValue: "Pick what sends alerts after you subscribe.",
                   comment: "Onboarding push page 1, Other profile: footnote under the lock-screen example.")
        }
        static var approvedTitle: String {
            String(localized: "push.onb.example.approved", defaultValue: "Checkout 2.4 was approved",
                   comment: "Onboarding push example notification: an app version was approved by App Review. Checkout is an invented app name.")
        }
        static var buildFailedTitle: String {
            String(localized: "push.onb.example.buildFailedMain", defaultValue: "Build & Test failed on main",
                   comment: "Onboarding push example notification: the CI workflow 'Build & Test' failed on branch 'main' (keep both names).")
        }
        static var newYearlySubscription: String {
            String(localized: "push.onb.example.yearlySubscription", defaultValue: "New yearly subscription",
                   comment: "Onboarding push example notification: someone bought a yearly subscription.")
        }
        static var feedbackQuote: String {
            String(localized: "push.onb.example.feedbackQuote", defaultValue: "“The total overlaps the Pay button on small phones.”",
                   comment: "Onboarding push example: a tester's TestFlight feedback, in quotes.")
        }
        static var version: String {
            String(localized: "push.onb.rich.version", defaultValue: "Version", comment: "Example rich notification: row label of the app version.")
        }
        static var openInApp: String {
            String(localized: "push.onb.rich.openInApp", defaultValue: "Open in StackConnect", comment: "Example rich notification action: opens the app.")
        }
    }

    // MARK: Lock-screen notifications

    enum Notifications {
        static var approved: PushExampleNotification {
            PushExampleNotification(monogram: "AS", color: .pushHex(0x0062CC), title: Copy.approvedTitle,
                                    body: String(localized: "push.onb.example.approvedBody", defaultValue: "App Store Connect · Ready for Distribution",
                                                 comment: "Onboarding push example notification: where it comes from and the new App Store status (Apple's wording)."))
        }
        static var lowReview: PushExampleNotification {
            PushExampleNotification(monogram: "★", color: .pushHex(0xC2410C), title: Copy.lowReviewTitle,
                                    body: "“O app trava ao finalizar a compra…”")
        }
        static var subscription: PushExampleNotification {
            PushExampleNotification(monogram: "$", color: .pushHex(0x1F7A3D), title: Copy.newYearlySubscription,
                                    body: String(localized: "push.onb.example.subscriptionBody", defaultValue: "Checkout Pro · Germany · €9.99",
                                                 comment: "Onboarding push example notification: product, country and price of a sale. Checkout Pro is an invented product."))
        }
        static var buildFailed: PushExampleNotification {
            PushExampleNotification(monogram: "GH", color: .pushHex(0x24292F), title: Copy.buildFailedTitle,
                                    body: String(localized: "push.onb.example.buildFailedBody", defaultValue: "loyalty-android · #431 · 2 tests failed",
                                                 comment: "Onboarding push example notification: repository, run number and how many tests failed."))
        }
    }
}

extension PushOnboardingCatalog.Copy {
    static var lowReviewTitle: String {
        String(localized: "push.onb.example.lowReview", defaultValue: "New ★★☆☆☆ review in Brazil",
               comment: "Onboarding push example notification: a 2-star review from Brazil.")
    }
}

// MARK: - Intro timeline

/// The intro's loop (prototype `live()`): one tick every 750 ms. With a Live
/// Activity it plays first, then the notification slides in and opens; the
/// whole loop pauses about 4.5 s before it starts again.
struct PushIntroTimeline: Equatable {

    static let tickInterval: Duration = .milliseconds(750)

    let live: PushLiveExample?

    var cycleLength: Int { live == nil ? 16 : 21 }
    var notificationTick: Int { live == nil ? 2 : 7 }
    var richTick: Int { live == nil ? 4 : 9 }
    var endTick: Int { live == nil ? 9 : 14 }

    func isNotificationVisible(at tick: Int) -> Bool { tick >= notificationTick && tick <= endTick }
    func isRichVisible(at tick: Int) -> Bool { tick >= richTick && tick <= endTick }
    /// Hidden on the loop's first tick only, so it slides in again.
    func isLiveVisible(at tick: Int) -> Bool { tick != 0 }
    func next(after tick: Int) -> Int { (tick + 1) % cycleLength }
}

// MARK: - Colors

extension Color {
    /// `0xRRGGBB` (the prototype's colors).
    static func pushHex(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}

// MARK: - Alerts page

/// An alert of page 2 (prototype `alertsFor()`).
enum PushAlertExampleKind: String, CaseIterable, Equatable, Sendable {
    case buildFailed
    case approved
    case testFlightBuild
    case testFlightFeedback
    case lowReview
    case fiveStarReview
    case subscription
    case refund
    case billing
}

struct PushAlertExample: Equatable, Identifiable {
    let kind: PushAlertExampleKind
    let monogram: String
    let color: Color
    let title: String
    let body: String
    /// How long ago it arrived; `nil`: now.
    let minutesAgo: Int?
    var id: PushAlertExampleKind { kind }

    /// "now", "2m", "1h".
    var when: String {
        guard let minutesAgo else { return PushOnboardingCopy.now }
        let duration = Duration.seconds(minutesAgo * 60)
        let units: Set<Duration.UnitsFormatStyle.Unit> = minutesAgo >= 60 ? [.hours] : [.minutes]
        return duration.formatted(.units(allowed: units, width: .narrow))
    }
}

extension PushOnboardingCatalog {

    /// Page 2's alerts, ordered for the profile: what matters most to it first.
    static func alertOrder(for profile: OnboardingProfile) -> [PushAlertExampleKind] {
        switch profile {
        case .developer: return [.buildFailed, .approved, .testFlightBuild, .testFlightFeedback, .lowReview]
        case .support:   return [.lowReview, .fiveStarReview, .testFlightFeedback, .approved]
        case .marketing: return [.subscription, .fiveStarReview, .refund, .lowReview, .approved]
        case .manager:   return [.approved, .testFlightBuild, .lowReview, .subscription, .buildFailed]
        case .admin:     return [.approved, .refund, .billing, .subscription, .testFlightBuild]
        case .other:     return [.approved, .lowReview, .testFlightBuild, .subscription, .buildFailed]
        }
    }

    static func alerts(for profile: OnboardingProfile) -> [PushAlertExample] {
        alertOrder(for: profile).map(alert)
    }

    static func alert(_ kind: PushAlertExampleKind) -> PushAlertExample {
        switch kind {
        case .buildFailed:
            return PushAlertExample(kind: kind, monogram: "GH", color: .pushHex(0x24292F),
                                    title: String(localized: "push.onb.alert.buildFailed", defaultValue: "Build & Test failed",
                                                  comment: "Onboarding push page 2, example alert: the CI workflow 'Build & Test' failed (keep the name)."),
                                    body: String(localized: "push.onb.alert.buildFailedBody", defaultValue: "loyalty-android · main · Unit tests, 3 failures",
                                                 comment: "Onboarding push page 2, example alert: repository, branch, failing step and failure count."),
                                    minutesAgo: nil)
        case .approved:
            return PushAlertExample(kind: kind, monogram: "AS", color: .pushHex(0x0062CC), title: Copy.approvedTitle,
                                    body: String(localized: "push.onb.alert.approvedBody", defaultValue: "Ready for Distribution. Release it from the notification.",
                                                 comment: "Onboarding push page 2, example alert: the approved version can be released from the notification."),
                                    minutesAgo: 2)
        case .testFlightBuild:
            return PushAlertExample(kind: kind, monogram: "TF", color: .pushHex(0x0A7AAF),
                                    title: String(localized: "push.onb.alert.testFlight", defaultValue: "Build 512 is ready in TestFlight",
                                                  comment: "Onboarding push page 2, example alert: a build finished processing."),
                                    body: String(localized: "push.onb.alert.testFlightBody", defaultValue: "Checkout 2.4 (512) finished processing.",
                                                 comment: "Onboarding push page 2, example alert. Checkout is an invented app name."),
                                    minutesAgo: 14)
        case .testFlightFeedback:
            return PushAlertExample(kind: kind, monogram: "TF", color: .pushHex(0x0A7AAF),
                                    title: String(localized: "push.onb.alert.feedback", defaultValue: "New TestFlight feedback",
                                                  comment: "Onboarding push page 2, example alert: a tester sent feedback."),
                                    body: Copy.feedbackQuote, minutesAgo: 40)
        case .lowReview:
            return PushAlertExample(kind: kind, monogram: "★", color: .pushHex(0xC2410C), title: Copy.lowReviewTitle,
                                    body: "“O app trava ao finalizar a compra…”", minutesAgo: 60)
        case .fiveStarReview:
            return PushAlertExample(kind: kind, monogram: "★", color: .pushHex(0xC2410C),
                                    title: String(localized: "push.onb.alert.fiveStars", defaultValue: "New ★★★★★ review in the US",
                                                  comment: "Onboarding push page 2, example alert: a 5-star review from the United States."),
                                    body: "“Finally an app that shows all my stores.”", minutesAgo: 120)
        case .subscription:
            return PushAlertExample(kind: kind, monogram: "$", color: .pushHex(0x1F7A3D), title: Copy.newYearlySubscription,
                                    body: String(localized: "push.onb.alert.subscriptionBody", defaultValue: "Checkout Pro · Yearly · Germany",
                                                 comment: "Onboarding push page 2, example alert: product, period and country of a sale."),
                                    minutesAgo: 180)
        case .refund:
            return PushAlertExample(kind: kind, monogram: "$", color: .pushHex(0x1F7A3D),
                                    title: String(localized: "push.onb.alert.refund", defaultValue: "Refund · Checkout Pro",
                                                  comment: "Onboarding push page 2, example alert: a refund of an invented product."),
                                    body: String(localized: "push.onb.alert.refundBody", defaultValue: "Yearly · United Kingdom",
                                                 comment: "Onboarding push page 2, example alert: period and country of the refunded purchase."),
                                    minutesAgo: 240)
        case .billing:
            return PushAlertExample(kind: kind, monogram: "$", color: .pushHex(0xC2410C),
                                    title: String(localized: "push.onb.alert.billing", defaultValue: "Billing problem",
                                                  comment: "Onboarding push page 2, example alert: subscribers could not be charged."),
                                    body: String(localized: "push.onb.alert.billingBody", defaultValue: "3 subscribers couldn’t be charged · Checkout Pro",
                                                 comment: "Onboarding push page 2, example alert. Checkout Pro is an invented product."),
                                    minutesAgo: 300)
        }
    }
}

// MARK: - Privacy page

/// A fact of page 3: a green check (what push does) or a grey dash.
struct PushPrivacyFact: Equatable, Identifiable {
    let id: String
    let title: String
    let body: String
    let isCheck: Bool
}

extension PushOnboardingCatalog {

    static var privacyFacts: [PushPrivacyFact] {
        [
            PushPrivacyFact(id: "keys",
                            title: String(localized: "push.onb.privacy.keys", defaultValue: "Your keys stay on your iPhone",
                                          comment: "Onboarding push page 3: fact title."),
                            body: String(localized: "push.onb.privacy.keysBody", defaultValue: "Webhooks are created by your iPhone with your own keys. The push service never receives a token, password or key.",
                                         comment: "Onboarding push page 3: fact body. 'The push service' is StackConnect's own service: never name a provider or address."),
                            isCheck: true),
            PushPrivacyFact(id: "events",
                            title: String(localized: "push.onb.privacy.events", defaultValue: "Only the events you turn on",
                                          comment: "Onboarding push page 3: fact title."),
                            body: String(localized: "push.onb.privacy.eventsBody", defaultValue: "Each service signs what it sends. Anything unsigned or not turned on is dropped.",
                                         comment: "Onboarding push page 3: fact body."),
                            isCheck: true),
            PushPrivacyFact(id: "account",
                            title: String(localized: "push.onb.privacy.account", defaultValue: "No account, no e-mail",
                                          comment: "Onboarding push page 3: fact title."),
                            body: String(localized: "push.onb.privacy.accountBody", defaultValue: "The subscription is tied to your Apple ID through the App Store, nothing else.",
                                         comment: "Onboarding push page 3: fact body."),
                            isCheck: true),
            PushPrivacyFact(id: "remove",
                            title: String(localized: "push.onb.privacy.remove", defaultValue: "Remove it any time",
                                          comment: "Onboarding push page 3: fact title."),
                            body: String(localized: "push.onb.privacy.removeBody", defaultValue: "Turning push off removes the webhooks from your repositories and apps.",
                                         comment: "Onboarding push page 3: fact body."),
                            isCheck: false)
        ]
    }
}
