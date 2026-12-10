import Foundation
import WebInspectorProxyKit

enum WebInspectorEnabledDomain: Hashable, Sendable {
    case inspector
    case page
    case console
    case network
    case runtime
    case css

    var rawValue: String {
        switch self {
        case .inspector:
            return "Inspector"
        case .page:
            return "Page"
        case .console:
            return "Console"
        case .network:
            return "Network"
        case .runtime:
            return "Runtime"
        case .css:
            return "CSS"
        }
    }

    // Once enable succeeds the lease owns a disable, even if the Inspector handshake fails.
    fileprivate func enable(on target: WebInspectorTarget) async throws -> WebInspectorProxyError? {
        switch self {
        case .inspector:
            try await target.inspector.enable()
            do {
                try await target.inspector.initialized()
            } catch let error as WebInspectorProxyError {
                return error
            } catch {
                return commandFailed(method: "initialized", error: error)
            }
        case .page:
            try await target.page.enable()
        case .console:
            try await target.console.enable()
        case .network:
            try await target.network.enable()
        case .runtime:
            try await target.runtime.enable()
        case .css:
            try await target.css.enable()
        }
        return nil
    }

    fileprivate func disable(on target: WebInspectorTarget) async throws {
        switch self {
        case .inspector:
            try await target.inspector.disable()
        case .page:
            try await target.page.disable()
        case .console:
            try await target.console.disable()
        case .network:
            try await target.network.disable()
        case .runtime:
            try await target.runtime.disable()
        case .css:
            try await target.css.disable()
        }
    }

    fileprivate func commandFailed(method: String, error: any Error) -> WebInspectorProxyError {
        .commandFailed(
            domain: rawValue,
            method: method,
            message: String(describing: error)
        )
    }
}

private struct WebInspectorDomainEnablementKey: Hashable, Sendable {
    var targetID: WebInspectorTarget.ID
    var pageBinding: String?
    var domain: WebInspectorEnabledDomain

    init(target: WebInspectorTarget, domain: WebInspectorEnabledDomain) {
        targetID = target.id
        pageBinding = domain == .page && target.kind == .page
            ? nil
            : target.pageBindingID
        self.domain = domain
    }
}

#if DEBUG
private struct AcquireWaitingForDisableWaiterForTesting: Sendable {
    var minimumSequence: UInt64
    var continuation: CheckedContinuation<Void, Never>
}
#endif

actor WebInspectorDomainEnablementRegistry {
    private enum Entry: Sendable {
        case enabling(count: Int, generation: Int, task: Task<WebInspectorProxyError?, any Error>)
        case enabled(count: Int, initializationError: WebInspectorProxyError?)
        case disabling(generation: Int, task: Task<WebInspectorProxyError?, Never>)
    }

    private var entries: [WebInspectorDomainEnablementKey: Entry]
    private var nextGeneration: Int
#if DEBUG
    private var acquireWaitingForDisableSequenceForTestingStorage: UInt64
    private var acquireWaitingForDisableWaitersForTesting: [AcquireWaitingForDisableWaiterForTesting]
#endif

    init() {
        entries = [:]
        nextGeneration = 0
#if DEBUG
        acquireWaitingForDisableSequenceForTestingStorage = 0
        acquireWaitingForDisableWaitersForTesting = []
#endif
    }

    func acquireStyleAccess(on target: WebInspectorTarget) async throws {
        guard case .page = target.kind else {
            try await acquire(.css, on: target)
            return
        }

        try await acquire(.page, on: target)
        do {
            try await acquire(.css, on: target)
        } catch {
            if let rollbackError = await release(.page, on: target) {
                WebInspectorDataKitLog.debug(
                    "style access Page rollback failed target=\(target.id.rawValue) error=\(String(describing: rollbackError))"
                )
            }
            throw error
        }
    }

    func releaseStyleAccess(on target: WebInspectorTarget) async -> WebInspectorProxyError? {
        let cssError = await release(.css, on: target)
        guard case .page = target.kind else {
            return cssError
        }
        let pageError = await release(.page, on: target)
        return cssError ?? pageError
    }

    func discardStyleAccess(on target: WebInspectorTarget) {
        discardLease(.css, on: target)
        guard case .page = target.kind else {
            return
        }
        discardLease(.page, on: target)
    }

#if DEBUG
    var acquireWaitingForDisableSequenceForTesting: UInt64 {
        acquireWaitingForDisableSequenceForTestingStorage
    }

    func waitForAcquireWaitingForDisableForTesting(
        after baselineSequence: UInt64,
        count: UInt64 = 1
    ) async {
        let minimumSequence = baselineSequence + count
        guard acquireWaitingForDisableSequenceForTestingStorage < minimumSequence else {
            return
        }

        await withCheckedContinuation { continuation in
            if acquireWaitingForDisableSequenceForTestingStorage >= minimumSequence {
                continuation.resume()
            } else {
                acquireWaitingForDisableWaitersForTesting.append(AcquireWaitingForDisableWaiterForTesting(
                    minimumSequence: minimumSequence,
                    continuation: continuation
                ))
            }
        }
    }
#endif

    @discardableResult
    func acquire(_ domain: WebInspectorEnabledDomain, on target: WebInspectorTarget) async throws -> WebInspectorProxyError? {
        let key = WebInspectorDomainEnablementKey(target: target, domain: domain)

        switch entries[key] {
        case let .enabled(count, initializationError):
            entries[key] = .enabled(count: count + 1, initializationError: initializationError)
            WebInspectorDataKitLog.debug(
                "domain acquire shared domain=\(domain.rawValue) target=\(target.id.rawValue) count=\(count + 1)"
            )
            return initializationError
        case let .enabling(count, generation, task):
            entries[key] = .enabling(count: count + 1, generation: generation, task: task)
            WebInspectorDataKitLog.debug(
                "domain acquire pending domain=\(domain.rawValue) target=\(target.id.rawValue) count=\(count + 1)"
            )
            return try await finishEnabling(key: key, domain: domain, generation: generation, task: task)
        case let .disabling(generation, task):
            WebInspectorDataKitLog.debug(
                "domain acquire waits for disable domain=\(domain.rawValue) target=\(target.id.rawValue)"
            )
            recordAcquireWaitingForDisableForTesting()
            if let error = await finishDisabling(key: key, domain: domain, generation: generation, task: task) {
                throw error
            }
            return try await acquire(domain, on: target)
        case nil:
            let generation = nextGeneration
            nextGeneration += 1
            let task = Task<WebInspectorProxyError?, any Error> {
                try await domain.enable(on: target)
            }
            entries[key] = .enabling(count: 1, generation: generation, task: task)
            WebInspectorDataKitLog.debug("domain enable start domain=\(domain.rawValue) target=\(target.id.rawValue)")
            return try await finishEnabling(key: key, domain: domain, generation: generation, task: task)
        }
    }

    func release(_ domain: WebInspectorEnabledDomain, on target: WebInspectorTarget) async -> WebInspectorProxyError? {
        let key = WebInspectorDomainEnablementKey(target: target, domain: domain)

        switch entries[key] {
        case let .enabled(count, initializationError):
            precondition(count > 0, "WebInspector domain enablement count must be positive.")
            if count > 1 {
                entries[key] = .enabled(count: count - 1, initializationError: initializationError)
                WebInspectorDataKitLog.debug(
                    "domain release shared domain=\(domain.rawValue) target=\(target.id.rawValue) count=\(count - 1)"
                )
                return nil
            }
            let generation = nextGeneration
            nextGeneration += 1
            let task = Task<WebInspectorProxyError?, Never> {
                await Self.disable(domain, on: target)
            }
            entries[key] = .disabling(generation: generation, task: task)
            WebInspectorDataKitLog.debug("domain disable start domain=\(domain.rawValue) target=\(target.id.rawValue)")
            return await finishDisabling(key: key, domain: domain, generation: generation, task: task)
        case let .enabling(count, generation, task):
            precondition(count > 0, "WebInspector domain enablement count must be positive.")
            if count > 1 {
                entries[key] = .enabling(count: count - 1, generation: generation, task: task)
                WebInspectorDataKitLog.debug(
                    "domain release pending domain=\(domain.rawValue) target=\(target.id.rawValue) count=\(count - 1)"
                )
            } else {
                let disableGeneration = nextGeneration
                nextGeneration += 1
                let disableTask = Task<WebInspectorProxyError?, Never> {
                    await Self.disableAfterPendingEnable(domain, on: target, task: task)
                }
                entries[key] = .disabling(generation: disableGeneration, task: disableTask)
                WebInspectorDataKitLog.debug("domain release pending cancelled domain=\(domain.rawValue) target=\(target.id.rawValue)")
                return await finishDisabling(
                    key: key,
                    domain: domain,
                    generation: disableGeneration,
                    task: disableTask
                )
            }
            return nil
        case .disabling:
            preconditionFailure("Releasing WebInspector domain enablement while disable is already in flight.")
        case nil:
            preconditionFailure("Releasing WebInspector domain enablement without a matching acquire.")
        }
    }

    func discardLease(_ domain: WebInspectorEnabledDomain, on target: WebInspectorTarget) {
        let key = WebInspectorDomainEnablementKey(target: target, domain: domain)

        switch entries[key] {
        case let .enabled(count, initializationError):
            precondition(count > 0, "WebInspector domain enablement count must be positive.")
            if count > 1 {
                entries[key] = .enabled(count: count - 1, initializationError: initializationError)
                WebInspectorDataKitLog.debug(
                    "domain lease discarded shared domain=\(domain.rawValue) target=\(target.id.rawValue) count=\(count - 1)"
                )
            } else {
                entries[key] = nil
                WebInspectorDataKitLog.debug(
                    "domain lease discarded domain=\(domain.rawValue) target=\(target.id.rawValue)"
                )
            }
        case let .enabling(count, generation, task):
            precondition(count > 0, "WebInspector domain enablement count must be positive.")
            if count > 1 {
                entries[key] = .enabling(count: count - 1, generation: generation, task: task)
                WebInspectorDataKitLog.debug(
                    "domain lease discarded pending domain=\(domain.rawValue) target=\(target.id.rawValue) count=\(count - 1)"
                )
            } else {
                entries[key] = nil
                WebInspectorDataKitLog.debug(
                    "domain lease discarded pending domain=\(domain.rawValue) target=\(target.id.rawValue)"
                )
            }
        case .disabling:
            preconditionFailure("Discarding WebInspector domain enablement while disable is already in flight.")
        case nil:
            preconditionFailure("Discarding WebInspector domain enablement without a matching acquire.")
        }
    }

    private func recordAcquireWaitingForDisableForTesting() {
#if DEBUG
        acquireWaitingForDisableSequenceForTestingStorage += 1
        var unresolved: [AcquireWaitingForDisableWaiterForTesting] = []
        for waiter in acquireWaitingForDisableWaitersForTesting {
            if acquireWaitingForDisableSequenceForTestingStorage >= waiter.minimumSequence {
                waiter.continuation.resume()
            } else {
                unresolved.append(waiter)
            }
        }
        acquireWaitingForDisableWaitersForTesting = unresolved
#endif
    }

    private func finishEnabling(
        key: WebInspectorDomainEnablementKey,
        domain: WebInspectorEnabledDomain,
        generation: Int,
        task: Task<WebInspectorProxyError?, any Error>
    ) async throws -> WebInspectorProxyError? {
        do {
            let initializationError = try await task.value
            if case let .enabling(count, currentGeneration, _) = entries[key],
               currentGeneration == generation {
                entries[key] = .enabled(count: count, initializationError: initializationError)
                WebInspectorDataKitLog.debug(
                    "domain enable finished domain=\(domain.rawValue) target=\(key.targetID.rawValue) count=\(count)"
                )
            }
            return initializationError
        } catch {
            if case let .enabling(_, currentGeneration, _) = entries[key],
               currentGeneration == generation {
                entries[key] = nil
            }
            WebInspectorDataKitLog.debug(
                "domain enable failed domain=\(domain.rawValue) target=\(key.targetID.rawValue) error=\(String(describing: error))"
            )
            if let error = error as? WebInspectorProxyError {
                throw error
            }
            throw domain.commandFailed(method: "enable", error: error)
        }
    }

    private func finishDisabling(
        key: WebInspectorDomainEnablementKey,
        domain: WebInspectorEnabledDomain,
        generation: Int,
        task: Task<WebInspectorProxyError?, Never>
    ) async -> WebInspectorProxyError? {
        let error = await task.value
        if case let .disabling(currentGeneration, _) = entries[key],
           currentGeneration == generation {
            entries[key] = nil
            WebInspectorDataKitLog.debug(
                "domain disable registry cleared domain=\(domain.rawValue) target=\(key.targetID.rawValue)"
            )
        }
        return error
    }

    private nonisolated static func disable(
        _ domain: WebInspectorEnabledDomain,
        on target: WebInspectorTarget
    ) async -> WebInspectorProxyError? {
        if let binding = target.pageBindingID {
            let currentBinding = await target.proxy.currentPageBindingID
            guard currentBinding == binding else {
                WebInspectorDataKitLog.debug(
                    "domain disable skipped stale page binding domain=\(domain.rawValue) target=\(target.id.rawValue)"
                )
                return nil
            }
        }
        do {
            try await domain.disable(on: target)
            WebInspectorDataKitLog.debug("domain disable finished domain=\(domain.rawValue) target=\(target.id.rawValue)")
            return nil
        } catch WebInspectorProxyError.closed {
            WebInspectorDataKitLog.debug("domain disable skipped closed domain=\(domain.rawValue) target=\(target.id.rawValue)")
            return nil
        } catch WebInspectorProxyError.disconnected(_) {
            WebInspectorDataKitLog.debug("domain disable skipped disconnected domain=\(domain.rawValue) target=\(target.id.rawValue)")
            return nil
        } catch let error as WebInspectorProxyError {
            WebInspectorDataKitLog.debug(
                "domain disable failed domain=\(domain.rawValue) target=\(target.id.rawValue) error=\(String(describing: error))"
            )
            return error
        } catch {
            WebInspectorDataKitLog.debug(
                "domain disable failed domain=\(domain.rawValue) target=\(target.id.rawValue) error=\(String(describing: error))"
            )
            return domain.commandFailed(method: "disable", error: error)
        }
    }

    private nonisolated static func disableAfterPendingEnable(
        _ domain: WebInspectorEnabledDomain,
        on target: WebInspectorTarget,
        task: Task<WebInspectorProxyError?, any Error>
    ) async -> WebInspectorProxyError? {
        do {
            _ = try await task.value
        } catch {
            WebInspectorDataKitLog.debug(
                "domain release pending skipped disable domain=\(domain.rawValue) target=\(target.id.rawValue) error=\(String(describing: error))"
            )
            return nil
        }
        return await disable(domain, on: target)
    }
}
