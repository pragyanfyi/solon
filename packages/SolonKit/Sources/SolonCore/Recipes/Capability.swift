/// One thing Solon can do, such as `app.open` or `window.move`.
///
/// An `Action` is what the panel lists and runs. A capability is what plans are made of: it
/// has typed inputs, so a model or a recipe can fill them in and Solon can check them first.
/// See `docs/adr/0006-ai-plans-solon-runs.md`.
public protocol Capability: Sendable {
    /// Saved recipes refer to this, so it must not change.
    var id: CapabilityID { get }
    /// Tells the user and the planner what this does.
    var description: String { get }
    var inputs: [InputDefinition] { get }
    /// What `perform` returns, or `nil` if it returns nothing.
    var output: ValueType? { get }
    /// Has no default, unlike `Action.risk`, because a model may choose this capability.
    var risk: RiskLevel { get }

    /// Tells the user what one step does, such as "Open Notes".
    ///
    /// - Parameter inputs: a value, or words such as "the selected text", by input name.
    func summary(of inputs: [String: String]) -> String

    /// Runs with inputs that were checked against `inputs`.
    ///
    /// Must return a value of the type in `output`. Should stop early when its task is
    /// cancelled.
    func perform(_ invocation: CapabilityInvocation) async throws -> PlanValue?
}

extension Capability {
    public func summary(of inputs: [String: String]) -> String {
        let values = self.inputs.compactMap { inputs[$0.name] }
        return values.isEmpty ? description : "\(description) (\(values.joined(separator: ", ")))"
    }
}

/// A stable identifier, such as `app.open`.
public struct CapabilityID: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral,
    CustomStringConvertible
{
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }

    public var description: String { rawValue }
}

/// Everything a capability gets when it runs.
public struct CapabilityInvocation: Sendable {
    /// Checked values by input name. Every required input is present.
    public var inputs: [String: PlanValue]
    /// Which app, window or selection to work on. What to do comes only from `inputs`.
    public var context: ContextSnapshot

    public init(inputs: [String: PlanValue], context: ContextSnapshot) {
        self.inputs = inputs
        self.context = context
    }
}

/// Holds every capability that plans and recipes can use.
public struct CapabilityRegistry: Sendable {
    private var capabilities: [CapabilityID: any Capability] = [:]
    private var order: [CapabilityID] = []

    public init(_ capabilities: [any Capability] = []) {
        for capability in capabilities { register(capability) }
    }

    /// Adds a capability, replacing any capability with the same id.
    public mutating func register(_ capability: any Capability) {
        if capabilities[capability.id] == nil { order.append(capability.id) }
        capabilities[capability.id] = capability
    }

    public func capability(for id: CapabilityID) -> (any Capability)? { capabilities[id] }

    /// Every capability, in registration order.
    public var all: [any Capability] { order.compactMap { capabilities[$0] } }
}
