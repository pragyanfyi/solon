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
        public let icon: ActionIcon
        /// What ⌘⏎ does.
        public let alternativeTitle: String?
    }

    /// Text shown in the panel, usually while a model writes it. Nothing happens with it until
    /// the user accepts it.
    public struct Proposal: Equatable {
        /// What accepting does.
        public enum Purpose: Sendable { case replaceSelection, copy }

        public let purpose: Purpose
        public fileprivate(set) var text = ""
        public fileprivate(set) var isFinished = false
        /// The user accepted it and it is being put in place.
        public fileprivate(set) var isAccepted = false
    }

    public struct Fallback {
        let action: any Action
        let needsSelection: Bool
        let isExactly: ((String) -> Bool)?

        /// - Parameters:
        ///   - needsSelection: hides the action when nothing is selected.
        ///   - isExactly: offers the action only for the queries it is meant for, and then first.
        public init(
            _ action: any Action, needsSelection: Bool = false,
            isExactly: ((String) -> Bool)? = nil
        ) {
            self.action = action
            self.needsSelection = needsSelection
            self.isExactly = isExactly
        }
    }

    /// An action that waits for the user, because it is destructive or was only proposed.
    public struct Confirmation {
        public let preview: ActionPreview
        fileprivate let action: any Action
        fileprivate let invocation: ActionInvocation
        /// Needs ⌘⏎ instead of ⏎.
        public var isDestructive: Bool { action.risk.requiresConfirmation }
    }

    public var query: String = "" {
        didSet {
            // Text fields also write back the same value, which must not drop a proposal.
            guard query != oldValue else { return }
            cancelProposal()
            confirmation = nil
            search()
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
    /// Offered after the matches for any query, because they take what was typed as an
    /// instruction or a question. They come first when it is clearly a question.
    public var fallbacks: [Fallback] = [] {
        didSet { refresh() }
    }
    /// Answers a query at once, such as a calculation. What it returns comes first. Called for
    /// every keystroke, so it must be quick.
    @ObservationIgnored public var instant: (String) -> (any Action)? = { _ in nil }
    private var instantAction: (any Action)?
    /// Searched while the user types, after a short pause.
    @ObservationIgnored public var source: (any ActionSource)?
    public private(set) var context: ContextSnapshot = .empty

    /// What `source` found.
    private var found: [any Action] = []
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    private var proposalTask: Task<Void, Never>?
    /// Changes when the panel is opened or dismissed. An action that started in an earlier
    /// session must not affect this one.
    private var session = 0
    /// The session an action is running for, so ⏎ pressed twice runs it once.
    private var runningSession: Int?
    private var isRunningCommand = false
    /// The session of a command that took the keyboard from the panel by opening an app.
    private var leftBehind: Int?
    /// An action has been running long enough that the user should see it.
    public private(set) var isBusy = false

    /// Called after an action runs, with what it returned.
    public var onResult: (ActionResult) -> Void = { _ in }

    /// Called when an action that was run from outside the panel has to be confirmed in it.
    public var onConfirmationNeeded: () -> Void = {}

    /// Copies an answer the user accepted. Set by the app.
    public var onCopy: (String) -> Void = { _ in }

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
        searchTask?.cancel()
        isBusy = false
        leftBehind = nil
        session += 1
    }

    /// The panel lost the keyboard. Usually the user went elsewhere, but a saved command also
    /// causes it when it opens an app, and must still be able to say that a later step failed.
    public func loseFocus() {
        let running = runningSession == session && isRunningCommand ? session : nil
        dismiss()
        leftBehind = running
    }

    /// Whether what an action did still concerns the user.
    private func isCurrent(_ started: Int) -> Bool { started == session || started == leftBehind }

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
        // Only ⌘⏎ confirms something destructive, so holding ⏎ cannot.
        if let confirmation { return confirmation.isDestructive ? () : await confirm() }
        guard let proposal else { return await runSelected() }
        guard proposal.isFinished, !proposal.isAccepted else { return }
        self.proposal?.isAccepted = true
        clearStatus()
        switch proposal.purpose {
        case .replaceSelection: onResult(.replaceSelection(proposal.text))
        case .copy:
            onCopy(proposal.text)
            onResult(.dismiss)
        }
    }

    /// Runs the selected action, or asks the user first if it is destructive.
    public func runSelected() async {
        guard confirmation == nil, rows.indices.contains(selectedIndex),
            let action = action(for: rows[selectedIndex].id)
        else { return }
        await start(action)
    }

    private func start(_ action: any Action) async {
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

    /// ⌘⏎: confirms, or does the other thing the selected action offers.
    public func submitAlternative() async {
        if confirmation != nil { return await confirm() }
        guard proposal == nil, rows.indices.contains(selectedIndex),
            let alternative = action(for: rows[selectedIndex].id)?.alternative
        else { return }
        await start(alternative)
    }

    /// Runs an action from outside the panel, such as its own shortcut. It still asks first if
    /// the action is destructive, and then calls `onConfirmationNeeded`.
    public func run(_ action: any Action, context: ContextSnapshot) async {
        prepareForShow(context: context)
        await start(action)
        if confirmation != nil { onConfirmationNeeded() }
    }

    /// Runs the action that waits for confirmation, exactly as it was previewed.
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
        isRunningCommand = action is RecipeAction
        let progress = Task {
            try await Task.sleep(for: .milliseconds(300))
            if started == session { isBusy = true }
        }
        defer {
            progress.cancel()
            if runningSession == started {
                runningSession = nil
                isBusy = false
            }
        }
        clearStatus()

        do {
            let result = try await action.perform(invocation)
            guard isCurrent(started) else { return }
            switch result {
            case .proposedReplacement, .answer, .text, .review:
                // The query was edited meanwhile, so this answers the old one.
                guard query == invocation.query else { return onOutdated() }
            case .dismiss, .message, .replaceSelection: break
            }
            switch result {
            case .proposedReplacement(let stream):
                follow(stream, for: .replaceSelection, from: action)
            case .answer(let stream): follow(stream, for: .copy, from: action)
            case .text(let text):
                cancelProposal()
                proposal = Proposal(purpose: .copy, text: text, isFinished: true)
            case .review(let preview, let next):
                cancelProposal()
                confirmation = Confirmation(
                    preview: preview, action: next, invocation: invocation)
            case .message(let message): status = message
            case .dismiss, .replaceSelection: break
            }
            onResult(result)
        } catch {
            guard isCurrent(started) else { return }
            fail(action, with: error)
        }
    }

    private func follow(
        _ stream: AsyncThrowingStream<String, any Error>, for purpose: Proposal.Purpose,
        from action: any Action
    ) {
        cancelProposal()
        proposal = Proposal(purpose: purpose)
        proposalTask = Task { [weak self] in
            do {
                for try await text in stream {
                    guard !Task.isCancelled else { return }
                    self?.proposal?.text = text
                }
                guard !Task.isCancelled else { return }
                self?.proposal?.isFinished = true
                if self?.proposal?.text.isEmpty == true { throw ModelError.emptyReply }
            } catch {
                guard !Task.isCancelled, let self else { return }
                // Part of an answer is still useful. Part of a rewrite would lose text.
                if purpose == .copy, proposal?.text.isEmpty == false {
                    proposal?.isFinished = true
                } else {
                    cancelProposal()
                }
                fail(action, with: error)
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
        if let instantAction, instantAction.id == id { return instantAction }
        return registry.action(for: id) ?? found.first { $0.id == id }
            ?? fallbacks.first { $0.action.id == id }?.action
    }

    private func search() {
        searchTask?.cancel()
        let query = query
        // Until the new results arrive, keep those that still fit, so the list does not flicker.
        found = found.filter { FuzzyMatcher.score(query, in: $0.title) != nil }
        guard let source, query.contains(where: { !$0.isWhitespace }) else {
            found = []
            return
        }
        searchTask = Task { [weak self] in
            // Most keystrokes are followed by another one.
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
            for await actions in source.actions(for: query) {
                guard !Task.isCancelled, let self else { return }
                found = actions
                refresh(keepingSelection: true)
            }
        }
    }

    /// Whether a word in the title starts with the query, which is what people usually type.
    private static func isCloseMatch(_ action: any Action, _ query: String) -> Bool {
        ([action.title] + action.keywords).contains { text in
            text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]).map {
                $0.lowerBound == text.startIndex
                    || !text[text.index(before: $0.lowerBound)].isLetter
            } ?? false
        }
    }

    private func refresh(keepingSelection: Bool = false) {
        // The user moved to a row, so results that arrive now must not change it.
        let selected =
            keepingSelection && selectedIndex > 0 && rows.indices.contains(selectedIndex)
            ? rows[selectedIndex].id : nil
        var actions = registry.search(query)
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        instantAction = text.isEmpty ? nil : instant(text)
        if !text.isEmpty {
            if !found.isEmpty {
                // A few letters spread over the name of an app say less than the name of a file.
                actions =
                    actions.filter { Self.isCloseMatch($0, text) } + found
                    + actions.filter { !Self.isCloseMatch($0, text) }
            }
            let offered = fallbacks.filter {
                $0.isExactly == nil && (!$0.needsSelection || context.selection != .none)
            }
            .map(\.action)
            actions = text.hasSuffix("?") ? offered.reversed() + actions : actions + offered
            let exact = fallbacks.filter { $0.isExactly?(text) == true }.map(\.action)
            // An action can be both a match and a fallback, but has only one row.
            var seen: Set<ActionID> = []
            // A command called "24/7" or a file called "1920x1080" is what the user means.
            let named =
                instantAction == nil
                ? [] : actions.filter { $0.title.localizedCaseInsensitiveContains(text) }
            let first = named + (instantAction.map { [$0] } ?? [])
            actions = (first + exact + actions).filter { seen.insert($0.id).inserted }
        }
        rows = actions.map {
            Row(
                id: $0.id, title: $0.title, subtitle: $0.subtitle, icon: $0.icon,
                alternativeTitle: $0.alternative?.title)
        }
        selectedIndex = selected.flatMap { id in rows.firstIndex { $0.id == id } } ?? 0
    }
}
