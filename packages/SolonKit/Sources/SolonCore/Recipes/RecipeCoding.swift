import Foundation

/// Why a recipe or plan could not be read. The messages follow "could not be read: ".
public enum RecipeFormatError: LocalizedError, Equatable {
    case unsupportedVersion(Int)
    case tooLarge
    case malformed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedVersion(let version):
            "It uses recipe format \(version), but this version of Solon only reads format \(Recipe.formatVersion)."
        case .tooLarge: "It is too large to be a recipe."
        case .malformed(let reason): reason
        }
    }
}

// Unknown fields are refused rather than ignored. Ignoring one could run a recipe without
// something its author relied on, and saving the recipe again would lose it.

extension Recipe: Codable {
    /// Checked before parsing, so that a huge file cannot use up memory.
    public static let maximumSize = 1_000_000

    /// Reads a recipe file. Throws `RecipeFormatError`.
    public init(json: Data) throws { self = try decodeJSON(Recipe.self, from: json) }

    /// The recipe as a file: indented and in a stable order, so it is easy to read and compare.
    public func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case version, name, triggers, requires, inputs, steps
    }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        // First, because in another version every other field may mean something else.
        let version = try fields.decode(Int.self, forKey: .version)
        guard version == Self.formatVersion else {
            throw RecipeFormatError.unsupportedVersion(version)
        }
        try decoder.refuseFields(otherThan: CodingKeys.allCases)

        name = try fields.decode(String.self, forKey: .name)
        guard name.contains(where: { !$0.isWhitespace }), !name.contains(where: \.isNewline) else {
            throw RecipeFormatError.malformed("The name must be a single line of text.")
        }
        triggers = try fields.decodeIfPresent([RecipeTrigger].self, forKey: .triggers) ?? []
        requires = try fields.decodeIfPresent([String].self, forKey: .requires) ?? []
        plan = Plan(
            inputs: try fields.decodeIfPresent([InputDefinition].self, forKey: .inputs) ?? [],
            steps: try fields.decode([PlanStep].self, forKey: .steps))
    }

    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(Self.formatVersion, forKey: .version)
        try fields.encode(name, forKey: .name)
        try fields.encode(triggers, forKey: .triggers)
        try fields.encode(requires, forKey: .requires)
        if !plan.inputs.isEmpty { try fields.encode(plan.inputs, forKey: .inputs) }
        try fields.encode(plan.steps, forKey: .steps)
    }
}

extension Plan: Codable {
    /// Reads a plan written by a planner: `{ "steps": [ … ] }`. Throws `RecipeFormatError`.
    public init(json: Data) throws { self = try decodeJSON(Plan.self, from: json) }

    private enum CodingKeys: String, CodingKey, CaseIterable { case inputs, steps }

    public init(from decoder: any Decoder) throws {
        try decoder.refuseFields(otherThan: CodingKeys.allCases)
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        inputs = try fields.decodeIfPresent([InputDefinition].self, forKey: .inputs) ?? []
        steps = try fields.decode([PlanStep].self, forKey: .steps)
    }

    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        if !inputs.isEmpty { try fields.encode(inputs, forKey: .inputs) }
        try fields.encode(steps, forKey: .steps)
    }
}

extension PlanStep: Codable {
    private enum CodingKeys: String, CodingKey, CaseIterable { case id, use, with }

    public init(from decoder: any Decoder) throws {
        try decoder.refuseFields(otherThan: CodingKeys.allCases)
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decodeIfPresent(String.self, forKey: .id)
        capability = CapabilityID(try fields.decode(String.self, forKey: .use))
        inputs = try fields.decodeIfPresent([String: StepInput].self, forKey: .with) ?? [:]
    }

    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encodeIfPresent(id, forKey: .id)
        try fields.encode(capability.rawValue, forKey: .use)
        if !inputs.isEmpty { try fields.encode(inputs, forKey: .with) }
    }
}

extension StepInput: Codable {
    private enum CodingKeys: String, CodingKey, CaseIterable { case context, input, step }

    public init(from decoder: any Decoder) throws {
        if let text = try? decoder.singleValueContainer().decode(String.self) {
            self = .literal(text)
            return
        }
        guard let fields = try? decoder.container(keyedBy: AnyKey.self), fields.allKeys.count == 1,
            let key = CodingKeys(stringValue: fields.allKeys[0].stringValue),
            let name = try? fields.decode(String.self, forKey: fields.allKeys[0])
        else {
            throw RecipeFormatError.malformed(
                "\(location(decoder.codingPath)) must be text, or one reference such as { \"context\": \"selectedText\" }."
            )
        }
        switch key {
        case .context:
            guard let value = ContextValue(rawValue: name) else {
                let known = ContextValue.allCases.map(\.rawValue).joined(separator: ", ")
                throw RecipeFormatError.malformed(
                    "\(location(decoder.codingPath)) uses \(quoted(name)) from the context. Solon knows: \(known)."
                )
            }
            self = .context(value)
        case .input: self = .recipeInput(name)
        case .step: self = .step(name)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        if case .literal(let text) = self {
            var value = encoder.singleValueContainer()
            return try value.encode(text)
        }
        var fields = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .literal: break
        case .context(let value): try fields.encode(value.rawValue, forKey: .context)
        case .recipeInput(let name): try fields.encode(name, forKey: .input)
        case .step(let id): try fields.encode(id, forKey: .step)
        }
    }
}

extension InputDefinition: Codable {
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case name, type, options, optional, description
    }

    public init(from decoder: any Decoder) throws {
        try decoder.refuseFields(otherThan: CodingKeys.allCases)
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        name = try fields.decode(String.self, forKey: .name)
        isRequired = try !(fields.decodeIfPresent(Bool.self, forKey: .optional) ?? false)
        description = try fields.decodeIfPresent(String.self, forKey: .description) ?? ""

        let options = try fields.decodeIfPresent([String].self, forKey: .options)
        let typeName = try fields.decode(String.self, forKey: .type)
        switch (typeName, options) {
        case ("text", nil): type = .text
        case ("url", nil): type = .url
        case ("file", nil): type = .file
        case ("app", nil): type = .app
        case ("choice", let options?): type = .choice(options)
        default:
            throw RecipeFormatError.malformed(
                "\(location(decoder.codingPath)) must have the type text, url, file, app, or choice with options."
            )
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(name, forKey: .name)
        if !isRequired { try fields.encode(true, forKey: .optional) }
        if !description.isEmpty { try fields.encode(description, forKey: .description) }
        let typeName: String
        switch type {
        case .text: typeName = "text"
        case .url: typeName = "url"
        case .file: typeName = "file"
        case .app: typeName = "app"
        case .choice(let options):
            typeName = "choice"
            try fields.encode(options, forKey: .options)
        }
        try fields.encode(typeName, forKey: .type)
    }
}

extension RecipeTrigger: Codable {
    private enum CodingKeys: String, CodingKey, CaseIterable { case hotkey }

    public init(from decoder: any Decoder) throws {
        try decoder.refuseFields(otherThan: CodingKeys.allCases)
        let text = try decoder.container(keyedBy: CodingKeys.self)
            .decode(String.self, forKey: .hotkey)
        guard let hotkey = HotkeyCombination(text) else {
            throw RecipeFormatError.malformed(
                "\(quoted(text)) is not a keyboard shortcut Solon can use. Write it like opt+1.")
        }
        self = .hotkey(hotkey)
    }

    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .hotkey(let hotkey): try fields.encode(hotkey.description, forKey: .hotkey)
        }
    }
}

private struct AnyKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }

    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

extension Decoder {
    fileprivate func refuseFields(otherThan known: [some CodingKey]) throws {
        let known = Set(known.map(\.stringValue))
        let fields = try container(keyedBy: AnyKey.self).allKeys.map(\.stringValue)
        if let unknown = fields.filter({ !known.contains($0) }).min() {
            throw RecipeFormatError.malformed(
                "\(location(codingPath)) has a field Solon does not know: \(quoted(unknown)).")
        }
    }
}

private func decodeJSON<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
    guard data.count <= Recipe.maximumSize else { throw RecipeFormatError.tooLarge }
    do {
        return try JSONDecoder().decode(type, from: data)
    } catch let error as DecodingError {
        throw RecipeFormatError.malformed(message(for: error))
    }
}

/// `DecodingError` describes itself in terms of Swift types, which means nothing to a user.
private func message(for error: DecodingError) -> String {
    switch error {
    case .keyNotFound(let key, let context):
        "\(location(context.codingPath)) is missing \(quoted(key.stringValue))."
    case .typeMismatch(_, let context), .valueNotFound(_, let context):
        "\(location(context.codingPath)) has the wrong kind of value."
    default: "It is not valid JSON."
    }
}

/// Where in the file a problem is, such as "steps › 2 › with". Counts from 1.
private func location(_ path: [any CodingKey]) -> String {
    guard !path.isEmpty else { return "The file" }
    return path.map { key in key.intValue.map { "\($0 + 1)" } ?? shortened(key.stringValue) }
        .joined(separator: " › ")
}
