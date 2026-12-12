import Foundation

package struct LiveWebInspectorProxyBackend: WebInspectorProxyBackend {
    private let transport: TransportSession
    private let eventSubscriptions: LiveProxyEventSubscriptions

    package init(transport: TransportSession) {
        self.transport = transport
        eventSubscriptions = LiveProxyEventSubscriptions()
    }

    package func dispatchCommand<Payload: WebInspectorProxyCommandPayload>(
        _ command: WebInspectorProxyCommand<Payload>
    ) async throws -> Payload.Result {
        try await dispatchCommandWithReplyBoundary(command).value
    }

    package func dispatchCommandWithReplyBoundary<Payload: WebInspectorProxyCommandPayload>(
        _ command: WebInspectorProxyCommand<Payload>
    ) async throws -> WebInspectorProxyCommandReply<Payload.Result> {
        let protocolCommand = try LiveProxyCommandEncoder.protocolCommand(for: command)
        let result: ProtocolCommand.Result
        do {
            result = try await transport.send(protocolCommand)
        } catch {
            throw mapTransportError(error, domain: command.domain.rawValue, method: command.method)
        }
        let value = try Payload.decodeResult(
            from: result.resultData,
            targetScope: await targetScopeRawValue(for: command.route)
        )
        return WebInspectorProxyCommandReply(
            value: value,
            receivedSequence: result.receivedSequence
        )
    }

    package func finishEventSubscriptions(throwing error: WebInspectorProxyError?) async {
        await eventSubscriptions.finish(throwing: error)
    }

    package func orderedEvents(
        route: RoutingTargetID,
        targetID: WebInspectorTarget.ID,
        terminalFailureHandler: @escaping WebInspectorProxyTerminalFailureHandler
    ) async -> WebInspectorProxyOrderedEventFeed {
        let transportFeed = await transport.orderedEventFeed()
        let key = LiveProxyEventSubscriptionKey(route: route, targetID: targetID, domain: .ordered)
        let subscriptionID = LiveProxyEventSubscriptionID()

        let stream = AsyncThrowingStream<WebInspectorProxyOrderedEvent, any Error>(
            bufferingPolicy: .unbounded
        ) { continuation in
            let task = Task {
                guard await eventSubscriptions.registerOrdered(
                    key,
                    id: subscriptionID,
                    continuation: continuation
                ) else {
                    return
                }
                for await event in transportFeed.events {
                    guard Task.isCancelled == false else {
                        break
                    }
                    do {
                        continuation.yield(WebInspectorProxyOrderedEvent(
                            sequence: event.sequence,
                            event: try await projectedOrderedEvent(
                                event,
                                route: route,
                                targetID: targetID
                            )
                        ))
                    } catch {
                        let failure = WebInspectorProxyTerminalFailure.eventDecodingFailed(
                            method: event.method,
                            error: error
                        )
                        await terminalFailureHandler(failure)
                        return
                    }
                }
                if let error = await transport.terminalFailure {
                    let failure = WebInspectorProxyTerminalFailure.transportFailed(error)
                    await terminalFailureHandler(failure)
                    continuation.finish(throwing: failure.publicError)
                } else {
                    continuation.finish()
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
                Task {
                    await eventSubscriptions.cancel(key, id: subscriptionID)
                }
            }
        }
        return WebInspectorProxyOrderedEventFeed(
            initialSequence: transportFeed.initialSequence,
            events: stream
        )
    }

    package func waitForEventSubscription(
        route: RoutingTargetID,
        targetID: WebInspectorTarget.ID,
        domain: WebInspectorProxyEventDomain
    ) async {
        await eventSubscriptions.waitForActiveSubscriber(
            LiveProxyEventSubscriptionKey(route: route, targetID: targetID, domain: domain)
        )
    }

    package func waitForEventSubscriptions(
        route: RoutingTargetID,
        targetID: WebInspectorTarget.ID,
        domain: WebInspectorProxyEventDomain,
        minimumCount: Int
    ) async {
        await eventSubscriptions.waitForActiveSubscribers(
            LiveProxyEventSubscriptionKey(route: route, targetID: targetID, domain: domain),
            minimumCount: minimumCount
        )
    }

    package func eventSubscriptionBookkeepingCountForTesting() async -> Int {
        await eventSubscriptions.bookkeepingCount
    }

    package func eventSubscriptionWaiterCountForTesting() async -> Int {
        await eventSubscriptions.waiterCount
    }

    package func waitForEventSubscriptionWaiterForTesting() async {
        await eventSubscriptions.waitForWaiterRegistration()
    }

    package func exerciseCancelledSubscriptionRegistrationForTesting(
        ordered: Bool,
        route: RoutingTargetID,
        targetID: WebInspectorTarget.ID
    ) async -> Bool {
        let id = LiveProxyEventSubscriptionID()
        if ordered {
            let key = LiveProxyEventSubscriptionKey(
                route: route,
                targetID: targetID,
                domain: .ordered
            )
            let pair = AsyncThrowingStream<WebInspectorProxyOrderedEvent, any Error>.makeStream()
            await eventSubscriptions.cancel(key, id: id)
            let registered = await eventSubscriptions.registerOrdered(
                key,
                id: id,
                continuation: pair.continuation
            )
            let bookkeepingCount = await eventSubscriptions.bookkeepingCount
            return registered == false && bookkeepingCount == 0
        }
        let key = LiveProxyEventSubscriptionKey(
            route: route,
            targetID: targetID,
            domain: .network
        )
        let pair = AsyncStream<WebInspectorProxyEvent>.makeStream()
        await eventSubscriptions.cancel(key, id: id)
        let registered = await eventSubscriptions.registerDomain(
            key,
            id: id,
            continuation: pair.continuation
        )
        let bookkeepingCount = await eventSubscriptions.bookkeepingCount
        return registered == false && bookkeepingCount == 0
    }

    package nonisolated func events(
        route: RoutingTargetID,
        targetID: WebInspectorTarget.ID,
        domain: WebInspectorProxyEventDomain,
        terminalFailureHandler: @escaping WebInspectorProxyTerminalFailureHandler
    ) -> AsyncStream<WebInspectorProxyEvent> {
        AsyncStream<WebInspectorProxyEvent> { continuation in
            let key = LiveProxyEventSubscriptionKey(route: route, targetID: targetID, domain: domain)
            let subscriptionID = LiveProxyEventSubscriptionID()
            let task = Task {
                let stream = await transport.events(for: protocolDomain(for: domain))
                guard await eventSubscriptions.registerDomain(
                    key,
                    id: subscriptionID,
                    continuation: continuation
                ) else {
                    return
                }
                for await event in stream {
                    guard Task.isCancelled == false else {
                        break
                    }
                    do {
                        let lifecycleTarget = lifecycleTarget(for: event, route: route, targetID: targetID)
                        let proxyEvent = try LiveProxyEventDecoder.proxyEvent(
                            from: event,
                            route: route,
                            targetID: targetID,
                            lifecycleTarget: lifecycleTarget
                        )
                        guard await shouldDeliver(event, to: route) else {
                            continue
                        }
                        continuation.yield(proxyEvent)
                    } catch {
                        let failure = WebInspectorProxyTerminalFailure.eventDecodingFailed(
                            method: event.method,
                            error: error
                        )
                        await terminalFailureHandler(failure)
                        break
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
                Task {
                    await eventSubscriptions.cancel(key, id: subscriptionID)
                }
            }
        }
    }

    private func mapTransportError(_ error: any Error, domain: String, method: String) -> any Error {
        guard let transportError = error as? TransportSession.Error else {
            return error
        }
        switch transportError {
        case .transportClosed:
            return WebInspectorProxyError.closed
        case let .eventDecodingFailed(method, message):
            return WebInspectorProxyError.disconnected(
                "Failed to decode \(method): \(message)"
            )
        case .messageDecodingFailed, .nativeAttachmentInvalidated:
            return WebInspectorProxyTerminalFailure.transportFailed(transportError).publicError
        case let .replyTimeout(method, _):
            return WebInspectorProxyError.timeout(domain: domain, method: method)
        case let .remoteError(method, _, message):
            return WebInspectorProxyError.commandFailed(domain: domain, method: method, message: message)
        case .malformedMessage,
             .missingMainPageTarget,
             .missingTarget,
             .inspectedPageProcessTerminated:
            return WebInspectorProxyError.commandFailed(
                domain: domain,
                method: method,
                message: "\(transportError)"
            )
        }
    }

    private nonisolated func targetScopeRawValue(
        for route: RoutingTargetID
    ) async -> String? {
        guard case let .target(rawValue) = route.storage else {
            return nil
        }
        let targetID = ProtocolTarget.ID(rawValue)
        let snapshot = await transport.snapshot()
        if targetID == snapshot.currentMainPageTargetID {
            return nil
        }
        if let record = snapshot.targetsByID[targetID],
           record.kind == .page,
           record.parentFrameID == nil {
            return nil
        }
        return rawValue
    }

    private nonisolated func shouldDeliver(_ event: ProtocolEvent, to route: RoutingTargetID) async -> Bool {
        switch route.storage {
        case let .target(rawValue):
            if let targetID = event.targetID {
                return targetID.rawValue == rawValue
            }
            let snapshot = await transport.snapshot()
            return snapshot.currentMainPageTargetID?.rawValue == rawValue
        case .currentPage:
            if event.domain == .network,
               let membership = event.networkPageMembership {
                return membership == .currentPage
            }
            if event.domain == .page,
               let belongedToCurrentPage = event.rootPageBelongedToCurrentPage {
                return belongedToCurrentPage
            }
            if event.domain == .dom,
               event.method == "DOM.documentUpdated",
               event.targetRecord?.kind == .frame {
                return false
            }
            if event.domain == .inspector,
               event.targetRecord?.kind == .frame {
                return false
            }
            if event.destroyedCurrentMainPageTarget
                || event.destroyedProvisionalTargetInCurrentPageHierarchy
                || event.detachedCurrentPageFrameTarget {
                return true
            }
            if event.belongedToCurrentPage {
                return true
            }
            let snapshot = await transport.snapshot()
            if event.domain == .target,
               event.method == "Target.targetDestroyed" {
                // The registry has already dropped the destroyed record, so
                // route by event-time facts retained by the transport.
                return event.destroyedCurrentMainPageTarget
                    || event.destroyedProvisionalTargetInCurrentPageHierarchy
            }
            if event.domain == .page,
               event.method == "Page.frameDetached",
               event.detachedCurrentPageFrameTarget {
                return true
            }
            guard let currentMainPageTargetID = snapshot.currentMainPageTargetID else {
                return false
            }
            guard let targetID = event.targetID else {
                return true
            }
            if targetID == currentMainPageTargetID {
                return true
            }
            guard let record = snapshot.targetsByID[targetID] else {
                return false
            }
            // WebKit may report subframe domain activity on frame targets while
            // WebInspectorKit exposes a semantic current page.
            switch event.domain {
            case .dom:
                guard event.method != "DOM.documentUpdated" else {
                    return false
                }
                return isCurrentPageFrameTarget(record)
            case .inspector:
                // Inspector excludes frame targets in WebKit's protocol. A
                // frame-origin inspect event is not rewritten into a page event.
                return false
            case .network:
                // WebKit's page/ProxyingNetworkAgent owns process-wide
                // Network.enable. This branch only projects target-wrapped
                // frame Network events if WebKit emits them.
                return isCurrentPageFrameTarget(record)
            case .css:
                return isCurrentPageFrameTarget(record)
            case .console:
                return isCurrentPageFrameTarget(record)
            case .runtime:
                return isCurrentPageFrameTarget(record)
            case .page:
                return isCurrentPageFrameTarget(record)
            default:
                return false
            }
        }
    }

    private nonisolated func projectedOrderedEvent(
        _ event: ProtocolEvent,
        route: RoutingTargetID,
        targetID: WebInspectorTarget.ID
    ) async throws -> WebInspectorProxyEvent? {
        switch event.domain {
        case .target, .dom, .inspector, .css, .network, .console, .runtime, .page:
            break
        case .storage, .other:
            return nil
        }
        let lifecycleTarget = lifecycleTarget(for: event, route: route, targetID: targetID)
        let proxyEvent = try LiveProxyEventDecoder.proxyEvent(
            from: event,
            route: route,
            targetID: targetID,
            lifecycleTarget: lifecycleTarget
        )
        guard shouldDeliverOrderedEvent(event, to: route) else {
            return nil
        }
        return proxyEvent
    }

    private nonisolated func shouldDeliverOrderedEvent(
        _ event: ProtocolEvent,
        to route: RoutingTargetID
    ) -> Bool {
        switch route.storage {
        case let .target(rawValue):
            return event.sourceTargetID?.rawValue == rawValue
                || event.targetID?.rawValue == rawValue
        case .currentPage:
            if event.domain == .target,
               event.method == "Target.targetCreated" {
                return false
            }
            if event.domain == .network,
               let membership = event.networkPageMembership {
                return membership == .currentPage
            }
            if event.domain == .page,
               let belongedToCurrentPage = event.rootPageBelongedToCurrentPage {
                return belongedToCurrentPage
            }
            if event.domain == .dom,
               event.method == "DOM.documentUpdated",
               event.targetRecord?.kind == .frame {
                return false
            }
            if event.domain == .inspector,
               event.targetRecord?.kind == .frame {
                return false
            }
            if event.destroyedCurrentMainPageTarget
                || event.destroyedProvisionalTargetInCurrentPageHierarchy
                || event.detachedCurrentPageFrameTarget {
                return true
            }
            return event.belongedToCurrentPage
        }
    }

    private nonisolated func isCurrentPageFrameTarget(
        _ record: ProtocolTarget.Record
    ) -> Bool {
        // Frame targets are inventoried by the inspected page's
        // WebPageInspectorController. Page topology is payload state, not the
        // ownership boundary, and can legitimately arrive after domain events.
        record.kind == .frame && !record.isProvisional
    }

    private nonisolated func lifecycleTarget(
        for event: ProtocolEvent,
        route: RoutingTargetID,
        targetID: WebInspectorTarget.ID
    ) -> WebInspectorLifecycleTarget? {
        guard event.domain == .target,
              event.method == "Target.didCommitProvisionalTarget",
              let record = event.targetRecord else {
            return nil
        }
        return WebInspectorLifecycleTarget(
            semanticID: semanticTargetID(for: route, targetID: targetID),
            record: record
        )
    }

    private nonisolated func semanticTargetID(
        for route: RoutingTargetID,
        targetID: WebInspectorTarget.ID
    ) -> WebInspectorTarget.ID {
        switch route.storage {
        case .currentPage:
            .currentPage
        case .target:
            targetID
        }
    }
}

private func protocolDomain(for domain: WebInspectorProxyEventDomain) -> ProtocolDomain {
    switch domain {
    case .ordered:
        preconditionFailure("Ordered events are not a protocol domain.")
    case .target:
        .target
    case .dom:
        .dom
    case .inspector:
        .inspector
    case .css:
        .css
    case .network:
        .network
    case .console:
        .console
    case .runtime:
        .runtime
    case .page:
        .page
    }
}

private struct LiveProxyEventSubscriptionKey: Hashable, Sendable {
    var route: RoutingTargetID
    var targetID: WebInspectorTarget.ID
    var domain: WebInspectorProxyEventDomain
}

private struct LiveProxyEventSubscriptionID: Hashable, Sendable {
    var rawValue = UUID()
}

private actor LiveProxyEventSubscriptions {
    typealias DomainContinuation = AsyncStream<WebInspectorProxyEvent>.Continuation
    typealias OrderedContinuation = AsyncThrowingStream<
        WebInspectorProxyOrderedEvent,
        any Error
    >.Continuation

    private struct Waiter {
        let id: UInt64
        let minimumCount: Int
        let promise: ReplyPromise<Void>
    }

    private struct WaiterRegistrationWaiter {
        let id: UInt64
        let promise: ReplyPromise<Void>
    }

    private var activeSubscriberIDs: [LiveProxyEventSubscriptionKey: Set<LiveProxyEventSubscriptionID>] = [:]
    private var domainContinuations: [LiveProxyEventSubscriptionID: DomainContinuation] = [:]
    private var orderedContinuations: [LiveProxyEventSubscriptionID: OrderedContinuation] = [:]
    private var cancelledSubscriptionIDs: Set<LiveProxyEventSubscriptionID> = []
    private var waiters: [LiveProxyEventSubscriptionKey: [Waiter]] = [:]
    private var nextWaiterID: UInt64 = 0
    private var waiterRegistrationWaiters: [WaiterRegistrationWaiter] = []
    private var nextWaiterRegistrationWaiterID: UInt64 = 0
    private var isFinished = false
    private var terminalError: WebInspectorProxyError?

    var bookkeepingCount: Int {
        activeSubscriberIDs.values.reduce(0) { $0 + $1.count }
            + domainContinuations.count
            + orderedContinuations.count
            + cancelledSubscriptionIDs.count
    }

    var waiterCount: Int {
        waiters.values.reduce(0) { $0 + $1.count }
    }

    func waitForWaiterRegistration() async {
        guard waiterCount == 0, isFinished == false else {
            return
        }
        let id = nextWaiterRegistrationWaiterID
        nextWaiterRegistrationWaiterID += 1
        let waiter = WaiterRegistrationWaiter(id: id, promise: ReplyPromise<Void>())
        waiterRegistrationWaiters.append(waiter)
        defer {
            waiterRegistrationWaiters.removeAll { $0.id == id }
        }
        _ = try? await waiter.promise.value()
    }

    func registerDomain(
        _ key: LiveProxyEventSubscriptionKey,
        id: LiveProxyEventSubscriptionID,
        continuation: DomainContinuation
    ) -> Bool {
        guard isFinished == false else {
            continuation.finish()
            return false
        }
        guard cancelledSubscriptionIDs.remove(id) == nil else {
            continuation.finish()
            return false
        }
        domainContinuations[id] = continuation
        register(key, id: id)
        return true
    }

    func registerOrdered(
        _ key: LiveProxyEventSubscriptionKey,
        id: LiveProxyEventSubscriptionID,
        continuation: OrderedContinuation
    ) -> Bool {
        guard isFinished == false else {
            continuation.finish(throwing: terminalError)
            return false
        }
        guard cancelledSubscriptionIDs.remove(id) == nil else {
            continuation.finish()
            return false
        }
        orderedContinuations[id] = continuation
        register(key, id: id)
        return true
    }

    private func register(_ key: LiveProxyEventSubscriptionKey, id: LiveProxyEventSubscriptionID) {
        let inserted = activeSubscriberIDs[key, default: []].insert(id).inserted
        precondition(inserted, "Live event subscription identity was registered twice.")
        guard let pending = waiters.removeValue(forKey: key) else {
            return
        }
        let count = activeSubscriberIDs[key, default: []].count
        var remaining: [Waiter] = []
        for waiter in pending {
            if count >= waiter.minimumCount {
                waiter.promise.fulfill(.success(()))
            } else {
                remaining.append(waiter)
            }
        }
        if remaining.isEmpty == false {
            waiters[key] = remaining
        }
    }

    func cancel(_ key: LiveProxyEventSubscriptionKey, id: LiveProxyEventSubscriptionID) {
        guard isFinished == false else {
            return
        }
        domainContinuations[id] = nil
        orderedContinuations[id] = nil
        guard var ids = activeSubscriberIDs[key],
              ids.remove(id) != nil else {
            cancelledSubscriptionIDs.insert(id)
            return
        }
        if ids.isEmpty {
            activeSubscriberIDs[key] = nil
        } else {
            activeSubscriberIDs[key] = ids
        }
    }

    func waitForActiveSubscriber(_ key: LiveProxyEventSubscriptionKey) async {
        await waitForActiveSubscribers(key, minimumCount: 1)
    }

    func waitForActiveSubscribers(_ key: LiveProxyEventSubscriptionKey, minimumCount: Int) async {
        guard isFinished == false else {
            return
        }
        guard activeSubscriberIDs[key, default: []].count < minimumCount else {
            return
        }
        let waiterID = nextWaiterID
        nextWaiterID += 1
        let waiter = Waiter(
            id: waiterID,
            minimumCount: minimumCount,
            promise: ReplyPromise<Void>()
        )
        addWaiter(waiter, key: key)
        _ = try? await waiter.promise.value()
        removeWaiter(waiterID, key: key)
    }

    func finish(throwing error: WebInspectorProxyError?) {
        guard isFinished == false else {
            return
        }
        isFinished = true
        terminalError = error
        activeSubscriberIDs.removeAll()
        cancelledSubscriptionIDs.removeAll()
        let domainContinuations = Array(domainContinuations.values)
        self.domainContinuations.removeAll()
        let orderedContinuations = Array(orderedContinuations.values)
        self.orderedContinuations.removeAll()
        let pending = waiters.values.flatMap { $0 }
        waiters.removeAll()
        let registrationWaiters = waiterRegistrationWaiters
        waiterRegistrationWaiters.removeAll()
        for waiter in pending {
            waiter.promise.fulfill(.success(()))
        }
        for waiter in registrationWaiters {
            waiter.promise.fulfill(.success(()))
        }
        for continuation in domainContinuations {
            continuation.finish()
        }
        for continuation in orderedContinuations {
            continuation.finish(throwing: error)
        }
    }

    private func addWaiter(_ waiter: Waiter, key: LiveProxyEventSubscriptionKey) {
        guard isFinished == false else {
            waiter.promise.fulfill(.success(()))
            return
        }
        waiters[key, default: []].append(waiter)
        let registrationWaiters = waiterRegistrationWaiters
        waiterRegistrationWaiters.removeAll()
        for waiter in registrationWaiters {
            waiter.promise.fulfill(.success(()))
        }
    }

    private func removeWaiter(_ id: UInt64, key: LiveProxyEventSubscriptionKey) {
        guard var pending = waiters[key],
              let index = pending.firstIndex(where: { $0.id == id }) else {
            return
        }
        pending.remove(at: index)
        if pending.isEmpty {
            waiters[key] = nil
        } else {
            waiters[key] = pending
        }
    }
}
