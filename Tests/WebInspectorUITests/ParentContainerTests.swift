#if canImport(UIKit)
import ObservationBridge
import Testing
@testable import WebInspectorDataKit
@testable import WebInspectorUIConsole
import WebInspectorProxyKit
import WebInspectorProxyKitTesting
import UIKit
@testable import WebInspectorKit
@testable import WebInspectorUINetwork
@testable import WebInspectorUIDOM
@testable import WebInspectorUIBase

extension WebInspectorUIRenderingTests {
@MainActor
@Suite
struct ParentContainerTests {
    private struct AttachmentFailure: Error {}

    private enum PickerShutdownRaceResult: Sendable {
        case shutdownIntentRegistered
        case retirementCompleted
    }

    @Test
    func sessionAndViewControllerUseBuiltInTabsByDefault() {
        let session = WebInspectorSession()
        let viewController = WebInspectorViewController()

        #expect(session.interface.tabs == [.dom, .network, .console])
        #expect(viewController.session.interface.tabs == [.dom, .network, .console])
        #expect(session.pageUserInterfaceStyle == .unspecified)
        if #available(iOS 26.0, *) {
            #expect(viewController.drawsBackground)
        }
    }

    @Test
    func pageUserInterfaceStyleUsesWebKitLightnessThreshold() {
        let traits = UITraitCollection(userInterfaceStyle: .light)

        #expect(WebInspectorPageUserInterfaceStyle.style(for: .white, in: traits) == .light)
        #expect(WebInspectorPageUserInterfaceStyle.style(for: .black, in: traits) == .dark)
        #expect(WebInspectorPageUserInterfaceStyle.style(for: .clear, in: traits) == .unspecified)
        #expect(WebInspectorPageUserInterfaceStyle.style(for: nil, in: traits) == .unspecified)
    }

    @Test
    func pageUserInterfaceStyleResolvesDynamicColorsWithWebViewTraits() {
        let dynamicColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? .black : .white
        }

        #expect(
            WebInspectorPageUserInterfaceStyle.style(
                for: dynamicColor,
                in: UITraitCollection(userInterfaceStyle: .light)
            ) == .light
        )
        #expect(
            WebInspectorPageUserInterfaceStyle.style(
                for: dynamicColor,
                in: UITraitCollection(userInterfaceStyle: .dark)
            ) == .dark
        )
    }

    @Test
    func sessionUpdatesPageUserInterfaceStyleFromPageObserver() async throws {
        let observerRecorder = PageUserInterfaceStyleObserverRecorder(styleOnStart: .dark)
        let session = makeSessionWithNoOpAttachment()

        try await attach(
            session,
            makePageUserInterfaceStyleObserver: observerRecorder.makeObserver
        )
        let styleObservation = await observePageUserInterfaceStyle(in: session)
        defer { styleObservation.cancel() }

        #expect(await styleObservation.values.waitUntilValue(UIUserInterfaceStyle.dark.rawValue))

        let observer = try #require(observerRecorder.observers.first)
        observer.publish(.light)
        #expect(await styleObservation.values.waitUntilValue(UIUserInterfaceStyle.light.rawValue))
    }

    @Test
    func sessionClearsPageUserInterfaceStyleAndStopsObservingOnDetach() async throws {
        let observerRecorder = PageUserInterfaceStyleObserverRecorder(styleOnStart: .dark)
        let session = makeSessionWithNoOpAttachment()

        try await attach(
            session,
            makePageUserInterfaceStyleObserver: observerRecorder.makeObserver
        )
        let observer = try #require(observerRecorder.observers.first)
        #expect(observer.isStarted)
        #expect(session.pageUserInterfaceStyle == .dark)

        await session.detach()

        #expect(observer.isInvalidated)
        #expect(session.hasPageUserInterfaceStyleObserverForTesting == false)
        #expect(session.pageUserInterfaceStyle == .unspecified)
        observer.publish(.light)
        #expect(session.pageUserInterfaceStyle == .unspecified)
    }

    @Test
    func sessionClearsPageUserInterfaceStyleAsSoonAsTheAttachmentIsReplaced() async throws {
        let observerRecorder = PageUserInterfaceStyleObserverRecorder(styleOnStart: .dark)
        let session = makeSessionWithNoOpAttachment()
        let inspector = try #require(session.inspector)

        try await attach(
            session,
            makePageUserInterfaceStyleObserver: observerRecorder.makeObserver
        )
        let observer = try #require(observerRecorder.observers.first)
        #expect(session.pageUserInterfaceStyle == .dark)

        // The style of the page that is being left is dropped when the call
        // is made, not when the next attachment is ready.
        inspector.detach()
        #expect(observer.isInvalidated)
        #expect(session.pageUserInterfaceStyle == .unspecified)
        await inspector.waitUntilIdle()
    }

    @Test
    func sessionClearsPageUserInterfaceStyleAndStopsObservingWhenAttachFails() async throws {
        let observerRecorder = PageUserInterfaceStyleObserverRecorder(styleOnStart: .dark)
        let session = makeSessionWithNoOpAttachment()

        try await attach(
            session,
            makePageUserInterfaceStyleObserver: observerRecorder.makeObserver
        )
        let observer = try #require(observerRecorder.observers.first)
        #expect(observer.isStarted)
        #expect(session.pageUserInterfaceStyle == .dark)

        do {
            try await attach(
                session,
                perform: {
                    throw AttachmentFailure()
                },
                makePageUserInterfaceStyleObserver: observerRecorder.makeObserver
            )
            Issue.record("Expected attach to fail")
        } catch {
            #expect(error is AttachmentFailure)
        }

        #expect(observerRecorder.observers.count == 1)
        #expect(observer.isInvalidated)
        #expect(session.hasPageUserInterfaceStyleObserverForTesting == false)
        #expect(session.pageUserInterfaceStyle == .unspecified)
        observer.publish(.light)
        #expect(session.pageUserInterfaceStyle == .unspecified)
    }

    @Test
    func staleAttachCompletionDoesNotReplaceNewerAttach() async throws {
        let observerRecorder = PageUserInterfaceStyleObserverRecorder(styleOnStart: .dark)
        let session = makeSessionWithNoOpAttachment()
        let firstAttachStarted = WebInspectorTestGate()
        let firstAttachGate = WebInspectorTestGate()

        let firstAttach = Task { @MainActor in
            try await session.attachForTesting(
                makeContainer: { [self] in
                    await firstAttachStarted.open()
                    // The session cancels an attachment that a later call
                    // supersedes, and waits for it to end.
                    await withTaskCancellationHandler {
                        await firstAttachGate.wait()
                    } onCancel: {
                        Task { await firstAttachGate.open() }
                    }
                    return try await makeFakeContainer()
                },
                makePageUserInterfaceStyleObserver: observerRecorder.makeObserver
            )
        }
        await firstAttachStarted.wait()

        var secondContext: WebInspectorContext?
        try await session.attachForTesting(
            makeContainer: { [self] in
                let container = try await makeFakeContainer()
                secondContext = container.mainContext
                return container
            },
            makePageUserInterfaceStyleObserver: observerRecorder.makeObserver
        )
        let installedSecondContext = try #require(secondContext)

        await firstAttachGate.open()
        do {
            try await firstAttach.value
            Issue.record("Expected superseded attach to be cancelled.")
        } catch is CancellationError {
        }

        #expect(session.context === installedSecondContext)
        #expect(observerRecorder.observers.count == 1)
        #expect(observerRecorder.observers.first?.isStarted == true)
        #expect(observerRecorder.observers.first?.isInvalidated == false)
        #expect(session.pageUserInterfaceStyle == .dark)
    }

    @Test
    func detachInvalidatesInFlightAttachCompletion() async throws {
        let observerRecorder = PageUserInterfaceStyleObserverRecorder(styleOnStart: .dark)
        let session = makeSessionWithNoOpAttachment()
        let attachStarted = WebInspectorTestGate()
        let attachGate = WebInspectorTestGate()

        let attachTask = Task { @MainActor in
            try await session.attachForTesting(
                makeContainer: { [self] in
                    await attachStarted.open()
                    // Detaching cancels the attachment that is starting and
                    // waits for it to end.
                    await withTaskCancellationHandler {
                        await attachGate.wait()
                    } onCancel: {
                        Task { await attachGate.open() }
                    }
                    return try await makeFakeContainer()
                },
                makePageUserInterfaceStyleObserver: observerRecorder.makeObserver
            )
        }
        await attachStarted.wait()

        await session.detach()
        let detachedContext = session.context

        await attachGate.open()
        do {
            try await attachTask.value
            Issue.record("Expected attach completion after detach to be cancelled.")
        } catch is CancellationError {
        }

        #expect(session.context === detachedContext)
        #expect(session.context.state == .detached)
        #expect(observerRecorder.observers.isEmpty)
        #expect(session.hasPageUserInterfaceStyleObserverForTesting == false)
        #expect(session.pageUserInterfaceStyle == .unspecified)
    }

    @Test
    func attachAdvancesContextEpochAndEvictsRootPresentationContent() async throws {
        let session = makeSessionWithNoOpAttachment()
        let viewController = WebInspectorViewController(session: session)
        let contentStore = viewController.presentationContentStoreForTesting
        let initialContextRevision = session.interface.contextBoundContentRevision
        _ = WebInspectorTab.ContentFactory.makeViewController(
            for: .dom,
            session: session,
            contentStore: contentStore,
            hostLayout: .compact
        )
        _ = WebInspectorTab.ContentFactory.makeViewController(
            for: .network,
            session: session,
            contentStore: contentStore,
            hostLayout: .regular
        )
        #expect(contentStore.contentCountForTesting > 0)

        var installedContext: WebInspectorContext?
        try await session.attachForTesting {
            let container = try await makeFakeContainer()
            installedContext = container.mainContext
            return container
        }

        let context = try #require(installedContext)
        #expect(session.context === context)
        #expect(session.interface.contextBoundContentRevision > initialContextRevision)
        contentStore.prepare(for: session.interface.contextBoundContentRevision)
        #expect(contentStore.contentCountForTesting == 0)
    }

    @Test
    func viewControllerFollowsAnInspectorThatIsAttachedDirectly() async throws {
        let inspector = WebInspector()
        let viewController = WebInspectorViewController(inspector: inspector, tabs: [.network, .dom])
        let session = viewController.session
        let initialContextRevision = session.interface.contextBoundContentRevision
        #expect(viewController.inspector === inspector)
        #expect(session.interface.tabs == [.network, .dom])

        var installedContext: WebInspectorContext?
        let wasApplied = try await inspector.attachAndWait(makeContainer: { [self] in
            let container = try await makeFakeContainer()
            installedContext = container.mainContext
            return container
        })

        #expect(wasApplied)
        #expect(session.context === installedContext)
        #expect(session.interface.contextBoundContentRevision > initialContextRevision)
        await inspector.detachAndWait()
        #expect(session.context.state == .detached)
    }

    @Test
    func inspectorKeepsItsPresentationStateAcrossViewControllers() {
        let inspector = WebInspector()
        let customTab = makeNoOpTab()
        var first: WebInspectorViewController? = WebInspectorViewController(
            inspector: inspector,
            tabs: [.dom, .network, customTab]
        )
        first?.session.interface.selectTab(.network)
        first = nil

        // A view controller made without tabs keeps the inspector's.
        let second = WebInspectorViewController(inspector: inspector)
        #expect(second.session === WebInspectorSession.session(for: inspector))
        #expect(second.session.interface.tabs == [.dom, .network, customTab])
        #expect(second.session.interface.selectedTab == .network)
    }

    @Test
    func replacingTheTabsOfAPresentedInspectorRebuildsItsContent() {
        let inspector = WebInspector()
        let first = WebInspectorViewController(
            inspector: inspector,
            tabs: [.dom, makeNoOpTab(title: "Old")]
        )
        let revisionBeforeReplacement = first.session.interface.contextBoundContentRevision

        // Tabs are equal by ID, so this replaces the definition of a known tab.
        _ = WebInspectorViewController(
            inspector: inspector,
            tabs: [.dom, makeNoOpTab(title: "New")]
        )

        #expect(first.session.interface.tabs.last?.title == "New")
        #expect(first.session.interface.contextBoundContentRevision > revisionBeforeReplacement)
    }

    @Test
    func installingDataContextAdvancesContextEpochAndEvictsRootPresentationContent() {
        let session = makeSessionWithNoOpAttachment()
        let viewController = WebInspectorViewController(session: session)
        let contentStore = viewController.presentationContentStoreForTesting
        let initialContextRevision = session.interface.contextBoundContentRevision
        _ = WebInspectorTab.ContentFactory.makeViewController(
            for: .dom,
            session: session,
            contentStore: contentStore,
            hostLayout: .compact
        )
        _ = WebInspectorTab.ContentFactory.makeViewController(
            for: .network,
            session: session,
            contentStore: contentStore,
            hostLayout: .regular
        )
        #expect(contentStore.contentCountForTesting > 0)

        let context = makeContext()
        session.installDataContext(context)

        #expect(session.context === context)
        #expect(session.interface.contextBoundContentRevision > initialContextRevision)
        contentStore.prepare(for: session.interface.contextBoundContentRevision)
        #expect(contentStore.contentCountForTesting == 0)
    }

    @Test
    func presentationContentStoreEvictsEntriesFromPreviousContextEpoch() {
        let contentStore = PresentationContentStore()
        let key = WebInspectorTab.ContentKey(tabID: "epoch-tab", contentID: "root")

        let first = contentStore.viewController(for: key, contextEpoch: 0) { UIViewController() }
        #expect(contentStore.viewController(for: key, contextEpoch: 0) { UIViewController() } === first)

        let second = contentStore.viewController(for: key, contextEpoch: 1) { UIViewController() }
        #expect(second !== first)
        #expect(contentStore.viewController(for: key, contextEpoch: 1) { UIViewController() } === second)
        #expect(contentStore.contentCountForTesting == 1)
    }

    @Test
    func representationBeforeDeferredRetirementKeepsContentAndSkipsDetach() async throws {
        let session = makeSessionWithNoOpAttachment()
        let viewController = WebInspectorViewController(session: session)
        let contentStore = viewController.presentationContentStoreForTesting
        _ = WebInspectorTab.ContentFactory.makeViewController(
            for: .dom,
            session: session,
            contentStore: contentStore,
            hostLayout: .compact
        )
        viewController.loadViewIfNeeded()
        #expect(contentStore.contentCountForTesting > 0)

        let retirementBaseline = viewController.rootPresentationRetirementTaskCompletionCountForTesting
        viewController.finishRootPresentationLifecycleForTesting()
        // Begin the next presentation before the deferred retirement task runs.
        viewController.beginAppearanceTransition(true, animated: false)
        viewController.endAppearanceTransition()

        #expect(await viewController.waitForRootPresentationRetirementTaskCompletionForTesting(after: retirementBaseline))

        #expect(session.detachCountForTesting == 0)
        #expect(contentStore.contentCountForTesting > 0)
    }

    @Test
    func rootControllersSharingSessionOwnDistinctPresentationContent() throws {
        let session = makeSessionWithNoOpAttachment()
        let firstRoot = WebInspectorViewController(session: session)
        let secondRoot = WebInspectorViewController(session: session)
        let firstStore = firstRoot.presentationContentStoreForTesting
        let secondStore = secondRoot.presentationContentStoreForTesting

        let firstContent = WebInspectorTab.ContentFactory.makeViewController(
            for: .network,
            session: session,
            contentStore: firstStore,
            hostLayout: .compact
        )
        let secondContent = WebInspectorTab.ContentFactory.makeViewController(
            for: .network,
            session: session,
            contentStore: secondStore,
            hostLayout: .compact
        )

        #expect(firstContent !== secondContent)
        #expect(firstStore.networkPanelModelForTesting !== secondStore.networkPanelModelForTesting)
        #expect(firstStore.contentCountForTesting > 0)
        #expect(secondStore.contentCountForTesting > 0)
    }

    @Test
    func retiringBorrowedRootClearsOnlyItsPresentationContent() async throws {
        let session = makeSessionWithNoOpAttachment()
        let firstRoot = WebInspectorViewController(session: session)
        let secondRoot = WebInspectorViewController(session: session)
        firstRoot.automaticallyDetachesOnDismiss = false
        secondRoot.automaticallyDetachesOnDismiss = false
        firstRoot.loadViewIfNeeded()
        secondRoot.loadViewIfNeeded()
        firstRoot.beginAppearanceTransition(true, animated: false)
        firstRoot.endAppearanceTransition()
        secondRoot.beginAppearanceTransition(true, animated: false)
        secondRoot.endAppearanceTransition()
        let firstStore = firstRoot.presentationContentStoreForTesting
        let secondStore = secondRoot.presentationContentStoreForTesting
        #expect(firstStore.contentCountForTesting > 0)
        #expect(secondStore.contentCountForTesting > 0)

        let retirementBaseline = firstRoot.rootPresentationRetirementTaskCompletionCountForTesting
        firstRoot.finishRootPresentationLifecycleForTesting()
        #expect(
            await firstRoot.waitForRootPresentationRetirementTaskCompletionForTesting(
                after: retirementBaseline
            )
        )

        #expect(session.detachCountForTesting == 0)
        #expect(firstStore.contentCountForTesting == 0)
        #expect(secondStore.contentCountForTesting > 0)
    }

    @Test
    func sharedSessionDetachesOnlyAfterFinalActiveRootRetires() async throws {
        let session = makeSessionWithNoOpAttachment()
        let firstRoot = WebInspectorViewController(session: session)
        let secondRoot = WebInspectorViewController(session: session)
        secondRoot.automaticallyDetachesOnDismiss = false
        firstRoot.loadViewIfNeeded()
        secondRoot.loadViewIfNeeded()
        firstRoot.beginAppearanceTransition(true, animated: false)
        firstRoot.endAppearanceTransition()
        secondRoot.beginAppearanceTransition(true, animated: false)
        secondRoot.endAppearanceTransition()

        var retirementBaseline = firstRoot.rootPresentationRetirementTaskCompletionCountForTesting
        firstRoot.finishRootPresentationLifecycleForTesting()
        #expect(
            await firstRoot.waitForRootPresentationRetirementTaskCompletionForTesting(
                after: retirementBaseline
            )
        )
        #expect(session.detachCountForTesting == 0)

        retirementBaseline = secondRoot.rootPresentationRetirementTaskCompletionCountForTesting
        secondRoot.finishRootPresentationLifecycleForTesting()
        #expect(
            await secondRoot.waitForRootPresentationRetirementTaskCompletionForTesting(
                after: retirementBaseline
            )
        )
        #expect(session.detachCountForTesting == 1)
    }

    @Test
    func deferredDetachCompletesWhenFinalActiveRootDeinitializes() async throws {
        let session = makeSessionWithNoOpAttachment()
        let firstRoot = WebInspectorViewController(session: session)
        var finalRoot: WebInspectorViewController? = WebInspectorViewController(session: session)
        finalRoot?.automaticallyDetachesOnDismiss = false
        firstRoot.loadViewIfNeeded()
        finalRoot?.loadViewIfNeeded()
        firstRoot.beginAppearanceTransition(true, animated: false)
        firstRoot.endAppearanceTransition()
        finalRoot?.beginAppearanceTransition(true, animated: false)
        finalRoot?.endAppearanceTransition()

        let retirementBaseline = firstRoot.rootPresentationRetirementTaskCompletionCountForTesting
        firstRoot.finishRootPresentationLifecycleForTesting()
        #expect(
            await firstRoot.waitForRootPresentationRetirementTaskCompletionForTesting(
                after: retirementBaseline
            )
        )
        #expect(session.detachCountForTesting == 0)

        let deinitProbe = UITestDeinitProbe()
        finalRoot?.setDeinitHandlerForTesting { deinitProbe.signalDeinit() }
        weak let releasedRoot = finalRoot
        finalRoot = nil

        #expect(await deinitProbe.wait())
        #expect(releasedRoot == nil)
        let retirement = try #require(session.abandonmentRetirementTaskForTesting)
        await retirement.value
        #expect(session.detachCountForTesting == 1)
    }

    @Test
    func deinitRetirementWaitsForRootPresentedBeforeDeferredTaskRuns() async throws {
        let session = makeSessionWithNoOpAttachment()
        let firstRoot = WebInspectorViewController(session: session)
        var finalRoot: WebInspectorViewController? = WebInspectorViewController(session: session)
        finalRoot?.automaticallyDetachesOnDismiss = false
        firstRoot.loadViewIfNeeded()
        finalRoot?.loadViewIfNeeded()
        firstRoot.beginAppearanceTransition(true, animated: false)
        firstRoot.endAppearanceTransition()
        finalRoot?.beginAppearanceTransition(true, animated: false)
        finalRoot?.endAppearanceTransition()

        let retirementBaseline = firstRoot.rootPresentationRetirementTaskCompletionCountForTesting
        firstRoot.finishRootPresentationLifecycleForTesting()
        #expect(
            await firstRoot.waitForRootPresentationRetirementTaskCompletionForTesting(
                after: retirementBaseline
            )
        )
        #expect(session.detachCountForTesting == 0)

        let deinitProbe = UITestDeinitProbe()
        finalRoot?.setDeinitHandlerForTesting { deinitProbe.signalDeinit() }
        finalRoot = nil
        let replacementRoot = WebInspectorViewController(session: session)
        replacementRoot.automaticallyDetachesOnDismiss = false
        replacementRoot.loadViewIfNeeded()
        replacementRoot.beginAppearanceTransition(true, animated: false)
        replacementRoot.endAppearanceTransition()
        #expect(await deinitProbe.wait())
        let abandonment = try #require(session.abandonmentRetirementTaskForTesting)
        await abandonment.value
        #expect(session.detachCountForTesting == 0)

        let replacementBaseline = replacementRoot.rootPresentationRetirementTaskCompletionCountForTesting
        replacementRoot.finishRootPresentationLifecycleForTesting()
        #expect(
            await replacementRoot.waitForRootPresentationRetirementTaskCompletionForTesting(
                after: replacementBaseline
            )
        )
        #expect(session.detachCountForTesting == 1)
    }

    @Test
    func deinitAndScheduledFinishRetirePresentationOnlyOnce() async throws {
        let session = makeSessionWithNoOpAttachment()
        var root: WebInspectorViewController? = WebInspectorViewController(session: session)
        root?.loadViewIfNeeded()
        root?.beginAppearanceTransition(true, animated: false)
        root?.endAppearanceTransition()

        root?.finishRootPresentationLifecycleForTesting()
        let scheduledRetirement = try #require(root?.rootPresentationRetirementTaskForTesting)
        let deinitProbe = UITestDeinitProbe()
        root?.setDeinitHandlerForTesting { deinitProbe.signalDeinit() }
        weak let releasedRoot = root
        root = nil

        await scheduledRetirement.value
        #expect(await deinitProbe.wait())
        #expect(releasedRoot == nil)
        await session.abandonmentRetirementTaskForTesting?.value
        #expect(session.detachCountForTesting == 1)
    }

    @Test
    func compactHostRebuildsActiveTabsWhenDataContextChanges() async throws {
        let session = makeSessionWithNoOpAttachment()
        let viewController = WebInspectorViewController(session: session)
        viewController.horizontalSizeClassOverrideForTesting = .compact
        viewController.loadViewIfNeeded()
        let compactHost = try #require(viewController.activeHostViewControllerForTesting as? CompactTabBarController)
        let initialTabs = compactHost.currentUITabsForTesting
        let initialTabIdentities = initialTabs.map(ObjectIdentifier.init)
        #expect(initialTabs.isEmpty == false)

        session.installDataContext(makeContext())

        let didRebuildTabs = await waitUntilCompactHostRendered(in: compactHost) {
            let rebuiltTabs = compactHost.currentUITabsForTesting
            return rebuiltTabs.count == initialTabs.count
                && rebuiltTabs.map(ObjectIdentifier.init) != initialTabIdentities
        }
        #expect(didRebuildTabs)
    }

    @Test
    func regularHostRebuildsVisibleContentWhenDataContextChanges() async throws {
        let session = makeSessionWithNoOpAttachment()
        let viewController = WebInspectorViewController(session: session)
        viewController.horizontalSizeClassOverrideForTesting = .regular
        viewController.loadViewIfNeeded()
        let regularHost = try #require(
            viewController.activeHostViewControllerForTesting as? RegularTabContentViewController
        )
        let initialRootViewController = try #require(regularHost.viewControllers.first)

        session.installDataContext(makeContext())

        let didRebuildContent = await waitUntilRegularHostRendered(in: regularHost) {
            guard let currentRootViewController = regularHost.viewControllers.first else {
                return false
            }
            return currentRootViewController !== initialRootViewController
        }
        #expect(didRebuildContent)
    }

    @Test
    func viewControllerDoesNotApplyPageUserInterfaceStyle() async throws {
        let observerRecorder = PageUserInterfaceStyleObserverRecorder(styleOnStart: .dark)
        let session = makeSessionWithNoOpAttachment()
        let viewController = WebInspectorViewController(session: session)
        let window = showInWindow(viewController)
        defer { window.isHidden = true }

        try await attach(
            session,
            makePageUserInterfaceStyleObserver: observerRecorder.makeObserver
        )

        #expect(session.pageUserInterfaceStyle == .dark)
        #expect(viewController.overrideUserInterfaceStyle == .unspecified)
    }

    @Test
    func viewControllerBackgroundDrawingDefaultsToSystemBackground() {
        let viewController = WebInspectorViewController()

        viewController.loadViewIfNeeded()

        if #available(iOS 26.0, *) {
            #expect(viewController.drawsBackground)
        }
        #expect(viewController.view.backgroundColor == .systemBackground)
    }

    @Test
    func viewControllerCanDisableBackgroundDrawingAfterInitialization() {
        guard #available(iOS 26.0, *) else {
            return
        }

        let viewController = WebInspectorViewController(session: WebInspectorSession())
        viewController.drawsBackground = false
        viewController.loadViewIfNeeded()

        #expect(viewController.drawsBackground == false)
        #expect(viewController.view.backgroundColor == .clear)
    }

    @Test
    func tabsInitializerKeepsBackgroundDrawingEnabledByDefault() {
        let viewController = WebInspectorViewController(tabs: [.network])

        viewController.loadViewIfNeeded()

        if #available(iOS 26.0, *) {
            #expect(viewController.drawsBackground)
        }
        #expect(viewController.session.interface.tabs.map(\.id) == [WebInspectorTab.network.id])
        #expect(viewController.view.backgroundColor == .systemBackground)
    }

    @Test
    func displayProjectionKeepsCompactElementTabAndRegularCombinedDOM() {
        let tabs: [WebInspectorTab] = [.dom, .network]
        let projection = WebInspectorTab.DisplayProjection()

        #expect(
            projection.displayItems(for: .compact, tabs: tabs).map(\.id)
                == [WebInspectorTab.dom.id, WebInspectorTab.DisplayItem.domElementID, WebInspectorTab.network.id]
        )
        #expect(
            projection.displayItems(for: .regular, tabs: tabs).map(\.id)
                == [WebInspectorTab.dom.id, WebInspectorTab.network.id]
        )
    }

    @Test
    func customTabUsesPublicDescriptorAndCachedViewControllerFactory() throws {
        let customViewController = UIViewController()
        var factoryCallCount = 0
        var factoryInspector: WebInspector?
        let customTab = WebInspectorTab(
            id: "webinspector_custom_console",
            title: "Console",
            systemImage: "terminal"
        ) { inspector in
            factoryCallCount += 1
            factoryInspector = inspector
            return customViewController
        }
        let session = WebInspectorSession(tabs: [.dom, customTab, .network])
        let contentStore = PresentationContentStore()
        let projection = WebInspectorTab.DisplayProjection()

        #expect(
            projection.displayItems(for: .compact, tabs: session.interface.tabs).map(\.id)
                == [
                    WebInspectorTab.dom.id,
                    WebInspectorTab.DisplayItem.domElementID,
                    WebInspectorTab.DisplayItem.customTabID(customTab.id),
                    WebInspectorTab.network.id,
                ]
        )
        #expect(
            projection.displayItems(for: .regular, tabs: session.interface.tabs).map(\.id)
                == [
                    WebInspectorTab.dom.id,
                    WebInspectorTab.DisplayItem.customTabID(customTab.id),
                    WebInspectorTab.network.id,
                ]
        )
        #expect(
            projection.descriptor(
                for: .customTab(customTab.id),
                tabs: session.interface.tabs
            )?.title == "Console"
        )

        let compactContent = WebInspectorTab.ContentFactory.makeViewController(
            for: .customTab(customTab.id),
            session: session,
            contentStore: contentStore,
            hostLayout: .compact,
            tabs: session.interface.tabs
        )
        let regularContent = WebInspectorTab.ContentFactory.makeViewController(
            for: .customTab(customTab.id),
            session: session,
            contentStore: contentStore,
            hostLayout: .regular,
            tabs: session.interface.tabs
        )
        regularContent.loadViewIfNeeded()
        #expect(regularContent !== customViewController)
        #expect(customViewController.parent === regularContent)

        let reparentedContent = WebInspectorTab.ContentFactory.makeViewController(
            for: .customTab(customTab.id),
            session: session,
            contentStore: contentStore,
            hostLayout: .compact,
            tabs: session.interface.tabs
        )

        #expect(compactContent === customViewController)
        #expect(reparentedContent === customViewController)
        #expect(reparentedContent.parent == nil)
        #expect(factoryInspector === session.inspector)
        #expect(factoryCallCount == 1)
    }

    @Test
    func customTabDisplayItemDoesNotCollideWithInternalDOMElementIdentifier() throws {
        let customViewController = UIViewController()
        let customTab = WebInspectorTab(
            id: WebInspectorTab.DisplayItem.domElementID,
            title: "Custom Element",
            image: nil
        ) { _ in
            customViewController
        }
        let session = WebInspectorSession(tabs: [.dom, customTab])
        let contentStore = PresentationContentStore()
        let projection = WebInspectorTab.DisplayProjection()
        let compactDisplayItems = projection.displayItems(for: .compact, tabs: session.interface.tabs)
        let displayItemIDs = compactDisplayItems.map(\.id)
        let customDisplayID = WebInspectorTab.DisplayItem.customTabID(customTab.id)

        #expect(
            displayItemIDs == [
                WebInspectorTab.dom.id,
                WebInspectorTab.DisplayItem.domElementID,
                customDisplayID,
            ]
        )
        #expect(Set(displayItemIDs).count == displayItemIDs.count)

        let initiallySelectedCustomSession = WebInspectorSession(tabs: [customTab, .dom])
        #expect(initiallySelectedCustomSession.interface.selectedItemID == customDisplayID)
        #expect(initiallySelectedCustomSession.interface.resolvedSelection(for: .compact) == .customTab(customTab.id))
        #expect(initiallySelectedCustomSession.interface.selectedTab == customTab)

        session.interface.selectItem(withID: customDisplayID)

        #expect(session.interface.resolvedSelection(for: .compact) == .customTab(customTab.id))
        #expect(session.interface.selectedTab == customTab)

        let customContent = WebInspectorTab.ContentFactory.makeViewController(
            for: .customTab(customTab.id),
            session: session,
            contentStore: contentStore,
            hostLayout: .compact,
            tabs: session.interface.tabs
        )
        #expect(customContent === customViewController)
    }

    @Test
    func regularCustomTabWrapsNavigationControllerContent() throws {
        let customRootViewController = UIViewController()
        let customNavigationController = UINavigationController(rootViewController: customRootViewController)
        let customTab = WebInspectorTab(
            id: "webinspector_custom_navigation",
            title: "Custom",
            image: nil
        ) { _ in
            customNavigationController
        }
        let session = WebInspectorSession(tabs: [customTab])
        let host = RegularTabContentViewController(session: session)

        host.loadViewIfNeeded()

        let installedRoot = try #require(host.viewControllers.first)
        installedRoot.loadViewIfNeeded()
        #expect(installedRoot !== customNavigationController)
        #expect(installedRoot is UINavigationController == false)
        #expect(customNavigationController.parent === installedRoot)
    }

    @Test
    func compactAndRegularHostsDisplayCustomTabs() throws {
        let customTab = WebInspectorTab(
            id: "webinspector_custom_console",
            title: "Console",
            systemImage: "terminal"
        ) { _ in
            UIViewController()
        }
        let session = WebInspectorSession(tabs: [.dom, customTab])

        let compactHost = CompactTabBarController(session: session)
        #expect(
            compactHost.displayedTabIdentifiersForTesting
                == [
                    WebInspectorTab.dom.id,
                    WebInspectorTab.DisplayItem.domElementID,
                    WebInspectorTab.DisplayItem.customTabID(customTab.id),
                ]
        )

        let regularHost = RegularTabContentViewController(session: session)
        regularHost.loadViewIfNeeded()
        let segmentedControl = regularHost.segmentedControlForTesting

        #expect(segmentedControl.numberOfSegments == 2)
        #expect(segmentedControl.titleForSegment(at: 0) == "DOM")
        #expect(segmentedControl.titleForSegment(at: 1) == "Console")
    }

    @Test
    func topLevelContainerSwitchesBetweenCompactAndRegularHosts() throws {
        let viewController = WebInspectorViewController()
        viewController.loadViewIfNeeded()

        viewController.horizontalSizeClassOverrideForTesting = .compact
        #expect(viewController.activeHostViewControllerForTesting is CompactTabBarController)

        viewController.horizontalSizeClassOverrideForTesting = .regular
        #expect(viewController.activeHostViewControllerForTesting is RegularTabContentViewController)
    }

    @Test
    func programmaticDismissAutomaticallyDetachesOnce() async throws {
        let session = makeSessionWithNoOpAttachment()
        let presenter = UIViewController()
        let viewController = WebInspectorViewController(session: session)
        let window = showInWindow(presenter)
        defer { window.isHidden = true }

        presenter.present(viewController, animated: false)
        #expect(presenter.presentedViewController === viewController)

        viewController.dismiss(animated: false)
        #expect(await waitUntilDetachCount(1, in: session))

        viewController.finishRootPresentationLifecycleForTesting()
        #expect(session.detachCountForTesting == 1)
    }

    @Test
    func elementPickerActivationKeepsPresentationVisible() async throws {
        let fixture = try await makeLiveSession()
        await fixture.runtime.backend.enqueue((), for: "DOM", method: "setInspectModeEnabled")

        let presenter = UIViewController()
        let viewController = WebInspectorViewController(session: fixture.session)
        viewController.horizontalSizeClassOverrideForTesting = .regular
        let window = showInWindow(presenter)
        defer { window.isHidden = true }

        presenter.present(viewController, animated: false)
        #expect(presenter.presentedViewController === viewController)

        let host = try #require(
            viewController.activeHostViewControllerForTesting
                as? RegularTabContentViewController
        )
        host.loadViewIfNeeded()
        let rootViewController = try #require(host.viewControllers.first)
        rootViewController.loadViewIfNeeded()
        let splitViewController = try childViewController(
            ofType: DOMSplitViewController.self,
            in: rootViewController
        )
        splitViewController.loadViewIfNeeded()
        let navigationItems = try #require(
            splitViewController.domNavigationItemsForTesting
        )
        let context = fixture.context

        navigationItems.performToggleElementPickerCommand()
        _ = await waitForObservedValue({ context.dom.isElementPickerEnabled }, until: { $0 })

        #expect(fixture.context.dom.isElementPickerEnabled)
        #expect(presenter.presentedViewController === viewController)
        #expect(fixture.session.detachCountForTesting == 0)
    }

    @Test
    func rootPresentationFallbacksDetachOnlyOnce() async throws {
        let session = makeSessionWithNoOpAttachment()
        let viewController = WebInspectorViewController(session: session)
        let contentStore = viewController.presentationContentStoreForTesting
        _ = WebInspectorTab.ContentFactory.makeViewController(
            for: .dom,
            session: session,
            contentStore: contentStore,
            hostLayout: .compact
        )
        viewController.loadViewIfNeeded()
        #expect(contentStore.contentCountForTesting > 0)
        let contentRevisionBeforeRetirement = session.interface.contextBoundContentRevision

        viewController.finishRootPresentationLifecycleForTesting()
        #expect(await waitUntilDetachCount(1, in: session))
        viewController.finishRootPresentationLifecycleForTesting()

        #expect(session.detachCountForTesting == 1)
        #expect(contentStore.contentCountForTesting == 0)
        #expect(session.interface.contextBoundContentRevision > contentRevisionBeforeRetirement)
    }

    @Test
    func hiddenNavigationControllerRemovalFinishesRootPresentationLifecycle() async throws {
        let tab = makeNoOpTab(id: "webinspector_test_lifecycle_hidden")
        let session = makeSessionWithNoOpAttachment(tabs: [tab])
        let viewController = WebInspectorViewController(session: session)
        let contentStore = viewController.presentationContentStoreForTesting
        _ = WebInspectorTab.ContentFactory.makeViewController(
            for: .customTab(tab.id),
            session: session,
            contentStore: contentStore,
            hostLayout: .compact,
            tabs: session.interface.tabs
        )
        let navigationController = UINavigationController(rootViewController: viewController)
        let window = showInWindow(navigationController)
        defer { window.isHidden = true }

        #expect(navigationController.view.window === window)
        #expect(contentStore.contentCountForTesting > 0)

        let coveringViewController = UIViewController()
        navigationController.pushViewController(coveringViewController, animated: false)
        #expect(navigationController.topViewController === coveringViewController)
        #expect(session.detachCountForTesting == 0)
        #expect(contentStore.contentCountForTesting > 0)

        window.rootViewController = UIViewController()
        window.layoutIfNeeded()
        #expect(navigationController.view.window == nil)
        #expect(await waitUntilDetachCount(1, in: session))
        #expect(contentStore.contentCountForTesting == 0)
    }

    @Test
    func directWindowRootRemovalFinishesRootPresentationLifecycle() async throws {
        let tab = makeNoOpTab(id: "webinspector_test_lifecycle_direct")
        let session = makeSessionWithNoOpAttachment(tabs: [tab])
        let viewController = WebInspectorViewController(session: session)
        let contentStore = viewController.presentationContentStoreForTesting
        _ = WebInspectorTab.ContentFactory.makeViewController(
            for: .customTab(tab.id),
            session: session,
            contentStore: contentStore,
            hostLayout: .compact,
            tabs: session.interface.tabs
        )
        let window = showInWindow(viewController)
        defer { window.isHidden = true }

        #expect(viewController.view.window === window)
        #expect(contentStore.contentCountForTesting > 0)

        window.rootViewController = UIViewController()
        window.layoutIfNeeded()

        #expect(viewController.view.window == nil)
        #expect(await waitUntilDetachCount(1, in: session))
        #expect(contentStore.contentCountForTesting == 0)
    }

    @Test
    func viewControllerDoesNotReplaceExternalPresentationControllerDelegate() async throws {
        let presenter = UIViewController()
        let viewController = WebInspectorViewController(session: makeSessionWithNoOpAttachment())
        let window = showInWindow(presenter)
        defer { window.isHidden = true }

        presenter.present(viewController, animated: false)
        #expect(presenter.presentedViewController === viewController)
        let presentationController = try #require(viewController.presentationController)
        let externalDelegate = PresentationDelegateRecorder()
        presentationController.delegate = externalDelegate

        viewController.beginAppearanceTransition(true, animated: false)
        viewController.endAppearanceTransition()

        #expect(presentationController.delegate === externalDelegate)
    }

    @Test
    func cancelledTerminalDisappearanceKeepsSessionAndCacheUntilCompletion() async throws {
        let session = makeSessionWithNoOpAttachment()
        let viewController = WebInspectorViewController(session: session)
        let contentStore = viewController.presentationContentStoreForTesting
        let dismissingParent = DismissingParentViewController()
        dismissingParent.addChild(viewController)
        dismissingParent.view.addSubview(viewController.view)
        viewController.didMove(toParent: dismissingParent)
        let navigationController = UINavigationController()
        navigationController.setViewControllers(
            [UIViewController(), dismissingParent, UIViewController()],
            animated: false
        )
        let popTransition = InteractivePopTransition()
        navigationController.delegate = popTransition
        let window = showInWindow(navigationController)
        defer { window.isHidden = true }

        // UIKit sends the cancelled disappearance to the controller that was
        // appearing, so the inspector's parent is revealed by the cancelled pop.
        navigationController.popViewController(animated: true)
        let cancelledTransition = try await popTransition.waitForStart()
        let cacheCountBeforeCancel = contentStore.contentCountForTesting
        #expect(cacheCountBeforeCancel > 0)
        cancelledTransition.cancelInteractiveTransition()
        cancelledTransition.completeTransition(false)
        await viewController.rootPresentationRetirementTaskForTesting?.value

        #expect(session.detachCountForTesting == 0)
        #expect(viewController.hasFinishedRootPresentationLifecycleForTesting == false)
        #expect(contentStore.contentCountForTesting == cacheCountBeforeCancel)

        // Reveal the parent again, then pop it with a completed transition.
        for _ in 0..<2 {
            navigationController.popViewController(animated: true)
            let completedTransition = try await popTransition.waitForStart()
            completedTransition.finishInteractiveTransition()
            completedTransition.completeTransition(true)
        }
        let retirement = try #require(viewController.rootPresentationRetirementTaskForTesting)
        await retirement.value

        #expect(session.detachCountForTesting == 1)
        #expect(contentStore.contentCountForTesting == 0)
    }

    @Test
    func hostReplacementAndCompactTabSwitchDoNotDetachRootSession() async throws {
        let session = makeSessionWithNoOpAttachment()
        let viewController = WebInspectorViewController(session: session)
        let window = showInWindow(viewController, useUIKitVisibility: false)
        defer { window.isHidden = true }

        viewController.horizontalSizeClassOverrideForTesting = .compact
        let compactHost = try #require(viewController.activeHostViewControllerForTesting as? CompactTabBarController)
        compactHost.loadViewIfNeeded()
        session.interface.selectItem(withID: WebInspectorTab.DisplayItem.domElementID)
        #expect(await waitUntilCompactHostRendered(in: compactHost) {
            compactHost.selectedDisplayItemIDForTesting == WebInspectorTab.DisplayItem.domElementID
        })
        viewController.horizontalSizeClassOverrideForTesting = .regular
        #expect(viewController.activeHostViewControllerForTesting is RegularTabContentViewController)

        #expect(session.detachCountForTesting == 0)
        #expect(viewController.hasFinishedRootPresentationLifecycleForTesting == false)
    }

    @Test
    func rootDismissDropsContentCacheWithoutAutomaticDetach() async throws {
        let session = makeSessionWithNoOpAttachment()
        let viewController = WebInspectorViewController(session: session)
        let contentStore = viewController.presentationContentStoreForTesting
        _ = WebInspectorTab.ContentFactory.makeViewController(
            for: .dom,
            session: session,
            contentStore: contentStore,
            hostLayout: .compact
        )
        _ = WebInspectorTab.ContentFactory.makeViewController(
            for: .network,
            session: session,
            contentStore: contentStore,
            hostLayout: .regular
        )
        viewController.automaticallyDetachesOnDismiss = false
        viewController.loadViewIfNeeded()
        #expect(contentStore.contentCountForTesting > 0)
        let contentRevisionBeforeRetirement = session.interface.contextBoundContentRevision

        let retirementBaseline = viewController.rootPresentationRetirementTaskCompletionCountForTesting
        viewController.finishRootPresentationLifecycleForTesting()
        #expect(await viewController.waitForRootPresentationRetirementTaskCompletionForTesting(after: retirementBaseline))

        #expect(session.detachCountForTesting == 0)
        #expect(contentStore.contentCountForTesting == 0)
        #expect(session.interface.contextBoundContentRevision == contentRevisionBeforeRetirement)
    }

    @Test
    func presentationEndSupersedesPendingElementPickerEnable() async throws {
        let fixture = try await makeLiveSession()
        let context = fixture.context
        let enableGate = WebInspectorTestGate()

        await fixture.runtime.backend.hold(
            domain: "DOM",
            method: "setInspectModeEnabled",
            gate: enableGate
        )
        await fixture.runtime.backend.enqueue((), for: "DOM", method: "setInspectModeEnabled")
        await fixture.runtime.backend.enqueue((), for: "DOM", method: "setInspectModeEnabled")
        await fixture.runtime.backend.enqueue((), for: "DOM", method: "hideHighlight")

        let enableTask = Task { @MainActor in
            try await context.dom.setElementPickerEnabled(true)
        }
        var retirementTask: Task<Void, Never>?
        let raceResult: PickerShutdownRaceResult
        do {
            _ = try await fixture.runtime.backend.waitForRecordedCommandsForTesting(
                domain: "DOM",
                method: "setInspectModeEnabled",
                count: 1
            )
            let raceResultPromise = ReplyPromise<PickerShutdownRaceResult>()
            let stateChanges = context.stateChangeStreamForTesting()
            let shutdownIntentObservation = Task { @MainActor in
                for await _ in stateChanges where context.requestedElementPickerEnabledForTesting == false {
                    raceResultPromise.fulfill(.success(.shutdownIntentRegistered))
                    return
                }
            }
            defer { shutdownIntentObservation.cancel() }
            retirementTask = Task { @MainActor in
                await fixture.session.retireRootPresentation(detach: false)
                raceResultPromise.fulfill(.success(.retirementCompleted))
            }
            let observedResult = try await withThrowingTaskGroup(of: PickerShutdownRaceResult?.self) { group in
                defer { group.cancelAll() }
                group.addTask { try await raceResultPromise.value() }
                group.addTask {
                    try await Task.sleep(for: .seconds(1))
                    return nil
                }
                return try await group.next() ?? nil
            }
            raceResult = try #require(observedResult, "Timed out waiting for picker shutdown intent or retirement.")
            await enableGate.open()
            try await enableTask.value
            await retirementTask?.value
        } catch {
            enableTask.cancel()
            retirementTask?.cancel()
            await enableGate.open()
            _ = try? await enableTask.value
            await retirementTask?.value
            throw error
        }

        #expect(raceResult == .shutdownIntentRegistered)
        let pickerCommands = await fixture.runtime.backend.recordedCommands().filter {
            $0.domain == "DOM" && $0.method == "setInspectModeEnabled"
        }
        #expect(pickerCommands.compactMap {
            $0.payload.cast(as: DOM.SetInspectModeEnabledPayload.self)?.enabled
        } == [true, false])
        #expect(context.dom.isElementPickerEnabled == false)
    }

    @Test
    func presentationEndWithDisabledElementPickerSendsNoPickerCommand() async throws {
        let fixture = try await makeLiveSession()
        await fixture.runtime.backend.enqueue((), for: "DOM", method: "hideHighlight")

        await fixture.session.retireRootPresentation(detach: false)

        let pickerCommands = await fixture.runtime.backend.recordedCommands().filter {
            $0.domain == "DOM" && $0.method == "setInspectModeEnabled"
        }
        #expect(pickerCommands.isEmpty)
        #expect(fixture.context.dom.isElementPickerEnabled == false)
    }

    @Test
    func topLevelContainerPropagatesBackgroundDrawingTraitToHosts() throws {
        guard #available(iOS 26.0, *) else {
            return
        }

        let viewController = WebInspectorViewController()
        viewController.drawsBackground = false
        viewController.loadViewIfNeeded()

        viewController.horizontalSizeClassOverrideForTesting = .compact
        let compactHost = try #require(viewController.activeHostViewControllerForTesting as? CompactTabBarController)
        compactHost.loadViewIfNeeded()
        #expect(compactHost.view.backgroundColor == .clear)

        viewController.drawsBackground = true
        viewController.horizontalSizeClassOverrideForTesting = .regular
        let regularHost = try #require(viewController.activeHostViewControllerForTesting as? RegularTabContentViewController)
        regularHost.loadViewIfNeeded()
        #expect(regularHost.view.backgroundColor == .systemBackground)
    }

    @Test
    func compactHostDisplaysBuiltInTabsAndElement() {
        let session = WebInspectorSession()
        let host = CompactTabBarController(session: session)

        #expect(
            host.displayedTabIdentifiersForTesting
                == [WebInspectorTab.dom.id, WebInspectorTab.DisplayItem.domElementID, WebInspectorTab.network.id, WebInspectorTab.console.id]
        )
    }

    #if DEBUG
    @Test
    func consoleFollowsMessageUpdatesAcrossLayouts() async throws {
        let context = makeContext()
        let session = WebInspectorSession(context: context)
        let store = PresentationContentStore()
        let first = WebInspectorTarget.ID("first")
        let second = WebInspectorTarget.ID("second")
        let message = Console.Message(
            source: .init(rawValue: "console-api"), level: .init(rawValue: "warning"), text: "One\nTwo"
        )
        context.apply(.messageAdded(message), targetID: first)
        let compact = WebInspectorTab.ContentFactory.makeViewController(
            for: .console, session: session, contentStore: store, hostLayout: .compact
        )
        let navigation = try #require(compact as? UINavigationController)
        let controller = try #require(navigation.viewControllers.first as? ConsoleViewController)
        let window = showInWindow(navigation)
        defer { window.isHidden = true }
        if #available(iOS 26.0, *) {
            navigation.webInspectorSetDrawsBackgroundTraitOverride(false)
            navigation.view.layoutIfNeeded()
            #expect(navigation.view.backgroundColor == .clear)
            #expect(controller.view.backgroundColor == .clear)
        }
        let output = controller.output
        try #require(output.bounds.height > 0)
        #expect(output.textLayout.textStorage.string.contains("One\nTwo"))

        func deliver(_ event: Console.Event, target: WebInspectorTarget.ID?) {
            context.apply(event, targetID: target)
            output.layoutIfNeeded()
        }
        deliver(.messageAdded(.init(
            source: .init(rawValue: "console-api"), level: .init(rawValue: "log"), text: "Three",
            url: "", line: 0, column: 0,
            parameters: [
                .init(id: nil, kind: .string, value: .string("Three")),
                .init(id: nil, kind: .number, value: .number(42)),
                .init(id: nil, kind: .number, value: .number(0.30000000000000004))
            ]
        )), target: second)
        deliver(.messageRepeatCountUpdated(count: 3, timestamp: 2), target: first)
        let levels = unsafe UIAccessibility.shouldDifferentiateWithoutColor
        let warning = levels ? "WARNING " : ""
        let log = levels ? "LOG  " : ""
        #expect(output.textLayout.textStorage.string == "\(warning)×3  One\nTwo\n\(log)Three 42 0.30000000000000004\n")
        output.filter = "two"
        output.layoutIfNeeded()
        #expect(!output.textLayout.textStorage.string.contains("Three"))
        let regular = WebInspectorTab.ContentFactory.makeViewController(
            for: .console, session: session, contentStore: store, hostLayout: .regular
        )
        #expect(regular === controller)
        window.rootViewController = regular
        window.layoutIfNeeded()
        #expect(output.filter == "two")
        deliver(.messagesCleared(reason: .init(rawValue: "console-api")), target: first)
        #expect(output.textLayout.textStorage.length == 0)
        output.filter = "42"
        output.layoutIfNeeded()
        #expect(output.textLayout.textStorage.string == "\(log)Three 42 0.30000000000000004\n")
        deliver(.messagesCleared(reason: .init(rawValue: "console-api")), target: nil)
        #expect(output.textLayout.textStorage.length == 0)
    }

    #endif

    @Test
    func consoleRunsCommandsAndPreservesTheNextDraft() async throws {
        let fixture = try await makeLiveSession()
        let controller = ConsoleViewController(context: fixture.context)
        let window = showInWindow(controller)
        defer { window.isHidden = true }
        let prompt = controller.prompt
        let output = controller.output
        let editor = prompt.editor
        let height = prompt.bounds.height
        if #available(iOS 26.0, *) {
            #expect(controller.navigationItem.preferredSearchBarPlacement == .integratedButton)
            #expect(controller.navigationItem.rightBarButtonItem === controller.navigationItem.searchBarPlacementBarButtonItem)
        }
        editor.text = "const result = 6 * 7;\nresult"
        prompt.textViewDidChange(editor)
        window.layoutIfNeeded()
        #expect(prompt.bounds.height > height)
        #expect(controller.evaluationTask == nil)
        if let search = controller.navigationItem.searchController {
            search.searchBar.text = "warning"
            controller.updateSearchResults(for: search)
            #expect(output.filter == "warning")
            controller.didDismissSearchController(search)
            #expect(output.filter.isEmpty)
            #expect(editor.text == "const result = 6 * 7;\nresult")
        }

        await fixture.runtime.backend.enqueue(
            Runtime.EvaluationResult(object: .init(id: nil, kind: .number, value: .number(42))),
            for: "Runtime", method: "evaluate"
        )
        prompt.runCommand()
        editor.text = "throw 'oops'"
        prompt.textViewDidChange(editor)
        await controller.evaluationTask?.value
        output.layoutIfNeeded()
        #expect(output.textLayout.textStorage.string.contains("‹  42"))
        #expect(editor.text == "throw 'oops'")

        await fixture.runtime.backend.enqueue(
            Runtime.EvaluationResult(object: .init(id: nil, kind: .string, value: .string("oops")), wasThrown: true),
            for: "Runtime", method: "evaluate"
        )
        prompt.runCommand()
        await controller.evaluationTask?.value
        output.layoutIfNeeded()
        #expect(output.textLayout.textStorage.string.contains("\"oops\""))
        let fragments = output.accessibilityElements?.compactMap { $0 as? WebInspectorTextFragmentView } ?? []
        #expect(fragments.contains { $0.leadingBar?.color == .systemRed && $0.accessibilityLabel?.contains("ERROR") == true })
    }

    @Test
    func consoleOrdersLogEventsAndPreservesTheSubmittedTarget() async throws {
        let fixture = try await makeLiveSession()
        let target = try await fixture.runtime.proxy.waitForCurrentPage()
        let backend = fixture.runtime.backend
        let controller = ConsoleViewController(context: fixture.context)
        let window = showInWindow(controller)
        defer { window.isHidden = true }
        let output = controller.output
        let gate = WebInspectorTestGate()
        await backend.hold(domain: "Runtime", method: "evaluate", gate: gate)
        await backend.enqueue(
            Runtime.EvaluationResult(object: .init(id: nil, kind: .number, value: .number(42))),
            for: "Runtime", method: "evaluate"
        )
        controller.prompt.editor.text = "console.log('first'); 42"
        controller.prompt.runCommand()
        fixture.context.apply(.executionContextCreated(.init(
            id: .init("child"), name: "Child", kind: .normal
        )), targetID: .init("child-page"))
        let commands = await backend.waitForRecordedCommands(domain: "Runtime", method: "evaluate", count: 1)
        let payload = try #require(commands.first?.payload.cast(as: Runtime.EvaluatePayload.self))
        #expect(payload.context == nil)
        fixture.context.runtime.select(nil)
        await backend.emit(.messageAdded(.init(
            source: .init(rawValue: "console-api"), level: .init(rawValue: "log"), text: "first"
        )), target: target)
        await gate.open()
        await controller.evaluationTask?.value
        output.layoutIfNeeded()
        #expect(output.textLayout.textStorage.string.hasSuffix("first\n‹  42\n"))

        controller.prompt.editor.text = "window.name = 'previous'"
        controller.prompt.runCommand()
        fixture.context.apply(.executionContextsCleared(target: target.id), targetID: target.id)
        await controller.evaluationTask?.value
        let evaluations = await backend.recordedCommands().filter { $0.method == "evaluate" }
        #expect(evaluations.count == 1)
    }

    @Test
    func consoleReleasesCompletedAndPendingObjectsOnClear() async throws {
        let fixture = try await makeLiveSession()
        let target = try await fixture.runtime.proxy.waitForCurrentPage()
        let backend = fixture.runtime.backend
        let controller = ConsoleViewController(context: fixture.context)
        controller.loadViewIfNeeded()
        let output = controller.output
        output.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        await backend.enqueue(
            Runtime.EvaluationResult(object: .init(id: .init("completed"), kind: .object)),
            for: "Runtime", method: "evaluate"
        )
        controller.prompt.editor.text = "window"
        controller.prompt.runCommand()
        await controller.evaluationTask?.value
        let pending = WebInspectorTestGate()
        await backend.hold(domain: "Runtime", method: "evaluate", gate: pending)
        await backend.enqueue(
            Runtime.EvaluationResult(object: .init(id: .init("late"), kind: .object)),
            for: "Runtime", method: "evaluate"
        )
        await backend.enqueue((), for: "Runtime", method: "releaseObject")
        controller.prompt.editor.text = "({})"
        controller.prompt.runCommand()
        let task = try #require(controller.evaluationTask)
        _ = await backend.waitForRecordedCommands(domain: "Runtime", method: "evaluate", count: 2)
        await backend.enqueue((), for: "Runtime", method: "releaseObject")
        fixture.context.apply(.messagesCleared(reason: .init(rawValue: "console-api")), targetID: target.id)
        let completed = await backend.waitForRecordedCommands(domain: "Runtime", method: "releaseObject", count: 1)
        #expect(completed.first?.payload.cast(as: Runtime.ReleaseObjectPayload.self)?.id == .init("completed"))
        await pending.open()
        await task.value
        output.layoutIfNeeded()
        #expect(output.textLayout.textStorage.length == 0)
        let releases = await backend.waitForRecordedCommands(domain: "Runtime", method: "releaseObject", count: 2)
        #expect(releases.last?.payload.cast(as: Runtime.ReleaseObjectPayload.self)?.id == .init("late"))
    }

    @Test
    func consoleInsertsAReplyBeforeLaterMessagesAlreadyOnScreen() {
        let context = makeContext()
        let output = ConsoleOutputView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        for (sequence, text) in ["first", "later"].enumerated() {
            context.apply(.messageAdded(.init(
                source: .init(rawValue: "console-api"), level: .init(rawValue: "log"), text: text
            )), receivedSequence: UInt64(sequence + 1))
        }
        output.apply(.inserted(context.console.messages))
        output.layoutIfNeeded()
        output.append(.init(text: "42", level: "‹"), afterEvent: 1)
        output.layoutIfNeeded()
        let log = unsafe UIAccessibility.shouldDifferentiateWithoutColor ? "LOG  " : ""
        #expect(output.textLayout.textStorage.string == "\(log)first\n‹  42\n\(log)later\n")
    }

    @Test
    func consoleFiltersTheFormattedArguments() throws {
        let context = makeContext()
        let format = "%cLoaded %s items (%d%%) %i %d %f %f"
        context.apply(.messageAdded(.init(
            source: .init(rawValue: "console-api"), level: .init(rawValue: "log"), text: format,
            parameters: [
                .init(id: nil, kind: .string, value: .string(format)),
                .init(id: nil, kind: .string, value: .string("color: red")),
                .init(id: nil, kind: .number, value: .number(3)),
                .init(id: nil, kind: .number, value: .number(75.7)),
                .init(id: nil, kind: .number, value: .number(0.00001)),
                .init(id: nil, kind: .string, value: .string("-0x10")),
                .init(id: nil, kind: .string, value: .string("--1")),
                .init(id: nil, kind: .number, value: .number(1e-7)),
                .init(id: nil, kind: .string, value: .string("done"))
            ]
        )))
        let output = ConsoleOutputView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        output.filter = "loaded 3"
        output.apply(.inserted(context.console.messages))
        output.layoutIfNeeded()
        #expect(output.textLayout.textStorage.string.hasSuffix("Loaded 3 items (75%) 0 -16 NaN 1e-7 done\n"))
        context.apply(.messageAdded(.init(
            source: .init(rawValue: "javascript"), level: .init(rawValue: "error"),
            text: "Unhandled Promise Rejection",
            parameters: [.init(id: nil, kind: .error, description: "Error: failed")]
        )))
        #expect(context.console.messages.last?.textWithArguments == "Unhandled Promise Rejection Error: failed")
    }

    @Test
    func consoleFilteringPreservesTheDisplayedValueOfAReusedObject() throws {
        let context = makeContext()
        let output = ConsoleOutputView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        for description in ["before", "after"] {
            context.apply(.messageAdded(.init(
                source: .init(rawValue: "console-api"), level: .init(rawValue: "log"), text: "item",
                parameters: [.init(id: .init("same-object"), kind: .object, description: description)]
            )))
        }
        output.apply(.inserted(context.console.messages))
        output.layoutIfNeeded()
        let prefix = unsafe UIAccessibility.shouldDifferentiateWithoutColor ? "▸ LOG  " : "▸ "
        #expect(output.textLayout.textStorage.string == "\(prefix)before\n\(prefix)after\n")

        output.filter = "before"
        output.layoutIfNeeded()
        #expect(output.textLayout.textStorage.string == "\(prefix)before\n")
    }

    @Test
    func consoleInspectsObjectsAndNestedCollectionsOnDemand() async throws {
        let fixture = try await makeLiveSession()
        let backend = fixture.runtime.backend
        let console = ConsoleViewController(context: fixture.context)
        let navigation = UINavigationController(rootViewController: console)
        let window = showInWindow(navigation)
        defer { window.isHidden = true }
        fixture.context.apply(.messageAdded(.init(
            source: .init(rawValue: "console-api"), level: .init(rawValue: "log"), text: "Object",
            parameters: [.init(id: .init("root"), kind: .object, description: "Object")]
        )))
        console.output.layoutIfNeeded()
        let viewport = try #require(console.output.subviews.first { $0 is WebInspectorTextViewport })
        let button = try #require(viewport.subviews.first { $0.accessibilityTraits.contains(.button) })
        let initial = await backend.recordedCommands()
        #expect(!initial.contains { $0.method == "getProperties" || $0.method == "getCollectionEntries" })
        await backend.enqueue([
            Runtime.PropertyDescriptor(name: "answer", value: .init(id: nil, kind: .number, value: .number(42))),
            Runtime.PropertyDescriptor(name: "child", value: .init(
                id: .init("child"), kind: .object, subtype: .init(rawValue: "map"), description: "Map"
            ))
        ], for: "Runtime", method: "getProperties")

        UIView.performWithoutAnimation { _ = button.accessibilityActivate() }
        let root = try #require(navigation.topViewController as? ConsoleObjectViewController)
        root.loadViewIfNeeded()
        await root.loadTask?.value
        try #require(root.tableView.numberOfRows(inSection: 0) == 2)
        let first = root.tableView(root.tableView, cellForRowAt: IndexPath(row: 0, section: 0))
        let content = try #require(first.contentConfiguration as? UIListContentConfiguration)
        #expect(content.text == "answer")
        #expect(content.secondaryText == "42")
        await backend.enqueue([
            Runtime.CollectionEntry(
                key: .init(id: nil, kind: .string, value: .string("key")),
                value: .init(id: nil, kind: .boolean, value: .bool(true))
            )
        ], for: "Runtime", method: "getCollectionEntries")
        UIView.performWithoutAnimation {
            root.tableView(root.tableView, didSelectRowAt: IndexPath(row: 1, section: 0))
        }
        let map = try #require(navigation.topViewController as? ConsoleObjectViewController)
        map.loadViewIfNeeded()
        await map.loadTask?.value
        try #require(map.tableView.numberOfRows(inSection: 0) == 1)
        let entry = map.tableView(map.tableView, cellForRowAt: IndexPath(row: 0, section: 0))
        let pair = try #require(entry.contentConfiguration as? UIListContentConfiguration)
        #expect(pair.text == "\"key\"")
        #expect(pair.secondaryText == "true")
        let object = try #require(fixture.context.console.messages.first?.parameters.first)
        fixture.context.apply(.messageAdded(.init(
            source: .init(rawValue: "console-api"), level: .init(rawValue: "log"), text: "Proxy",
            parameters: [.init(id: .init("proxy"), kind: .object, subtype: .init(rawValue: "proxy"))]
        )))
        let proxy = try #require(fixture.context.console.messages.last?.parameters.first)
        let unavailable = ConsoleObjectViewController(objects: [proxy], context: fixture.context)
        unavailable.loadViewIfNeeded()
        #expect(unavailable.contentUnavailableConfiguration != nil)
        #expect(unavailable.loadTask == nil)
        let picker = ConsoleObjectViewController(objects: [object, proxy], context: fixture.context)
        picker.loadViewIfNeeded()
        #expect(picker.tableView.numberOfRows(inSection: 0) == 2)
        await backend.enqueue((), for: "Runtime", method: "releaseObject")
        fixture.context.apply(.messagesCleared(reason: .init(rawValue: "console-api")))
        let releases = await backend.waitForRecordedCommands(domain: "Runtime", method: "releaseObject", count: 1)
        #expect(releases.first?.payload.cast(as: Runtime.ReleaseObjectPayload.self)?.id == .init("child"))
        #expect(picker.tableView.numberOfRows(inSection: 0) == 0)
        #expect(picker.contentUnavailableConfiguration != nil)
        let expired = ConsoleObjectViewController(objects: [object], context: fixture.context)
        expired.loadViewIfNeeded()
        #expect(expired.contentUnavailableConfiguration != nil)
        #expect(expired.loadTask == nil)
    }

    @Test
    func consolePagesPropertiesWithoutExposingInternalHandlesOrOpeningSymbols() async throws {
        let fixture = try await makeLiveSession()
        let backend = fixture.runtime.backend
        fixture.context.apply(.messageAdded(.init(
            source: .init(rawValue: "console-api"), level: .init(rawValue: "log"), text: "Array",
            parameters: [.init(id: .init("array"), kind: .array)]
        )))
        let array = try #require(fixture.context.console.messages.first?.parameters.first)
        var page = (0..<100).map { index in
            Runtime.PropertyDescriptor(name: String(index), value: .init(id: nil, kind: .number, value: .number(Double(index))))
        }
        page.append(.init(name: "__proto__", value: .init(id: .init("prototype"), kind: .object)))
        var classValue = Runtime.RemoteObject(id: .init("hidden"), kind: .function, subtype: .init(rawValue: "class"))
        classValue.classPrototypeID = .init("class-prototype")
        var hidden = Runtime.PropertyDescriptor(name: "[[Value]]", value: classValue)
        hidden.isInternal = true
        page.append(hidden)
        await backend.enqueue((), for: "Runtime", method: "releaseObject")
        await backend.enqueue(page, for: "Runtime", method: "getProperties")
        let detail = ConsoleObjectViewController(objects: [array], context: fixture.context)
        detail.loadViewIfNeeded()
        await detail.loadTask?.value
        try #require(detail.tableView.numberOfRows(inSection: 0) == 102)
        await backend.enqueue([
            Runtime.PropertyDescriptor(name: "100", value: .init(id: .init("sym"), kind: .symbol, description: "Symbol()"))
        ], for: "Runtime", method: "getProperties")
        let last = IndexPath(row: 101, section: 0)
        detail.tableView(detail.tableView, didSelectRowAt: last)
        await detail.loadTask?.value
        let requests = await backend.recordedCommands().compactMap { $0.payload.cast(as: Runtime.GetPropertiesPayload.self) }
        #expect(requests.map(\.range) == [0..<100, 100..<200])
        let symbol = detail.tableView(detail.tableView, cellForRowAt: IndexPath(row: 100, section: 0))
        #expect(symbol.accessoryType == .none)
        #expect((symbol.contentConfiguration as? UIListContentConfiguration)?.secondaryText == "Symbol()")
        for _ in 0..<3 { await backend.enqueue((), for: "Runtime", method: "releaseObject") }
        fixture.context.apply(.messagesCleared(reason: .init(rawValue: "console-api")))
        let releases = await backend.waitForRecordedCommands(domain: "Runtime", method: "releaseObject", count: 4)
        let ids = releases.compactMap { $0.payload.cast(as: Runtime.ReleaseObjectPayload.self)?.id }
        #expect(Set(ids) == Set([.init("prototype"), .init("hidden"), .init("sym"), .init("class-prototype")]))
    }

    @Test
    func consoleSelectsWrappedTextAndKeepsTheRangeWhenLogsArrive() throws {
        let context = makeContext()
        let output = ConsoleOutputView(frame: CGRect(x: 0, y: 0, width: 190, height: 250))
        let prefix = String(repeating: "One two ", count: 5)
        let sample = "選択👩🏽‍💻\nnext"
        context.apply(.messageAdded(.init(
            source: .init(rawValue: "console-api"), level: .init(rawValue: "warning"), text: prefix + sample + " line"
        )))
        output.apply(.inserted(context.console.messages))
        output.layoutIfNeeded()
        let viewport = try #require(output.subviews.compactMap { $0 as? WebInspectorTextViewport }.first)
        let label = try #require((output.accessibilityElements?.first as? WebInspectorTextFragmentView))
        #expect(label.leadingBar?.color == .systemOrange)
        #expect(label.accessibilityLabel?.contains("WARNING") == true)
        let storage = output.textLayout.textStorage.string as NSString
        let range = storage.range(of: sample)
        let start = try #require(viewport.position(from: viewport.beginningOfDocument, offset: range.location))
        let end = try #require(viewport.position(from: start, offset: range.length))
        let selection = try #require(viewport.textRange(from: start, to: end))
        viewport.selectedTextRange = selection
        let rects = viewport.selectionRects(for: selection)
        let first = try #require(rects.first?.rect)
        #expect(rects.count >= 2)
        let hit = try #require(viewport.closestPosition(to: CGPoint(x: first.minX + 1, y: first.midY)))
        #expect(viewport.offset(from: start, to: hit) == 0)
        let emoji = try #require(viewport.position(from: start, offset: 2))
        let emojiRange = try #require(viewport.characterRange(byExtending: emoji, in: .right))
        let rect = viewport.firstRect(for: emojiRange)
        let trailing = try #require(viewport.characterRange(at: CGPoint(x: rect.maxX - 1, y: rect.midY)))
        #expect(viewport.text(in: trailing) == "👩🏽‍💻")
        #expect(viewport.canPerformAction(#selector(UIResponderStandardEditActions.copy(_:)), withSender: nil))
        output.append(.init(text: String(repeating: "new output\n", count: 50), level: "‹"))
        output.layoutIfNeeded()
        let preserved = try #require(viewport.selectedTextRange)
        #expect(viewport.text(in: preserved) == sample)
        #expect(output.contentOffset.y == 0)
        output.filter = "absent"
        output.layoutIfNeeded()
        #expect(!viewport.hasSelection)
    }

    @Test
    func consolePositionsHandlesForRTLTextInsideADebugMessage() throws {
        let context = makeContext()
        let output = ConsoleOutputView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        context.apply(.messageAdded(.init(
            source: .init(rawValue: "console-api"), level: .init(rawValue: "debug"), text: "Message שלום end"
        )))
        output.apply(.inserted(context.console.messages))
        output.layoutIfNeeded()
        let viewport = try #require(output.subviews.compactMap { $0 as? WebInspectorTextViewport }.first)
        let fragment = try #require(output.accessibilityElements?.first as? WebInspectorTextFragmentView)
        #expect(fragment.leadingBar?.color == .systemPurple)
        let range = (output.textLayout.textStorage.string as NSString).range(of: "שלום")
        let start = try #require(viewport.position(from: viewport.beginningOfDocument, offset: range.location))
        let end = try #require(viewport.position(from: start, offset: range.length))
        let selection = try #require(viewport.textRange(from: start, to: end))
        let rects = viewport.selectionRects(for: selection)
        #expect(rects.contains { $0.containsStart && $0.writingDirection == .rightToLeft })
        #expect(rects.contains { $0.containsEnd && $0.writingDirection == .rightToLeft })
        let left = try #require(viewport.position(within: selection, farthestIn: .left))
        #expect(viewport.offset(from: left, to: end) == 0)
        let middle = try #require(viewport.position(from: start, offset: 2))
        let character = try #require(viewport.characterRange(byExtending: middle, in: .left))
        #expect(viewport.text(in: character) == "ו")
    }

    @Test
    func consoleBoundsSurfacesForLongWrappedMessages() throws {
        let context = makeContext()
        let text = String(repeating: "A long JavaScript object ", count: 500)
        context.apply(.messageAdded(.init(
            source: .init(rawValue: "console-api"), level: .init(rawValue: "log"), text: text
        )))
        let output = ConsoleOutputView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        output.apply(.inserted(context.console.messages))
        output.layoutIfNeeded()
        let viewport = try #require(output.subviews.first { $0 is WebInspectorTextViewport })
        let surface = try #require(viewport.subviews.first { $0 is WebInspectorTextFragmentView })
        #expect(output.textLayout.textStorage.string.contains(text))
        #expect(output.contentSize.height > output.bounds.height * 10)
        #expect(surface.bounds.height < output.bounds.height * 2)
        #expect(surface.frame.contains(output.convert(CGPoint(x: 100, y: output.bounds.midY), to: viewport)))
        output.contentOffset = .zero
        output.layoutIfNeeded()
        #expect(viewport.subviews.contains { $0.frame.contains(CGPoint(x: 100, y: 30)) })
    }

    @Test
    func consoleFollowsTheTailUntilTheReaderScrollsBack() throws {
        let context = makeContext()
        for index in 0..<100 {
            context.apply(.messageAdded(.init(
                source: .init(rawValue: "console-api"), level: .init(rawValue: "log"), text: "Message \(index)"
            )))
        }
        let output = ConsoleOutputView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        let messages = context.console.messages
        output.apply(.inserted(Array(messages.prefix(90))))
        output.layoutIfNeeded()
        #expect(output.contentOffset.y > 0)
        output.apply(.inserted([messages[90]]))
        output.layoutIfNeeded()
        #expect(output.bounds.maxY == output.contentSize.height)
        output.contentOffset.y = 100
        output.apply(.inserted(Array(messages.suffix(9))))
        output.append(.init(text: "42", level: "‹"))
        output.layoutIfNeeded()
        #expect(output.contentOffset.y == 100)

        output.apply(.removedAll)
        output.apply(.inserted(messages))
        output.layoutIfNeeded()
        #expect(output.bounds.maxY == output.contentSize.height)
    }

    @Test
    func compactFactoryUsesDomainNavigationControllers() throws {
        let session = WebInspectorSession(context: makeContext())
        let contentStore = PresentationContentStore()

        let domViewController = WebInspectorTab.ContentFactory.makeViewController(
            for: .dom,
            session: session,
            contentStore: contentStore,
            hostLayout: .compact
        )
        let domNavigationController = try #require(domViewController as? DOMCompactNavigationController)
        #expect(domNavigationController.viewControllers.first is DOMTreeViewController)

        let elementViewController = WebInspectorTab.ContentFactory.makeViewController(
            for: .domElement(parent: WebInspectorTab.dom.id),
            session: session,
            contentStore: contentStore,
            hostLayout: .compact
        )
        let elementNavigationController = try #require(elementViewController as? DOMCompactNavigationController)
        #expect(elementNavigationController.viewControllers.first is DOMElementViewController)

        let networkViewController = WebInspectorTab.ContentFactory.makeViewController(
            for: .network,
            session: session,
            contentStore: contentStore,
            hostLayout: .compact
        )
        let networkNavigationController = try #require(networkViewController as? NetworkCompactNavigationController)
        #expect(networkNavigationController.viewControllers.first is NetworkListViewController)
    }

    @Test
    func regularHostWrapsDomainSplitControllersBeforeInstallingInNavigationStack() throws {
        let session = WebInspectorSession()
        let host = RegularTabContentViewController(session: session)

        host.loadViewIfNeeded()

        let rootViewController = try #require(host.viewControllers.first)
        rootViewController.loadViewIfNeeded()

        #expect(rootViewController is UISplitViewController == false)
        #expect(rootViewController.children.contains { $0 is DOMSplitViewController })
        #expect(rootViewController.navigationItem.centerItemGroups.isEmpty == false)
        #expect(
            rootViewController.navigationItem.trailingItemGroups
                .flatMap(\.barButtonItems)
                .contains { $0.accessibilityIdentifier == "WebInspector.DOM.PickButton" }
        )
    }

    @Test
    func cachedDOMTreeControllerIsSharedAcrossCompactAndRegularHosts() throws {
        let session = WebInspectorSession()
        let contentStore = PresentationContentStore()
        let compactViewController = WebInspectorTab.ContentFactory.makeViewController(
            for: .dom,
            session: session,
            contentStore: contentStore,
            hostLayout: .compact
        )
        let compactNavigationController = try #require(compactViewController as? DOMCompactNavigationController)
        let compactTreeViewController = try #require(
            compactNavigationController.viewControllers.first as? DOMTreeViewController
        )

        let regularRoot = WebInspectorTab.ContentFactory.makeViewController(
            for: .dom,
            session: session,
            contentStore: contentStore,
            hostLayout: .regular
        )
        regularRoot.loadViewIfNeeded()

        let splitViewController = try childViewController(
            ofType: DOMSplitViewController.self,
            in: regularRoot
        )
        let regularTreeViewController = try #require(
            splitRootViewController(
                ofType: DOMTreeViewController.self,
                in: splitViewController
            )
        )

        #expect(regularTreeViewController === compactTreeViewController)
    }

    @Test
    func networkDetailSelectionAndModeSurviveParentHostReplacement() async throws {
        let context = makeContext()
        let session = WebInspectorSession(context: context)
        let contentStore = PresentationContentStore()
        let requestID = await applyRequest(
            to: context,
            requestID: "1",
            url: "https://example.com/app.js"
        )
        let request = try #require(context.network.request(for: requestID))
        let model = contentStore.networkPanelModel(
            for: context,
            contextEpoch: session.interface.contextBoundContentRevision
        )
        let compactNavigationController = try #require(
            WebInspectorTab.ContentFactory.makeViewController(
                for: .network,
                session: session,
                contentStore: contentStore,
                hostLayout: .compact
            ) as? NetworkCompactNavigationController
        )
        let window = showInWindow(compactNavigationController, useUIKitVisibility: false)
        defer { window.isHidden = true }

        model.selectRequest(request)

        let didPushDetail = await waitUntilNetworkStackSynced(in: compactNavigationController) {
            compactNavigationController.viewControllers.last is NetworkDetailViewController
        }
        #expect(didPushDetail)
        let compactDetailViewController = try #require(
            compactNavigationController.viewControllers.last as? NetworkDetailViewController
        )
        compactDetailViewController.setModeForTesting(.security)
        let compactSecurityViewController = compactDetailViewController.securityViewControllerForTesting
        #expect(await waitUntilNetworkDetailRendered(in: compactDetailViewController) {
            compactSecurityViewController.snapshotForTesting.itemIdentifiers.contains(where: {
                $0.kind == .disclosure(.dnsNames)
            })
        })
        await withCheckedContinuation { continuation in
            compactSecurityViewController.toggleDisclosureForTesting(.dnsNames) {
                continuation.resume()
            }
        }
        #expect(compactSecurityViewController.expandedListsForTesting == [.dnsNames])
        let selectedEntryID = try #require(model.entryID(containing: request.id))
        #expect(model.selection == .request(entryID: selectedEntryID, requestID: request.id))

        let regularRoot = WebInspectorTab.ContentFactory.makeViewController(
            for: .network,
            session: session,
            contentStore: contentStore,
            hostLayout: .regular
        )
        regularRoot.loadViewIfNeeded()
        let splitViewController = try childViewController(
            ofType: NetworkSplitViewController.self,
            in: regularRoot
        )
        let detailViewController = try #require(
            splitRootViewController(
                ofType: NetworkDetailViewController.self,
                in: splitViewController
            )
        )
        detailViewController.loadViewIfNeeded()

        #expect(detailViewController === compactDetailViewController)
        #expect(detailViewController.currentModeForTesting == .security)
        #expect(detailViewController.securityViewControllerForTesting === compactSecurityViewController)
        #expect(compactSecurityViewController.expandedListsForTesting == [.dnsNames])
        #expect(model.selection == .request(entryID: selectedEntryID, requestID: request.id))

        let didRenderDetail = await waitUntilNetworkDetailRendered(in: detailViewController) {
            compactSecurityViewController.snapshotForTesting.itemIdentifiers.contains(where: {
                $0.kind == .dnsName(6)
            })
        }
        #expect(didRenderDetail)
    }

    private func childViewController<T: UIViewController>(
        ofType type: T.Type,
        in rootViewController: UIViewController
    ) throws -> T {
        try #require(rootViewController.children.first { $0 is T } as? T)
    }

    private func splitRootViewController<T: UIViewController>(
        ofType type: T.Type,
        in splitViewController: UISplitViewController
    ) -> T? {
        for column in splitColumns {
            guard let navigationController = splitViewController.viewController(for: column) as? UINavigationController,
                  let rootViewController = navigationController.viewControllers.first as? T else {
                continue
            }
            return rootViewController
        }
        return nil
    }

    private var splitColumns: [UISplitViewController.Column] {
        if #available(iOS 26.0, *) {
            [.primary, .supplementary, .secondary, .inspector]
        } else {
            [.primary, .supplementary, .secondary]
        }
    }

    private func makeContext() -> WebInspectorContext {
        WebInspectorContext.preview()
    }

    @discardableResult
    private func applyRequest(
        to context: WebInspectorContext,
        requestID rawRequestID: String,
        url: String
    ) async -> WebInspectorDataKit.NetworkRequest.ID {
        let requestID = WebInspectorProxyKit.Network.Request.ID(rawRequestID)
        await context.apply(
            .requestWillBeSent(
                id: requestID,
                request: WebInspectorProxyKit.Network.Request(
                    id: requestID,
                    url: url,
                    method: "GET"
                ),
                resourceType: .script,
                redirectResponse: nil,
                timestamp: 1
            )
        )
        await context.apply(
            .responseReceived(
                id: requestID,
                response: WebInspectorProxyKit.Network.Response(
                    url: url,
                    status: 200,
                    statusText: "OK",
                    mimeType: "text/javascript",
                    headers: ["content-type": "text/javascript"]
                ).reporting(
                    security: WebInspectorProxyKit.Network.Security(
                        certificate: WebInspectorProxyKit.Network.Security.Certificate(
                            subject: "example.com",
                            dnsNames: (0..<7).map { "host-\($0).example.com" }
                        )
                    )
                ),
                resourceType: .script,
                timestamp: 2
            )
        )
        await context.apply(
            .loadingFinished(
                id: requestID,
                timestamp: 3,
                sourceMapURL: nil,
                metrics: nil
            ),
        )
        return context.registeredRequest(forProxyID: requestID)!.id
    }

    private func showInWindow(
        _ viewController: UIViewController,
        useUIKitVisibility: Bool = true
    ) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = viewController
        viewController.loadViewIfNeeded()
        viewController.view.frame = window.bounds
        if useUIKitVisibility {
            window.makeKeyAndVisible()
        } else {
            activateNetworkRenderingForTesting(in: viewController)
        }
        window.layoutIfNeeded()
        return window
    }

    private func activateNetworkRenderingForTesting(in viewController: UIViewController) {
        if let navigationController = viewController as? NetworkCompactNavigationController {
            navigationController.resumeSelectionObservationForTesting()
            for child in navigationController.viewControllers {
                activateNetworkRenderingForTesting(in: child)
            }
            return
        }

        if let navigationController = viewController as? UINavigationController {
            for child in navigationController.viewControllers {
                activateNetworkRenderingForTesting(in: child)
            }
            return
        }

        if let listViewController = viewController as? NetworkListViewController {
            listViewController.resumeRenderingForTesting()
        }

        if let detailViewController = viewController as? NetworkDetailViewController {
            detailViewController.resumeRenderingForTesting()
        }
    }

    private func makeFakeContainer() async throws -> WebInspectorContainer {
        let runtime = try await WebInspectorProxyTestRuntime.start()
        return WebInspectorContainer(proxy: runtime.proxy)
    }

    private struct LiveSessionFixture {
        var runtime: WebInspectorProxyTestRuntime
        var container: WebInspectorContainer
        var context: WebInspectorContext
        var session: WebInspectorSession
    }

    private func makeLiveSession() async throws -> LiveSessionFixture {
        let runtime = try await WebInspectorProxyTestRuntime.start()
        let target = try await runtime.proxy.waitForCurrentPage()
        await runtime.backend.enqueue((), for: "Inspector", method: "enable")
        await runtime.backend.enqueue((), for: "Inspector", method: "initialized")
        await runtime.backend.enqueue((), for: "Page", method: "enable")
        await runtime.backend.enqueue((), for: "Runtime", method: "enable")
        await runtime.backend.enqueue((), for: "Page", method: "enable")
        await runtime.backend.enqueue((), for: "Network", method: "enable")
        await runtime.backend.enqueue(
            DOM.Node(id: DOM.Node.ID("presentation-document"), nodeType: 9, nodeName: "#document"),
            for: "DOM",
            method: "getDocument"
        )
        await runtime.backend.enqueue((), for: "Console", method: "enable")

        let container = WebInspectorContainer(proxy: runtime.proxy)
        let context = container.mainContext
        try await runtime.backend.waitForSubscribers(domain: "DOM", target: target, count: 1)
        try await runtime.backend.waitForSubscribers(domain: "Inspector", target: target, count: 1)
        try await runtime.backend.waitForSubscribers(domain: "CSS", target: target, count: 1)
        try await runtime.backend.waitForSubscribers(domain: "Network", target: target, count: 1)
        try await runtime.backend.waitForSubscribers(domain: "Console", target: target, count: 1)
        try await runtime.backend.waitForSubscribers(domain: "Runtime", target: target, count: 1)
        let startupState = await waitForObservedValue({ context.state }, until: { $0 != .attaching })
        try #require(startupState == .attached)
        let session = WebInspectorSession(context: context)
        return LiveSessionFixture(
            runtime: runtime,
            container: container,
            context: context,
            session: session
        )
    }

    private func attach(
        _ session: WebInspectorSession,
        perform attachAction: @escaping @MainActor () async throws -> Void = {},
        makePageUserInterfaceStyleObserver: @escaping @MainActor (
            @escaping @MainActor (UIUserInterfaceStyle) -> Void
        ) -> (any WebInspectorPageUserInterfaceStyleObserving)? = { _ in nil }
    ) async throws {
        try await session.attachForTesting(
            makeContainer: { [self] in
                try await attachAction()
                return try await makeFakeContainer()
            },
            makePageUserInterfaceStyleObserver: makePageUserInterfaceStyleObserver
        )
    }

    private func makeSessionWithNoOpAttachment(
        tabs: [WebInspectorTab] = [.dom, .network]
    ) -> WebInspectorSession {
        WebInspectorSession(context: makeContext(), tabs: tabs)
    }

    private func makeNoOpTab(
        id: WebInspectorTab.ID = "webinspector_test_noop",
        title: String = "Test"
    ) -> WebInspectorTab {
        WebInspectorTab(id: id, title: title) { _ in
            UIViewController()
        }
    }

    @MainActor
    private final class PageUserInterfaceStyleObserverRecorder {
        private let styleOnStart: UIUserInterfaceStyle
        private(set) var observers: [PageUserInterfaceStyleObserverDouble] = []

        init(styleOnStart: UIUserInterfaceStyle) {
            self.styleOnStart = styleOnStart
        }

        func makeObserver(
            apply: @escaping @MainActor (UIUserInterfaceStyle) -> Void
        ) -> (any WebInspectorPageUserInterfaceStyleObserving)? {
            let observer = PageUserInterfaceStyleObserverDouble(
                styleOnStart: styleOnStart,
                apply: apply
            )
            observers.append(observer)
            return observer
        }
    }

    @MainActor
    private final class PageUserInterfaceStyleObserverDouble: WebInspectorPageUserInterfaceStyleObserving {
        private let styleOnStart: UIUserInterfaceStyle
        private let apply: @MainActor (UIUserInterfaceStyle) -> Void
        private(set) var isStarted = false
        private(set) var isInvalidated = false

        init(
            styleOnStart: UIUserInterfaceStyle,
            apply: @escaping @MainActor (UIUserInterfaceStyle) -> Void
        ) {
            self.styleOnStart = styleOnStart
            self.apply = apply
        }

        func start() {
            guard isInvalidated == false else {
                return
            }
            isStarted = true
            publish(styleOnStart)
        }

        func invalidate() {
            isInvalidated = true
        }

        func publish(_ style: UIUserInterfaceStyle) {
            guard isInvalidated == false else {
                return
            }
            apply(style)
        }
    }

    private final class PresentationDelegateRecorder: NSObject, UIAdaptivePresentationControllerDelegate {}

    /// Holds a test-controlled terminal-dismissal state for its child, while the
    /// navigation controller supplies the real transition coordinator and
    /// appearance callbacks. It does not perform an interactive dismissal, and
    /// UIKit flows are not confirmed to pair this state with a cancelled transition.
    private final class DismissingParentViewController: UIViewController {
        override var isBeingDismissed: Bool {
            true
        }
    }

    /// Drives a navigation pop as an interactive UIKit transition whose
    /// outcome the test decides.
    @MainActor
    private final class InteractivePopTransition: NSObject,
        UINavigationControllerDelegate,
        UIViewControllerAnimatedTransitioning,
        UIViewControllerInteractiveTransitioning
    {
        private var didStart = ReplyPromise<Void>()
        private var transitionContext: (any UIViewControllerContextTransitioning)?

        func waitForStart() async throws -> any UIViewControllerContextTransitioning {
            try await waitForUITestSignal(didStart)
            didStart = ReplyPromise()
            return try #require(transitionContext)
        }

        func navigationController(
            _ navigationController: UINavigationController,
            animationControllerFor operation: UINavigationController.Operation,
            from fromVC: UIViewController,
            to toVC: UIViewController
        ) -> (any UIViewControllerAnimatedTransitioning)? {
            operation == .pop ? self : nil
        }

        func navigationController(
            _ navigationController: UINavigationController,
            interactionControllerFor animationController: any UIViewControllerAnimatedTransitioning
        ) -> (any UIViewControllerInteractiveTransitioning)? {
            self
        }

        func transitionDuration(using transitionContext: (any UIViewControllerContextTransitioning)?) -> TimeInterval {
            0
        }

        func animateTransition(using transitionContext: any UIViewControllerContextTransitioning) {}

        func startInteractiveTransition(_ transitionContext: any UIViewControllerContextTransitioning) {
            if let toView = transitionContext.view(forKey: .to) {
                transitionContext.containerView.insertSubview(toView, at: 0)
            }
            self.transitionContext = transitionContext
            didStart.fulfill(.success(()))
        }
    }

    private struct PageUserInterfaceStyleObservation {
        var token: PortableObservationTracking.Token
        var values: ObservedValues<Int>

        func cancel() {
            values.cancel()
            token.cancel()
        }
    }

    private func observePageUserInterfaceStyle(
        in session: WebInspectorSession
    ) async -> PageUserInterfaceStyleObservation {
        let token = withPortableContinuousObservation { _ in
            _ = session.pageUserInterfaceStyle
        }
        let values = await token.values {
            session.pageUserInterfaceStyle.rawValue
        }
        return PageUserInterfaceStyleObservation(token: token, values: values)
    }

    private func waitUntilDetachCount(_ count: Int, in session: WebInspectorSession) async -> Bool {
        if session.detachCountForTesting >= count {
            return true
        }
        let token = withPortableContinuousObservation { _ in
            _ = session.detachCountForTesting
        }
        defer {
            token.cancel()
        }
        let values = await token.values {
            session.detachCountForTesting
        }
        defer {
            values.cancel()
        }
        if values.latestValue.map({ $0 >= count }) == true {
            return true
        }
        return await values.waitUntil { $0 >= count } != nil
    }

    private func waitUntilCompactHostRendered(
        in viewController: CompactTabBarController,
        _ condition: @escaping @MainActor @Sendable () -> Bool
    ) async -> Bool {
        await waitForObservedCondition(
            deliveries: {
                [viewController.interfaceObservationDeliveryForTesting].compactMap { $0 }
            },
            sample: {
                condition()
            }
        )
    }

    private func waitUntilRegularHostRendered(
        in viewController: RegularTabContentViewController,
        _ condition: @escaping @MainActor @Sendable () -> Bool
    ) async -> Bool {
        await waitForObservedCondition(
            deliveries: {
                [viewController.interfaceObservationDeliveryForTesting].compactMap { $0 }
            },
            sample: {
                condition()
            }
        )
    }

    private func waitUntilNetworkStackSynced(
        in navigationController: NetworkCompactNavigationController,
        _ condition: @escaping @MainActor @Sendable () -> Bool
    ) async -> Bool {
        await waitForObservedCondition(
            deliveries: {
                [navigationController.selectionObservationDeliveryForTesting].compactMap { $0 }
            },
            sample: {
                if navigationController.view.window?.isHidden != false {
                    navigationController.syncStackForTesting()
                    for child in navigationController.viewControllers {
                        activateNetworkRenderingForTesting(in: child)
                    }
                }
                return condition()
            }
        )
    }

    private func waitUntilNetworkDetailRendered(
        in viewController: NetworkDetailViewController,
        _ condition: @escaping @MainActor @Sendable () -> Bool
    ) async -> Bool {
        await waitForObservedCondition(
            deliveries: {
                [
                    viewController.modelObservationDeliveryForTesting,
                    viewController.selectedRequestRenderObservationDeliveryForTesting,
                    viewController.responseBodyFetchObservationDeliveryForTesting,
                    viewController.bodyViewControllerForTesting.bodyObservationDeliveryForTesting,
                    viewController.bodyViewControllerForTesting.previewRenderObservationDeliveryForTesting,
                ].compactMap { $0 }
            },
            sample: {
                viewController.view.layoutIfNeeded()
                return condition()
            }
        )
    }
}
}

#endif
