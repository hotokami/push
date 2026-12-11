import UserNotifications

#if os(iOS)
    import Flutter
    import UIKit

    public typealias DarwinApplication = UIApplication
#elseif os(macOS)
    import FlutterMacOS

    public typealias DarwinApplication = NSApplication
#endif

/// `@objc(PushPlugin)` pins the Objective-C runtime name, so the
/// `GeneratedPluginRegistrant.m` that Flutter emits for iOS resolves
/// `[PushPlugin registerWithRegistrar:]` without the module prefix. macOS
/// emits a Swift registrant and resolves the class directly.
@objc(PushPlugin)
public class PushPlugin: NSObject, FlutterPlugin {
    private let flutterPluginRegistrar: FlutterPluginRegistrar
    private var pushHostHandlers: PushHostHandlers
    public static var instance: PushPlugin? = nil

    public static func register(with registrar: FlutterPluginRegistrar) {
        instance = PushPlugin(with: registrar)
    }

    init(with registrar: FlutterPluginRegistrar) {
        flutterPluginRegistrar = registrar
        #if os(iOS)
            pushHostHandlers = PushHostHandlers(binaryMessenger: flutterPluginRegistrar.messenger(),
                                                originalDelegate: UNUserNotificationCenter.current().delegate)
        #elseif os(macOS)
            pushHostHandlers = PushHostHandlers(binaryMessenger: flutterPluginRegistrar.messenger,
                                                originalDelegate: UNUserNotificationCenter.current().delegate)
        #endif
        super.init()
        registrar.addApplicationDelegate(self)
        #if os(iOS)
            if #available(iOS 13.0, *) {
                registrar.addSceneDelegate(self)
            }
        #endif
    }

    public func application(_ application: DarwinApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        pushHostHandlers.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
    }

    public func application(_ application: DarwinApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        pushHostHandlers.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
    }

    #if os(iOS)
        public func application(_: UIApplication, didFinishLaunchingWithOptions launchOptions: [AnyHashable: Any]) -> Bool {
            UIApplication.shared.registerForRemoteNotifications()

            let notification = launchOptions[UIApplication.LaunchOptionsKey.remoteNotification] as! [AnyHashable: Any]?
            if notification != nil {
                PushHostHandlers.notificationTapWhichLaunchedAppUserInfo = notification
            }

            return true
        }

        /// A notification tap that creates a scene (killed app, or a background launch that had no
        /// scene yet). Returns false so other plugins still see the connection options.
        @objc(scene:willConnectToSession:options:)
        public func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions?) -> Bool {
            guard let response = connectionOptions?.notificationResponse else { return false }
            PushHostHandlers.captureTerminatedLaunchTap(
                userInfo: response.notification.request.content.userInfo,
                identifier: response.notification.request.identifier
            )
            return false
        }

        /// Installs a `didReceive`-only delegate before this plugin is registered.
        ///
        /// A background launch that never connects a scene (for example a location wake) has no
        /// Flutter engine and no plugin delegate. A notification tap in that window is stored for
        /// `notificationTapWhichLaunchedAppFromTerminated`. Does not replace an existing delegate:
        /// later registration wraps whatever is already installed. Call from
        /// `application(_:didFinishLaunchingWithOptions:)` before anything that wraps the delegate.
        public static func installEarlyNotificationTapDelegateIfNeeded() {
            guard UNUserNotificationCenter.current().delegate == nil else { return }
            UNUserNotificationCenter.current().delegate = EarlyLaunchNotificationTapDelegate.shared
        }

        public func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) -> Bool {
            pushHostHandlers.didReceiveRemoteNotification(
                application,
                didReceiveRemoteNotification: userInfo,
                fetchCompletionHandler: completionHandler
            )
        }

    #elseif os(macOS)
        // Notification forwarded from NSApplicationDelegate. See  https://developer.apple.com/documentation/appkit/nsapplicationdelegate/applicationdidfinishlaunching(_:)
        public func handleDidFinishLaunching(_ notification: Notification) {
            NSApplication.shared.registerForRemoteNotifications()

            // launchUserNotificationUserInfoKey is: "A key that indicates your app was launched because a user activated a notification in the Notification Center."
            // See https://developer.apple.com/documentation/usernotifications/unnotificationresponse and  https://developer.apple.com/documentation/appkit/nsapplication/launchusernotificationuserinfokey
            if let notificationResponse = notification.userInfo?[NSApplication.launchUserNotificationUserInfoKey] as! UNNotificationResponse? {
                PushHostHandlers.notificationTapWhichLaunchedAppUserInfo = notificationResponse.toMap()
            }
        }

        public func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
            pushHostHandlers.didReceiveRemoteNotification(
                application,
                didReceiveRemoteNotification: userInfo
            )
        }
    #endif
}

/// Source compatibility for anyone referencing the pre-3.4.0 name. The
/// Objective-C `PushPlugin` trampoline that used to forward to this class was
/// removed, because it made the Objective-C target depend on the Swift target
/// while the Swift target already depends on Objective-C for the pigeon types,
/// and Swift Package Manager cannot express that cycle.
public typealias SwiftPushPlugin = PushPlugin

#if os(iOS)
    extension PushPlugin: FlutterSceneLifeCycleDelegate {}

    /// Holds the tap that arrives before plugin registration. `didReceive` only: foreground
    /// presentation stays with the plugin delegate that wraps this one.
    final class EarlyLaunchNotificationTapDelegate: NSObject, UNUserNotificationCenterDelegate {
        static let shared = EarlyLaunchNotificationTapDelegate()

        func userNotificationCenter(
            _: UNUserNotificationCenter,
            didReceive response: UNNotificationResponse,
            withCompletionHandler completionHandler: @escaping () -> Void
        ) {
            // Once the plugin is registered, its delegate wraps this one and has already delivered
            // the tap before forwarding here. Handling it again would deliver it twice.
            guard PushHostHandlers.notificationTapFlutterApi == nil else {
                completionHandler()
                return
            }
            PushHostHandlers.captureTerminatedLaunchTap(
                userInfo: response.notification.request.content.userInfo,
                identifier: response.notification.request.identifier
            )
            completionHandler()
        }
    }
#endif
