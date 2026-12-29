# StackConnect Privacy Policy

_Last updated: December 29, 2026_

StackConnect is an open-source app for iOS and Android for managing App Store Connect, Firebase and Google Play accounts from your phone or tablet. This policy explains what data the app handles, where it goes, and the choices you have.

**In short:** your credentials and your app data stay on your device and are sent only to Apple and Google, the services you connected. StackConnect has no user accounts. Only if you use StackConnect Push (optional push alerts, see section 6) does its push service keep the little it needs to deliver your alerts, tied to an anonymous identifier and never to your credentials. Otherwise, the only data that reaches the developer is anonymous usage analytics and crash reports, and you can turn both off in Settings.

## 1. Data that stays on your device

| Data | Where it is stored | Leaves the device? |
|------|--------------------|--------------------|
| API keys, `.p8` private keys, service-account JSON files and access tokens (including Google sign-in tokens) | iOS Keychain, on this device only (not synced, not backed up to other devices); readable after the first unlock since the device started, so background refresh works | Only to authenticate with Apple or Google (see section 2). Private keys only sign short-lived tokens on the device and are never sent themselves. An account you export yourself is included in its encrypted file (see section 5) |
| The App Store Connect session of an account added with "Sign in with email and password" (the session cookies Apple returns) | iOS Keychain, one item per Apple ID, on this device only (not synced, not backed up to other devices); readable after the first unlock since the device started, so background refresh works | Only to Apple, with each request of that account |
| The Apple ID password of an account added with "Sign in with email and password", only if you turn on "Save password on this device" (saved after a successful sign-in) | iOS Keychain, one item per Apple ID, on this device only (not synced, not backed up to other devices); readable only while the device is unlocked | Only to Apple, when the app signs you in again with that Apple ID (on its own once its session expires, or when you sign in again) |
| Account names, apps, versions, builds, reviews, testers, users and other data loaded from the services you connect | On-device database (SwiftData), in the app's App Group container | No |
| Widget data (app names, icons, recent reviews) | The same App Group container, shared only with the StackConnect widget | No |
| Settings and preferences | On-device storage (UserDefaults) | No |
| Spotlight index of your apps (app name and bundle ID), so searching an app name in Spotlight opens it in StackConnect | The system Spotlight index on this device; rebuilt after each sync and cleared for an account when you delete it | No |

**On Android** the same rules apply, with Android's own storage: credentials, sessions and Google sign-in records are encrypted with a key from the Android Keystore, and the data loaded from your services is in the app's private on-device database. Android's cloud backup and device transfer are turned off for the app.

Credentials and sessions written while the device is locked are kept in the app's memory and saved to the Keychain as soon as the device is unlocked; they are never written anywhere else.

Deleting an account in the app removes its credentials from the Keychain and its data from the database. The session and the saved password of an Apple ID are removed with the last account that uses them. Deleting the app removes all of it.

### Signing in with email and password (App Store Connect)

If you add an App Store Connect account with "Sign in with email and password" (the email and password of your Apple ID) instead of an API key:

- Your Apple ID password and your two-factor code are processed on your device and sent only to Apple, to sign in. They are never logged, sent to the developer or included in analytics or crash reports. The two-factor code is never stored.
- What is kept is the session Apple returns (its cookies) and, only if you turn on "Save password on this device" on the password screen (off by default; it starts on only when a password is already saved for that Apple ID), your Apple ID password once Apple accepted it. Both are stored in the iOS Keychain on this device only: they are not synced through iCloud Keychain and are never exported. The session can be read after the first unlock since the device started (so the background refresh can use it while the device is locked); the password can only be read while the device is unlocked. The session is used only for requests to Apple's App Store Connect and Apple Developer websites; the password only to sign in to Apple again.
- When the session expires and a password is saved, the app signs in again with it on its own, once per expiry and only while the app is open on screen (never from the background refresh). If Apple accepts it without a two-factor code, the session is renewed and nothing else is asked. If Apple sends a code, the Home screen asks you to enter it; the password is not asked again. If that attempt fails, or no password is saved, the app asks you to sign in again. If you turn "Save password on this device" off, the password is not saved, and a password saved earlier for that Apple ID is deleted once you're signed in. If a password is saved, the app signs in with it and you only type the two-factor code; you can choose "Use a Different Password" instead. If Apple refuses the saved password (for example because you changed it), the app deletes it and asks you for the current one.

## 2. Services the app connects to on your behalf

StackConnect talks **directly** from your device to the official APIs of the services you choose to connect, using the credentials you provide. No proxy or StackConnect server sits in between, and your credentials are never sent to StackConnect. The optional StackConnect Push service (section 6) only receives the events the services you connect send to it; it never calls them with your credentials.

- **Apple:** the App Store Connect API (`api.appstoreconnect.apple.com`) and the public iTunes Lookup API (`itunes.apple.com`), used for rating summaries. Accounts added with "Sign in with email and password" use Apple's sign-in service (`idmsa.apple.com`), App Store Connect (`appstoreconnect.apple.com`) and the Apple Developer website (`developer.apple.com`) instead of the API.
- **Google:** Google OAuth, the Firebase Management, Remote Config, Cloud Messaging and Analytics Data APIs, the Google Play Developer API, and Google Play image servers for app icons.

### Data from your Google account (Sign in with Google)

If you add a Firebase or Google Play account with "Sign in with Google", Google asks you to allow StackConnect to access parts of your Google account. You can untick any permission on Google's consent screen; the features that need it then stay off.

- **What the app accesses:**
  - your Google account's email address and account identifier, only to tell your Google logins apart in the app;
  - your Firebase projects and apps, and Firebase Cloud Messaging, to list your projects and send the notifications you write;
  - your Google Play developer account: the apps, releases, tracks, store listings, reviews, users and reports you can see in Play Console, to show them and to carry out the actions you choose (for example replying to a review or changing a release);
  - only if you allow it later, when you open Remote Config: Google's "Google Cloud" permission. Google offers no smaller permission for Remote Config. StackConnect uses it only to read your Firebase Remote Config, to publish the changes you make, and to read your Firebase App Distribution releases and Cloud Messaging delivery statistics. It accesses no other Google Cloud service or data;
  - only if you allow it later, when you open Analytics: your Google Analytics reports (read-only), to show them to you.
- **How it is used:** only to show this data to you in the app and to perform the actions you ask for. It is not used for advertising, it is not sold, and it is not used to build user profiles or to train artificial intelligence or machine learning models. No person reads it.
- **Where it is stored:** on iOS, the sign-in token Google returns is kept in the iOS Keychain on this device only. On Android, Google Play services manages the sign-in, and the app keeps only which account signed in and what it allowed, encrypted with a key from the Android Keystore. The data loaded from Google is kept in the app's on-device database (section 1). The access token used for each request is kept in memory only.
- **Who receives it:** only Google, in the requests your device makes to Google's APIs. It is never sent to the developer, to the StackConnect Push service or to any other third party, and it is never included in analytics or crash reports or in exported account files (section 5).
- **Removing access:** deleting the account in the app removes the token from the device and revokes StackConnect's access with Google. You can also remove access at any time in your Google account at [myaccount.google.com/permissions](https://myaccount.google.com/permissions).

StackConnect's use and transfer of information received from Google APIs to any other app will adhere to the [Google API Services User Data Policy](https://developers.google.com/terms/api-services-user-data-policy), including the Limited Use requirements.

What these services do with your requests is governed by their own policies:

- [Apple Privacy Policy](https://www.apple.com/legal/privacy/)
- [Google Privacy Policy](https://policies.google.com/privacy)

## 3. Usage analytics and crash reports

To learn which features are used and where the app fails, StackConnect sends **anonymous** usage events through Google Analytics for Firebase, and crash reports through Firebase Crashlytics.

### What is collected

- **Screens and buttons:** fixed screen and button names, for example `home` or `submit_for_review`.
- **Action outcomes:** a fixed action name, its result (`success`, `failure`, `cancelled`) and, on failure, an error *category* such as `network`, `server` or `invalid_credentials`. Error messages are never sent.
- **Coarse, bucketed values:**
  - how many items an action affected;
  - how long a sync took (for example `5_15s`);
  - how many search results were found (for example `2_5`);
  - the kind of release track;
  - whether the app was opened from a notification, a widget, a link, a Shortcut or Siri, or a Spotlight result, and the kind of screen it opened (never which app or account).
  - on iPad and Mac, the kind of sidebar section opened (for example `recent_reviews` or `account_apps`, never which account) and whether it was opened from the sidebar, a menu command or a dashboard tile.
- **Segment properties:**
  - the number of connected accounts, in buckets (`0`, `1`, `2`, `3+`);
  - which kinds of store are connected (Apple, Firebase, Google Play);
  - whether notifications are allowed.
  - whether the compact (iPhone) or the regular (iPad and Mac split view) layout is on screen.
- **Standard device information:** app version and build, iOS version, device model, language, approximate country (from the IP address, which Google does not store), and the automatic Firebase events `first_open`, `session_start` and `user_engagement`.
- **Crash reports:** the stack trace and device and OS state at the time of a crash. A few handled errors are also recorded, keeping only their error domain, code and category. Messages, URLs and response bodies are removed.

### What is never collected

- Account names, API keys, private keys, tokens, Apple ID passwords, two-factor codes, session cookies or any other credential.
- App names, bundle identifiers, review text, tester or user names, email addresses, or any other content from your App Store Connect, Firebase or Google Play accounts.
- Anything you type, including search queries.
- The advertising identifier (IDFA) or the identifier for vendor (IDFV). StackConnect does not use App Tracking Transparency and does not track you across apps or websites.

Firebase gives each installation a random identifier to tell installations apart. StackConnect never links it to you, your accounts or any other identifier. Analytics data is not used for advertising and is not sold or shared with third parties for their own purposes.

See [Firebase privacy and security](https://firebase.google.com/support/privacy) for how Google processes this data.

### Turning it off

Analytics and crash reports are on by default and can be turned off at any time in **Settings → Privacy → Share usage analytics**.

- Collection starts disabled at every launch and is switched on only while that setting is on, so an opted-out device sends nothing, not even a first-open event or a crash report.
- When you turn it off, one final `analytics_disabled` event is sent so the developer can count opt-outs. Nothing is sent after that.

Builds of the open-source code without a Firebase configuration file send no analytics or crash data at all.

## 4. Purchases

The optional tip jar and the StackConnect Push subscription use Apple's In-App Purchase. Payment is handled entirely by Apple: StackConnect never sees your payment details, your name or your Apple ID. Only the outcome and the fixed product identifier of a purchase are recorded in analytics, never the price, the receipt or a transaction identifier.

For the StackConnect Push subscription only, the push service needs to know whether the subscription is active. It receives the subscription's status from your device and from Apple (App Store Server Notifications) and keeps:

- a one-way hash (SHA-256) of the subscription's original transaction identifier, never the identifier itself;
- the product, the App Store environment (production or sandbox), the status (active, in a billing grace period, expired or refunded), the expiry date and whether it renews;
- the anonymous identifier of the devices it belongs to (see section 6).

## 5. Exported account files

You can export an account to a file, for example to move it to another device. The file is encrypted with a password you choose. It is shared only where you send it, and it is never uploaded by the app. Accounts added with "Sign in with Google" or "Sign in with email and password" can't be exported.

## 6. Notifications

Notifications are generated locally on your device (for example when a review status changes) after a background sync.

### StackConnect Push (optional)

StackConnect Push sends alerts through Apple's push notification service (APNs), for example when a CI run finishes, an App Store review status changes or a sale or refund comes in, and shows CI runs live on the Lock Screen. It is off until you turn it on and it needs an active subscription. To deliver those alerts, the app uses a push service run by the developer. That service:

- **Identifies you only anonymously:** each device gets a random identifier and a random secret. Devices that share a subscription share a random owner identifier. No name, email address, Apple ID or account credential is sent to it.
- **Checks that requests come from the real app:** with Apple's App Attest, it stores a public key generated for the app on your device (never a private key).
- **Stores the push tokens** Apple gives the app for notifications and Live Activities, so it can send alerts to your devices.
- **Creates webhook addresses** that you add to the services you choose (for example a GitHub or GitLab repository, Azure DevOps, App Store Connect or Google Play). For each one it keeps a random secret to verify events and the minimum needed to route them: the repository or project name and identifier, your user name on that service when you choose to be alerted only about your own runs, and the App Store app identifiers you watch for reviews.
- **Processes webhook events without keeping them:** an event is read only to decide whether to alert you and to build the alert text. It keeps only an event's delivery identifier (to avoid duplicate alerts) for 3 days, the alerts it sent for 1 day, the duration of finished CI runs (to estimate the progress of the next ones) for 90 days, and live CI runs for 2 days.
- **Keeps your alert preferences**, which kinds of alert you turned on or off.

The subscription status it keeps is described in section 4. Your credentials, account data and app content are never sent to the push service. Push alerts are encrypted between the push service and Apple, and Apple delivers them to your devices.

## 7. Data retention

- **Data on your device:** kept until you delete the account in the app or delete the app.
- **Analytics events:** kept by Google Analytics for the retention period configured for the project, at most 14 months.
- **Crash reports:** kept by Firebase Crashlytics for 90 days.
- **StackConnect Push:** the webhook addresses and their routing data are kept while the subscription is active and deleted 30 days after it ends; you can also remove each alert source in the app at any time. Event data is kept for the short periods listed in section 6. Owner identifiers with no device left and no subscription are deleted automatically. To have the data of your devices deleted sooner, contact the developer (section 11).

## 8. Children

StackConnect is a developer tool and is not directed at children under 13. It does not knowingly collect data from children.

## 9. Your rights

Because analytics data is anonymous and cannot be linked to you, the developer cannot look it up or delete it for a specific person. StackConnect Push data is tied only to anonymous identifiers: you can remove your alert sources in the app at any time, and the rest is deleted as described in section 7. You can stop future collection at any time with the setting in section 3, and remove everything stored on your device by deleting the app. Depending on where you live (for example under the GDPR or the LGPD), you may have further rights. Contact the developer to exercise them.

## 10. Changes to this policy

This policy is published at [stackconnect.016.one/privacy](https://stackconnect.016.one/privacy/) and in this repository's `PRIVACY.md`. Changes are published in both places, and the date at the top is updated. Its full history is in this repository's commit log.

## 11. Contact

For questions about this policy, please [open an issue](https://github.com/r1b2ns/stack-connect/issues) on the project's GitHub repository.
