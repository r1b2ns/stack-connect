#if DEBUG
import Foundation
import StackCoreRust

// TestFlight tester feedback of the fake App Store Connect content: crash
// reports (with a crash log) and screenshots, sent by the external testers
// on the app's most recent builds from a mix of devices. Screenshots point at
// `FakeMedia` URLs, rendered locally, so they work offline.
extension FakeAppStoreConnectCatalog {

    /// A device a tester sent feedback from.
    private struct FeedbackDevice {
        let model: String
        let family: String
        let platform: String
        let os: String
        let architecture: String
        let width: Int32
        let height: Int32
        let diskTotal: Int64
        var watch: String? = nil
    }

    private static let iOSDevices: [FeedbackDevice] = [
        FeedbackDevice(model: "iPhone 17 Pro", family: "IPHONE", platform: "IOS", os: "26.1", architecture: "arm64e",
                       width: 402, height: 874, diskTotal: 256_000_000_000, watch: "Apple Watch Series 11"),
        FeedbackDevice(model: "iPhone 16", family: "IPHONE", platform: "IOS", os: "26.0.1", architecture: "arm64e",
                       width: 393, height: 852, diskTotal: 128_000_000_000),
        FeedbackDevice(model: "iPhone 15 Pro Max", family: "IPHONE", platform: "IOS", os: "18.6.2", architecture: "arm64e",
                       width: 430, height: 932, diskTotal: 512_000_000_000, watch: "Apple Watch Ultra 2"),
        FeedbackDevice(model: "iPad Pro 13-inch (M4)", family: "IPAD", platform: "IOS", os: "26.1", architecture: "arm64e",
                       width: 1032, height: 1376, diskTotal: 512_000_000_000),
        FeedbackDevice(model: "iPhone 13 mini", family: "IPHONE", platform: "IOS", os: "18.5", architecture: "arm64e",
                       width: 375, height: 812, diskTotal: 128_000_000_000)
    ]

    private static let macDevices: [FeedbackDevice] = [
        FeedbackDevice(model: "MacBook Pro (14-inch, M4)", family: "MAC", platform: "MAC_OS", os: "26.1", architecture: "arm64",
                       width: 1512, height: 982, diskTotal: 1_000_000_000_000),
        FeedbackDevice(model: "Mac mini (M2)", family: "MAC", platform: "MAC_OS", os: "15.6", architecture: "arm64",
                       width: 2560, height: 1440, diskTotal: 512_000_000_000)
    ]

    private static let crashComments: [String?] = [
        "App closed as soon as I opened the map offline.",
        "Crashed while syncing after waking the phone. Was on a train with spotty signal.",
        nil,
        "Tapped Share on a long list and it quit. Happens every time.",
        "Background refresh crashed it overnight, noticed this morning.",
        "Rotated the iPad during the onboarding animation and it crashed."
    ]

    private static let screenshotComments: [String] = [
        "The button text is cut off in German.",
        "Dark mode: this label is almost invisible.",
        "Love the new layout! Small nit: the spacing under the header looks off.",
        "This shows yesterday's data even after pulling to refresh.",
        "The keyboard covers the Save button on the smaller phone."
    ]

    private static let locales = ["en_US", "de_DE", "pt_BR", "ja_JP", "fr_FR", "es_ES"]
    private static let timeZones = ["America/Los_Angeles", "Europe/Berlin", "America/Sao_Paulo", "Asia/Tokyo", "Europe/Paris", "Europe/Madrid"]
    private static let connections = ["WIFI", "MOBILE_DATA", "WIFI", "WIFI", "MOBILE_DATA", "NONE"]

    /// Seeds crash and screenshot feedback for `app`, on its newest VALID
    /// builds, from the external testers. Apps without builds get none.
    static func addFeedback(
        app: FakeASCAppSeed,
        primaryPlatform: String,
        to state: inout FakeAppStoreConnectState,
        clock: FakeClock
    ) {
        let builds = Array((state.builds[app.id] ?? [])
            .filter { $0.processingState == "VALID" && $0.platform == primaryPlatform }
            .sorted { ($0.uploadedDate ?? "") > ($1.uploadedDate ?? "") }
            .prefix(3))
        guard !builds.isEmpty else { return }
        let devices = primaryPlatform == "MAC_OS" ? macDevices : iOSDevices
        let appSlug = slug(app.name)

        func makeInfo(id: String, index: Int, comment: String?, hoursAgo: Double) -> BetaFeedbackInfo {
            let tester = externalTesters[(index * 3 + app.name.count) % externalTesters.count]
            let device = devices[index % devices.count]
            let build = builds[index % builds.count]
            let diskFree = device.diskTotal / Int64(3 + index % 5)
            return BetaFeedbackInfo(
                id: id,
                createdDate: clock.iso(hoursAgo: hoursAgo),
                comment: comment,
                email: tester.email,
                testerId: "tester-\(appSlug)-ext-\(index % externalTesters.count)",
                testerFirstName: tester.first,
                testerLastName: tester.last,
                deviceModel: device.model,
                osVersion: device.os,
                deviceFamily: device.family,
                devicePlatform: device.platform,
                appPlatform: primaryPlatform,
                locale: locales[index % locales.count],
                timeZone: timeZones[index % timeZones.count],
                architecture: device.architecture,
                connectionType: connections[index % connections.count],
                pairedAppleWatch: device.watch,
                batteryPercentage: Int32(18 + (index * 23) % 80),
                appUptimeInMilliseconds: Int64(4_000 + index * 97_350),
                diskBytesAvailable: diskFree,
                diskBytesTotal: device.diskTotal,
                screenWidthInPoints: device.width,
                screenHeightInPoints: device.height,
                buildBundleId: app.bundleId,
                buildId: build.id,
                buildNumber: build.version,
                buildUploadedDate: build.uploadedDate
            )
        }

        state.crashFeedback[app.id] = crashComments.enumerated().map { index, comment in
            let info = makeInfo(id: "crash-\(appSlug)-\(index)", index: index, comment: comment,
                                hoursAgo: 1.5 + Double(index) * 9.25)
            state.crashLogs[info.id] = crashLog(for: info, appName: app.name, index: index)
            return info
        }

        state.screenshotFeedback[app.id] = screenshotComments.enumerated().map { index, comment in
            let info = makeInfo(id: "screenshot-\(appSlug)-\(index)", index: index + 2, comment: comment,
                                hoursAgo: 3 + Double(index) * 11.5)
            let width = Int(info.screenWidthInPoints ?? 393) * 3
            let height = Int(info.screenHeightInPoints ?? 852) * 3
            // The first one carries three screenshots, the rest one or two.
            let count = index == 0 ? 3 : 1 + index % 2
            let screenshots = (0..<count).map { page in
                BetaFeedbackScreenshotInfo(
                    url: FakeMedia.screenshotURL(
                        appName: app.name, symbol: app.symbol, color: app.color,
                        caption: count > 1 ? "\(comment.prefix(28))… \(page + 1)/\(count)" : String(comment.prefix(36)),
                        width: width, height: height
                    ),
                    width: Int32(width),
                    height: Int32(height),
                    // Signed URLs expire; these stay valid for the session.
                    expirationDate: clock.iso(daysFromNow: 1)
                )
            }
            return BetaScreenshotFeedbackInfo(feedback: info, screenshots: screenshots)
        }
    }

    // MARK: - Crash log

    private static let exceptions: [(type: String, codes: String, signal: String, frame: String)] = [
        ("EXC_BREAKPOINT", "0x0000000000000001, 0x00000001a2b4c8d0", "SIGTRAP", "Swift runtime failure: Unexpectedly found nil while unwrapping an Optional value"),
        ("EXC_BAD_ACCESS", "KERN_INVALID_ADDRESS at 0x0000000000000010", "SIGSEGV", "objc_msgSend + 32"),
        ("EXC_CRASH", "0x0000000000000000, 0x0000000000000000", "SIGABRT", "__pthread_kill + 8"),
    ]

    /// A text crash report shaped like the ones App Store Connect returns
    /// for TestFlight crash feedback (header, exception, crashed thread).
    private static func crashLog(for info: BetaFeedbackInfo, appName: String, index: Int) -> String {
        let exception = exceptions[index % exceptions.count]
        let process = appName.replacingOccurrences(of: " ", with: "")
        let os = "\(BetaFeedbackModel.platformName(info.devicePlatform ?? "IOS")) \(info.osVersion ?? "")"
        let date = info.createdDate ?? ""
        return """
        Incident Identifier: \(UUID(uuidString: "6F1C2E3A-0000-4000-8000-\(String(format: "%012d", index + 1))")?.uuidString ?? UUID().uuidString)
        Hardware Model:      \(info.deviceModel ?? "Unknown")
        Process:             \(process) [\(4_200 + index * 17)]
        Path:                /private/var/containers/Bundle/Application/\(process).app/\(process)
        Identifier:          \(info.buildBundleId ?? "")
        Version:             \(info.buildNumber ?? "") (\(info.buildNumber ?? ""))
        AppStoreTools:       16F7
        Beta:                YES
        Code Type:           ARM-64 (Native)
        Role:                Foreground
        Parent Process:      launchd [1]

        Date/Time:           \(date)
        Launch Time:         \(date)
        OS Version:          \(os)
        Release Type:        User
        Report Version:      104

        Exception Type:  \(exception.type) (\(exception.signal))
        Exception Codes: \(exception.codes)
        Termination Reason: SIGNAL \(exception.signal == "SIGSEGV" ? 11 : (exception.signal == "SIGTRAP" ? 5 : 6)) \(exception.signal)
        Terminating Process: exc handler [\(4_200 + index * 17)]

        Triggered by Thread:  0

        Thread 0 name:   Dispatch queue: com.apple.main-thread
        Thread 0 Crashed:
        0   \(process.padding(toLength: 24, withPad: " ", startingAt: 0))      0x0000000102f4a1c8 \(exception.frame) (SyncCoordinator.swift:214)
        1   \(process.padding(toLength: 24, withPad: " ", startingAt: 0))      0x0000000102f49e30 SyncCoordinator.apply(_:) + 412 (SyncCoordinator.swift:198)
        2   \(process.padding(toLength: 24, withPad: " ", startingAt: 0))      0x0000000102f3b7a4 closure #1 in MapStore.reload() + 96 (MapStore.swift:87)
        3   libswift_Concurrency.dylib                  0x00000001a8c1d2f0 completeTaskWithClosure(swift::AsyncContext*, swift::SwiftError*) + 1
        4   libdispatch.dylib                           0x00000001a3b0a1a4 _dispatch_call_block_and_release + 32
        5   libdispatch.dylib                           0x00000001a3b0bf38 _dispatch_client_callout + 20
        6   libdispatch.dylib                           0x00000001a3b17ad0 _dispatch_main_queue_drain + 984
        7   CoreFoundation                              0x00000001a5c3a6a4 __CFRUNLOOP_IS_SERVICING_THE_MAIN_DISPATCH_QUEUE__ + 16
        8   CoreFoundation                              0x00000001a5c37a10 __CFRunLoopRun + 1996
        9   GraphicsServices                            0x00000001f2a171c4 GSEventRunModal + 164
        10  UIKitCore                                   0x00000001a7e7b4ec -[UIApplication _run] + 816
        11  UIKitCore                                   0x00000001a7e7914c UIApplicationMain + 340
        12  \(process.padding(toLength: 24, withPad: " ", startingAt: 0))      0x0000000102e81f58 main + 64 (App.swift:12)
        13  dyld                                        0x00000001cd2a3ec8 start + 2724

        Thread 1:
        0   libsystem_pthread.dylib                     0x00000001f6c0b0c4 start_wqthread + 0

        Thread 2 name:   com.apple.uikit.eventfetch-thread
        Thread 2:
        0   libsystem_kernel.dylib                      0x00000001eb7f1a58 mach_msg2_trap + 8
        1   libsystem_kernel.dylib                      0x00000001eb7f5b14 mach_msg2_internal + 80
        2   CoreFoundation                              0x00000001a5c39d4c __CFRunLoopServiceMachPort + 160

        Binary Images:
               0x102e78000 -        0x10312bfff \(process) arm64  <8f3c2a1b4d5e6f708192a3b4c5d6e7f8> /private/var/containers/Bundle/Application/\(process).app/\(process)
               0x1a3af8000 -        0x1a3b3dfff libdispatch.dylib arm64e  <1a2b3c4d5e6f70819203a4b5c6d7e8f9> /usr/lib/system/libdispatch.dylib

        EOF
        """
    }
}
#endif
