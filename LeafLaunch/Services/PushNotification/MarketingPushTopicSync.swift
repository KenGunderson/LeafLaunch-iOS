//
//  MarketingPushTopicSync.swift
//  LeafLaunch
//
//  Created by KC Gunderson on 12/1/26.
//

@preconcurrency import FirebaseMessaging
import UIKit

@MainActor
final class MarketingPushTopicSync {

    private let storage: MarketingPushStorage
    private var journal: MarketingPushState.Journal?
    private var journalNeedsSave = false
    private var desiredTopics: Set<String>?

    private var hasRequestedAPNs = false
    private var hasFreshAPNs = false
    private var messagingToken: String?
    private var messagingGeneration = UUID()

    private var topicTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var retryAttempt = 1

    var pendingDidChange: (() -> Void)?

    private(set) var isPending = false {

        didSet {

            guard oldValue != self.isPending else { return }
            self.pendingDidChange?()

        }

    }

    var expectsAPNsToken: Bool {
        self.hasRequestedAPNs && self.desiredTopics?.isEmpty == false
    }

    init(storage: MarketingPushStorage) {
        self.storage = storage
    }

    isolated deinit {

        self.topicTask?.cancel()
        self.retryTask?.cancel()

    }

    func updateDesiredTopics(_ topics: Set<String>?) {

        self.desiredTopics = topics
        wake()

    }

    func receiveAPNSToken(_ token: Data) {

        guard self.expectsAPNsToken else { return }

        self.hasFreshAPNs = true

        if var journal = self.journal, journal.apnsToken != token {

            self.messagingToken = nil
            self.messagingGeneration = UUID()
            journal.apnsToken = token
            journal.topicsToVerify.formUnion(journal.appliedTopics)
            remember(journal)

        }

        wake()

    }

    func receiveMessagingToken(_ token: String?) {

        guard self.messagingToken != token else { return }

        self.messagingToken = token
        self.messagingGeneration = UUID()

        if var journal = self.journal, let token, token != journal.lastMessagingToken {

            journal.lastMessagingToken = token
            journal.topicsToVerify.formUnion(journal.appliedTopics)
            remember(journal)

        }

        wake()

    }

    func registrationFailed() {

        guard self.expectsAPNsToken else { return }

        self.hasRequestedAPNs = false
        self.hasFreshAPNs = false
        scheduleRetry()

    }

    func unregisterFromAPNs() {

        UIApplication.shared.unregisterForRemoteNotifications()
        self.hasRequestedAPNs = false
        self.hasFreshAPNs = false

    }

    private func remember(_ journal: MarketingPushState.Journal) {

        self.journal = journal
        self.journalNeedsSave = true

    }

    private func loadJournal() -> Bool {

        guard self.journal == nil else { return true }

        do {

            self.journal = try self.storage.loadJournal()
            return true

        } catch {

            return false

        }

    }

    private func persist() -> Bool {

        guard self.journalNeedsSave, let journal = self.journal else { return true }

        do {

            try self.storage.saveJournal(journal)
            self.journalNeedsSave = false

            return true

        } catch {

            return false

        }

    }

    private func wake() {

        self.retryTask?.cancel()
        self.retryTask = nil
        self.retryAttempt = 1
        reconcile()

    }

    private func reconcile() {

        // Wait until OS authorization resolves before deciding what to remove.
        guard let desired = self.desiredTopics else { return }

        if desired.isEmpty && (self.hasRequestedAPNs || UIApplication.shared.isRegisteredForRemoteNotifications) {
            unregisterFromAPNs()
        }

        guard loadJournal(), persist(), let journal = self.journal else {

            self.isPending = true
            scheduleRetry()
            return

        }

        if !desired.isEmpty && !self.hasRequestedAPNs {

            self.hasRequestedAPNs = true
            UIApplication.shared.registerForRemoteNotifications()

        }

        let possible = journal.appliedTopics.union(journal.topicsInDoubt)
        let unsubscribe = possible.subtracting(desired).min()
        let missing = desired.subtracting(journal.appliedTopics)
        let uncertain = desired.intersection(journal.topicsToVerify.union(journal.topicsInDoubt))
        let subscribe = missing.union(uncertain).min()
        let hasToken = self.hasFreshAPNs && self.messagingToken != nil

        self.isPending = unsubscribe != nil || subscribe != nil || (!desired.isEmpty && !hasToken)

        guard self.topicTask == nil else { return }

        if let unsubscribe {
            perform(unsubscribe, subscribe: false)
        } else if let subscribe, hasToken {
            perform(subscribe, subscribe: true)
        }

    }

    private func perform(_ topic: String, subscribe: Bool) {

        guard var journal = self.journal else { return }

        journal.topicsInDoubt.insert(topic)
        remember(journal)

        guard persist() else {

            scheduleRetry()
            return

        }

        let generation = self.messagingGeneration
        let cachedAPNsToken = journal.apnsToken

        self.topicTask = Task { [weak self] in

            guard !Task.isCancelled else { return }

            guard self?.canPerform(topic, subscribe: subscribe, generation: generation) == true else {

                self?.topicTask = nil
                self?.reconcile()
                return

            }

            do {

                let messaging = Messaging.messaging()

                if subscribe {

                    try await messaging.subscribe(toTopic: topic)

                } else {

                    // Restore the APNs association for cold-launch cleanup without registering.
                    if messaging.apnsToken == nil, let cachedAPNsToken {
                        messaging.apnsToken = cachedAPNsToken
                    }

                    try await messaging.unsubscribe(fromTopic: topic)

                }

                guard !Task.isCancelled, let self else { return }
                finish(topic, subscribed: subscribe, generation: generation)

            } catch {

                guard !Task.isCancelled, let self else { return }
                self.topicTask = nil

                if canPerform(topic, subscribe: subscribe, generation: generation) {
                    scheduleRetry()
                } else {
                    reconcile()
                }

            }

        }

    }

    private func canPerform(_ topic: String, subscribe: Bool, generation: UUID) -> Bool {

        guard self.messagingGeneration == generation, let desired = self.desiredTopics else { return false }

        if subscribe {
            return desired.contains(topic) && self.hasFreshAPNs && self.messagingToken != nil
        }

        return !desired.contains(topic)

    }

    private func finish(_ topic: String, subscribed: Bool, generation: UUID) {

        self.topicTask = nil

        // Account for a completed call if the token is still current. Re-read the
        // desired topics to handle settings and bootstrap changes during the call.
        if var journal = self.journal, self.messagingGeneration == generation {

            if subscribed {
                journal.appliedTopics.insert(topic)
            } else {
                journal.appliedTopics.remove(topic)
            }

            journal.topicsToVerify.remove(topic)
            journal.topicsInDoubt.remove(topic)
            remember(journal)
            self.retryAttempt = 1

        }

        reconcile()

    }

    private func scheduleRetry() {

        let policy = APIRetryPolicy.default
        guard self.retryTask == nil, self.retryAttempt < policy.maxAttempts else { return }

        let delay = policy.delay(for: self.retryAttempt)
        self.retryAttempt += 1
        self.retryTask = Task { [weak self] in

            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }

            self.retryTask = nil
            reconcile()

        }

    }

}
