import Foundation
import Observation
import SolonCore
import SolonProviders

/// State for the command panel: the query, the matching results and the selection.
@MainActor
@Observable
public final class PanelModel {
    public struct Row: Identifiable, Equatable {
        public let id: ActionID
        public let title: String
        public let subtitle: String?
    }

    /// Text a model wrote to replace the selection. Nothing changes until it is accepted.
    public struct Proposal: Equatable {
        public fileprivate(set) var text = ""
        public fileprivate(set) var isFinished = false
        /// The user accepted it and it is being put in place.
        public fileprivate(set) var isAccepted = false
    }

    /// A destructive action that waits for the user's confirmation.
    public struct Confirmation {
        public let preview: ActionPreview
        fileprivate let action: any Action
        fileprivate let invocation: ActionInvocation
    }

    public var query: String = "" {
        didSet {
            // Text fields also write back the same value, which must not drop a proposal.
            guard query != oldValue else { return }
            cancelProposal()
            confirmation = nil
            refresh()
        }
    }
    public private(set) var rows: [Row] = []
    public private(set) var selectedIndex: Int = 0
    /// Shown instead of the results while it is not nil.
    public private(set) var proposal: Proposal?
    /// Shown instead of the results while it is not nil.
    public private(set) var confirmation: Confirmation?
    /// A short message shown under the results, such as an error.
    public private(set) var status: String?
    /// Goes with `status`: a page where the user can fix the problem.
    public private(set) var statusLink: (title: String, url: URL)?
    /// Changes every time the panel is shown, so the view can re-focus the search field.
    public private(set) var focusRequest = 0

    public var registry: ActionRegistry {
        didSet { refresh() }
    }
    /// Offered after the matches for any query, such as an action that takes what was typed
    /// as an instruction.
    public var fallback: (any Action)? {
        didSet { refresh() }
    }
    public private(set) var context: ContextSnapshot = .empty

    private var proposalTask: Task<Void, Never>?
    /// Changes when the panel is opened or dismissed. An action that started in an earlier
    /// session must not affect this one.
    private var session = 0
    /// The session an action is running for, so ⏎ pressed twice runs it once.
    private var runningSession: Int?

    /// Called after an action runs, with what it returned.
    public var onResult: (ActionResult) -> Void = { _ in }

    /// Called when an action fails, with the message to show. The action may have hidden
    /// the panel by then.
    public var onFailure: (String) -> Void = { _ in }

    /// Called when a proposal was dropped because the query changed while its action was
    /// starting. The action may have hidden the panel by then.
    public var onOutdated: () -> Void = {}

    public init(registry: ActionRegistry = ActionRegistry()) {
        self.registry = registry
        refresh()
    }

    /// Resets the panel for a fresh invocation.
    public func prepareForShow(context: ContextSnapshot) {
        self.context = context
        dismiss()
        clearStatus()
        query = ""
        focusRequest += 1
        refresh()
    }

    /// Drops the proposal and the result of any action still running, because the user is done
    /// with them.
    public func dismiss() {
        cancelProposal()
        confirmation = nil
        session += 1
    }

    /// Shows a short message under the results. An accepted proposal can be tried again.
    public func report(_ message: String) {
        status = message
        statusLink = nil
        proposal?.isAccepted = false
    }

    public func moveSelection(by offset: Int) {
        guard proposal == nil, confirmation == nil, !rows.isEmpty else { return }
        selectedIndex = min(max(selectedIndex + offset, 0), rows.count - 1)
    }

    public func select(_ id: ActionID) {
        if let index = rows.firstIndex(where: { $0.id == id }) { selectedIndex = index }
    }

    /// Stops writing and drops the proposal.
    public func cancelProposal() {
        proposalTask?.cancel()
        proposalTask = nil
        proposal = nil
    }

    /// ⏎: accepts the finished proposal, or runs the selected action.
    ///
    /// The proposal stays until the panel is dismissed, so it is not lost if replacing the
    /// selection fails.
    public func submit() async {
        guard let proposal else { return await runSelected() }
        guard proposal.isFinished, !proposal.isAccepted else { return }
        self.proposal?.isAccepted = true
        clearStatus()
        onResult(.replaceSelection(proposal.text))
    }

    /// Runs the selected action, or asks the user first if it is destructive.
    public func runSelected() async {
        // Only ⌘⏎ confirms, so holding ⏎ cannot.
        guard confirmation == nil, rows.indices.contains(selectedIndex),
            let action = action(for: rows[selectedIndex].id)
        else { return }
        let invocation = ActionInvocation(query: query, context: context)
        guard !action.risk.requiresConfirmation else {
            guard runningSession != session else { return }
            clearStatus()
            confirmation = Confirmation(
                preview: action.preview(for: invocation), action: action, invocation: invocation)
            return
        }
        await run(action, invocation)
    }

    /// ⌘⏎: runs the action that waits for confirmation, exactly as it was previewed.
    public func confirm() async {
        guard let confirmation else { return }
        self.confirmation = nil
        await run(confirmation.action, confirmation.invocation)
    }

    public func cancelConfirmation() {
        confirmation = nil
    }

    private func run(_ action: any Action, _ invocation: ActionInvocation) async {
        guard runningSession != session else { return }
        let started = session
        runningSession = started
        defer { if runningSession == started { runningSession = nil } }
        clearStatus()

        do {
            let result = try await action.perform(invocation)
            guard started == session else { return }
            if case .proposedReplacement(let stream) = result {
                // The instruction was edited meanwhile, so this answers the old one.
                guard query == invocation.query else { return onOutdated() }
                follow(stream, from: action)
            }
            onResult(result)
        } catch {
            guard started == session else { return }
            fail(action, with: error)
        }
    }

    private func follow(
        _ stream: AsyncThrowingStream<String, any Error>, from action: any Action
    ) {
        cancelProposal()
        proposal = Proposal()
        proposalTask = Task { [weak self] in
            do {
                for try await text in stream {
                    guard !Task.isCancelled else { return }
                    self?.proposal?.text = text
                }
                guard !Task.isCancelled else { return }
                self?.proposal?.isFinished = true
            } catch {
                guard !Task.isCancelled else { return }
                self?.cancelProposal()
                self?.fail(action, with: error)
            }
        }
    }

    private func fail(_ action: any Action, with error: any Error) {
        let message = "\(action.title) failed: \(error.localizedDescription)"
        status = message
        statusLink = (error as? ModelError)?.link
        onFailure(message)
    }

    private func clearStatus() {
        status = nil
        statusLink = nil
    }

    private func action(for id: ActionID) -> (any Action)? {
        registry.action(for: id) ?? (fallback?.id == id ? fallback : nil)
    }

    private func refresh() {
        var actions = registry.search(query)
        if let fallback, query.contains(where: { !$0.isWhitespace }) {
            // With nothing selected it cannot work, so offer it only when it is all there is.
            if context.selection != .none || actions.isEmpty { actions.append(fallback) }
        }
        rows = actions.map {
            Row(id: $0.id, title: $0.title, subtitle: $0.subtitle)
        }
        selectedIndex = 0
    }
}
