//
//  AppDelegate.swift
//  LeafLaunch
//
//  Created by Sako Hovaguimian on 4/18/24.
//

import SwiftUI
import UIKit
import UserNotifications
import Combine
import FirebaseCore
@preconcurrency import FirebaseMessaging

class AppDelegate: NSObject, UIApplicationDelegate, @preconcurrency UNUserNotificationCenterDelegate, @preconcurrency MessagingDelegate, Loggable {

    internal let loggerName: String = "APP_DELEGATE"
    internal let loggerEmoji: String = "🪈"

    private(set) var deviceTokenPublisher = CurrentValueSubject<String?, Never>(nil)
    private(set) var pushNotificationPublisher = PassthroughSubject<UNNotification, Never>()
    private(set) var pushNotificationTappedPublisher = PassthroughSubject<UNNotification, Never>()
    private(set) var appWillTerminatePublisher = PassthroughSubject<Void, Never>()

    private var pushNotificationService: PushNotificationServiceProtocol?
    private var marketingPushService: MarketingPushService?
    private var pendingCampaignTaps: [UNNotification] = []
    private var fcmLookupId: UUID?
    private var lastDeliveredAPNsToken: Data?

    func configureCampaigns(pushNotificationService: PushNotificationServiceProtocol,
                            marketingPushService: MarketingPushService) {

        self.pushNotificationService = pushNotificationService
        self.marketingPushService = marketingPushService
        marketingPushService.connectToAppDelegate()

        let pendingTaps = self.pendingCampaignTaps
        self.pendingCampaignTaps.removeAll()
        if !pendingTaps.isEmpty {

            Task { @MainActor in

                for notification in pendingTaps {
                    await pushNotificationService.handleCampaignTap(notification)
                }

            }

        }

    }

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey : Any]? = nil) -> Bool {

        #if !LEAFLAUNCH_MOCK
            FirebaseApp.configureIfNeeded()
            Messaging.messaging().delegate = self
        #endif

        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().setBadgeCount(0) { [weak self] error in

            if let error = error {

                Task { @MainActor [weak self] in

                    self?.logError(
                        title: "App Delegate App Badge Error",
                        message: error.getMessageForError()
                    )

                }

            }

        }

        return true

    }

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {

        #if !LEAFLAUNCH_MOCK
            guard let marketing = self.marketingPushService, marketing.expectsAPNsToken else { return }

            let messaging = Messaging.messaging()

            if self.lastDeliveredAPNsToken != deviceToken {

                self.lastDeliveredAPNsToken = deviceToken
                self.fcmLookupId = nil
                publishFCMToken(nil)

            }

            messaging.apnsToken = deviceToken
            marketing.receiveAPNSToken(deviceToken)
            requestFCMToken(from: messaging)
        #endif

    }

    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {

        #if !LEAFLAUNCH_MOCK
            guard messaging.apnsToken != nil else { return }

            if fcmToken != nil {
                self.fcmLookupId = nil
            }

            publishFCMToken(fcmToken)

            if fcmToken == nil && self.marketingPushService?.expectsAPNsToken == true {
                requestFCMToken(from: messaging)
            }
        #endif

    }

    private func requestFCMToken(from messaging: Messaging) {

        guard self.fcmLookupId == nil else { return }
        let lookupId = UUID()
        self.fcmLookupId = lookupId

        messaging.token { [weak self] token, error in

            Task { @MainActor [weak self] in

                guard let self,
                      self.fcmLookupId == lookupId else { return }

                self.fcmLookupId = nil
                guard self.marketingPushService?.expectsAPNsToken == true else { return }

                if let token {

                    publishFCMToken(token)

                } else {

                    self.marketingPushService?.registrationFailed()

                    if let error {

                        self.logError(
                            title: "FCM Registration Token Error",
                            message: error.getMessageForError()
                        )

                    }

                }

            }

        }

    }

    private func publishFCMToken(_ token: String?) {

        guard self.deviceTokenPublisher.value != token else { return }

        self.marketingPushService?.receiveMessagingToken(token)
        self.deviceTokenPublisher.send(token)

    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {

        self.marketingPushService?.registrationFailed()
        self.logError(
            title: "Did Fail To Register For Remote Notifications",
            message: error.getMessageForError()
        )

    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {

        if MarketingPushPayload.isCampaign(notification.request.content.userInfo) {
            return await self.pushNotificationService?.campaignPresentation(for: notification) ?? []
        }

        self.pushNotificationPublisher.send(notification)
        return [.banner, .badge, .sound]

    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {

        let notification = response.notification

        if MarketingPushPayload.isCampaign(notification.request.content.userInfo) {

            guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }

            if let pushNotificationService = self.pushNotificationService {
                await pushNotificationService.handleCampaignTap(notification)
            } else {
                self.pendingCampaignTaps.append(notification)
            }

            return

        }

        self.pushNotificationTappedPublisher.send(notification)

    }

    func applicationWillResignActive(_ application: UIApplication) {

        UNUserNotificationCenter.current().setBadgeCount(0) { [weak self] error in

            if let error = error {

                Task { @MainActor [weak self] in

                    self?.logError(
                        title: "App Delegate App Badge Error",
                        message: error.getMessageForError()
                    )

                }

            }

        }

    }

    func applicationWillTerminate(_ application: UIApplication) {

        self.log(
            level: .info,
            message: "App Will Terminate"
        )

        appWillTerminatePublisher.send()

    }

}
