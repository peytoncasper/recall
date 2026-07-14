import AppKit
import Combine
import RecallCore
import SwiftUI

@MainActor
final class RecallApplicationDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let index: LocalSearchIndex
    private let model: SearchViewModel
    private let popover = NSPopover()
    private var popoverController: NSHostingController<RecallPopoverView>?
    private var statusItem: NSStatusItem!
    private var subscriptions = Set<AnyCancellable>()
    private var iconTimer: Timer?
    private var iconAngle = 0
    private var shouldRevealCompletion = false
    private var historyWatcher: TranscriptHistoryWatcher?

    override init() {
        let access = HistoryAccessController.shared
        let index = LocalSearchIndex(
            historyDirectories: RecallRuntime.isSandboxedDistribution
                ? access.historyDirectories
                : nil
        )
        self.index = index
        model = SearchViewModel(
            service: HarnessSearchService(localIndex: index),
            historyAccessController: access
        )
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(togglePopover)
        button.toolTip = "Recall"
        setStatusIcon("clock.arrow.circlepath")

        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentSize = NSSize(
            width: RecallPopoverMetrics.width,
            height: RecallPopoverMetrics.standardHeight
        )
        let controller = NSHostingController(
            rootView: RecallPopoverView(model: model) { [weak self] in
                self?.searchWasSubmitted()
            }
        )
        popoverController = controller
        popover.contentViewController = controller

        model.$state
            .removeDuplicates()
            .sink { [weak self] state in
                DispatchQueue.main.async {
                    self?.stateDidChange(state)
                }
            }
            .store(in: &subscriptions)

        model.$activities
            .sink { [weak self] activities in
                guard let self, self.model.isSearching else { return }
                self.statusItem.button?.toolTip = activities.last?.message ?? "Recall is searching"
            }
            .store(in: &subscriptions)

        configureHistoryMonitoring()

        index.refreshInBackground()


        NotificationCenter.default.publisher(for: .recallHistoryAccessDidChange)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.historyAccessDidChange() }
            }
            .store(in: &subscriptions)

        if RecallRuntime.isSandboxedDistribution,
           !HistoryAccessController.shared.hasAnyHistoryAccess {
            DispatchQueue.main.async { [weak self] in self?.showPopover() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.cancel()
        historyWatcher?.stop()
        stopIconAnimation()
    }

    func popoverDidClose(_ notification: Notification) {
        if !model.isSearching {
            setStatusIcon("clock.arrow.circlepath")
            statusItem.button?.toolTip = "Recall"
        }
    }

    @objc private func togglePopover() {
        popover.isShown ? popover.performClose(nil) : showPopover()
    }

    private func searchWasSubmitted() {
        shouldRevealCompletion = true
        popover.performClose(nil)
    }

    private func historyAccessDidChange() {
        index.configureHistoryDirectories(HistoryAccessController.shared.historyDirectories)
        historyWatcher?.stop()
        historyWatcher = nil
        configureHistoryMonitoring()
        index.refreshInBackground()
    }

    private func configureHistoryMonitoring() {
        guard !index.historyDirectories.isEmpty else { return }
        let watcher = TranscriptHistoryWatcher(index: index)
        watcher.start()
        historyWatcher = watcher
    }

    private func stateDidChange(_ state: SearchViewModel.State) {
        updatePopoverSize(for: state)
        switch state {
        case .searching:
            startIconAnimation()
            statusItem.button?.toolTip = "Recall is searching"
        case .results:
            stopIconAnimation()
            setStatusIcon("checkmark.circle")
            statusItem.button?.toolTip = model.candidates.count == 1
                ? "Recall found 1 result"
                : "Recall found \(model.candidates.count) results"
            revealCompletionIfNeeded()
        case .noMatch:
            stopIconAnimation()
            setStatusIcon("questionmark.circle")
            statusItem.button?.toolTip = "Recall found no strong match"
            revealCompletionIfNeeded()
        case .failed:
            stopIconAnimation()
            setStatusIcon("exclamationmark.triangle")
            statusItem.button?.toolTip = "Recall search failed"
            revealCompletionIfNeeded()
        case .idle:
            shouldRevealCompletion = false
            stopIconAnimation()
            setStatusIcon("clock.arrow.circlepath")
            statusItem.button?.toolTip = "Recall"
        }
    }

    private func revealCompletionIfNeeded() {
        guard shouldRevealCompletion else { return }
        shouldRevealCompletion = false
        showPopover()
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func updatePopoverSize(for state: SearchViewModel.State) {
        guard state == .results else {
            popover.contentSize = NSSize(
                width: RecallPopoverMetrics.width,
                height: RecallPopoverMetrics.standardHeight
            )
            return
        }

        DispatchQueue.main.async { [weak self] in
            guard let self, let controller = self.popoverController else { return }
            let measured = controller.sizeThatFits(in: CGSize(
                width: RecallPopoverMetrics.width,
                height: RecallPopoverMetrics.maximumHeight
            ))
            self.popover.contentSize = NSSize(
                width: RecallPopoverMetrics.width,
                height: min(measured.height, RecallPopoverMetrics.maximumHeight)
            )
        }
    }

    private func startIconAnimation() {
        guard iconTimer == nil else { return }
        iconAngle = 0
        let timer = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.advanceIconAnimation() }
        }
        iconTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func advanceIconAnimation() {
        iconAngle = (iconAngle + 45) % 360
        guard let base = statusImage(named: "arrow.triangle.2.circlepath") else { return }
        statusItem.button?.image = rotatedImage(base, degrees: CGFloat(iconAngle))
    }

    private func stopIconAnimation() {
        iconTimer?.invalidate()
        iconTimer = nil
        iconAngle = 0
    }

    private func setStatusIcon(_ name: String) {
        statusItem?.button?.image = statusImage(named: name)
    }

    private func statusImage(named name: String) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Recall")?
            .withSymbolConfiguration(configuration)
        image?.isTemplate = true
        return image
    }

    private func rotatedImage(_ source: NSImage, degrees: CGFloat) -> NSImage {
        let result = NSImage(size: source.size)
        result.lockFocus()
        let transform = NSAffineTransform()
        transform.translateX(by: source.size.width / 2, yBy: source.size.height / 2)
        transform.rotate(byDegrees: degrees)
        transform.translateX(by: -source.size.width / 2, yBy: -source.size.height / 2)
        transform.concat()
        source.draw(in: NSRect(origin: .zero, size: source.size))
        result.unlockFocus()
        result.isTemplate = true
        return result
    }
}
