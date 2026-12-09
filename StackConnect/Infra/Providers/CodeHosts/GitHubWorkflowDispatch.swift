import Foundation

/// Reads whether a GitHub Actions workflow file can be run by hand
/// (`on: workflow_dispatch`) and, when it can, its inputs (plan
/// `code-navigation.md`, phase 5): the run sheet only lists such workflows
/// and builds its form from `workflow_dispatch.inputs`.
///
/// Like `GitHubWorkflowJobsParser` (whose line helpers it shares), a small,
/// tolerant reader, not a YAML parser: `on:` as a string, an inline list, a
/// block list or a block map; inputs as block maps with `description`,
/// `required`, `default`, `type` (string, choice, boolean, number,
/// environment) and `options` (inline or block list). Answers `nil` when the
/// workflow can't be run by hand or the file can't be followed safely (the
/// workflow is then left out rather than offered with a wrong form).
enum GitHubWorkflowDispatchParser {

    /// The inputs of a workflow that declares `workflow_dispatch` (empty
    /// when it has none), or `nil`.
    static func inputs(in yaml: String) -> [CodeWorkflowInput]? {
        guard let lines = GitHubWorkflowJobsParser.significantLines(of: yaml) else { return nil }
        // `on` (or `true`, how YAML 1.1 reads a bare `on`), at the top level.
        guard let onIndex = lines.firstIndex(where: { line in
            guard line.indent == 0, let key = GitHubWorkflowJobsParser.key(of: line.text)?.key else { return false }
            return key == "on" || key == "true"
        }), let onEntry = GitHubWorkflowJobsParser.key(of: lines[onIndex].text) else { return nil }

        if !onEntry.value.isEmpty {
            return declaresDispatch(inline: onEntry.value) ? [] : nil
        }
        let block = Array(lines[(onIndex + 1)...].prefix { $0.indent > 0 })
        guard let eventIndent = block.first?.indent else { return nil }

        // A block list of event names.
        if block[0].text.hasPrefix("-") {
            let events = block.filter { $0.indent == eventIndent && $0.text.hasPrefix("-") }
                .map { GitHubWorkflowJobsParser.unquote(String($0.text.dropFirst()).trimmingCharacters(in: .whitespaces)) }
            return events.contains(dispatchEvent) ? [] : nil
        }

        // A block map of events.
        guard let dispatchIndex = block.firstIndex(where: { line in
            line.indent == eventIndent && GitHubWorkflowJobsParser.key(of: line.text)?.key == dispatchEvent
        }), let dispatchEntry = GitHubWorkflowJobsParser.key(of: block[dispatchIndex].text) else { return nil }
        guard dispatchEntry.value.isEmpty else {
            // `workflow_dispatch:` with `{}`, `null` or `~`: no inputs.
            return []
        }
        let body = Array(block[(dispatchIndex + 1)...].prefix { $0.indent > eventIndent })
        guard let fieldIndent = body.first?.indent else { return [] }
        guard let inputsIndex = body.firstIndex(where: { line in
            line.indent == fieldIndent && GitHubWorkflowJobsParser.key(of: line.text)?.key == "inputs"
        }) else { return [] }
        guard let inputsEntry = GitHubWorkflowJobsParser.key(of: body[inputsIndex].text) else { return nil }
        if !inputsEntry.value.isEmpty {
            // `inputs: {}` is none; anything else inline isn't followed.
            return inputsEntry.value == "{}" ? [] : nil
        }
        let inputLines = Array(body[(inputsIndex + 1)...].prefix { $0.indent > fieldIndent })
        return parseInputs(inputLines)
    }

    static let dispatchEvent = "workflow_dispatch"

    /// `on: workflow_dispatch`, `on: [push, workflow_dispatch]`,
    /// `on: { workflow_dispatch: … }`.
    private static func declaresDispatch(inline value: String) -> Bool {
        if value.hasPrefix("[") {
            return GitHubWorkflowJobsParser.inlineList(value)?.contains(dispatchEvent) ?? false
        }
        if value.hasPrefix("{") {
            return value.contains(dispatchEvent)
        }
        return GitHubWorkflowJobsParser.unquote(value) == dispatchEvent
    }

    // MARK: Inputs

    private static func parseInputs(_ lines: [GitHubWorkflowJobsParser.Line]) -> [CodeWorkflowInput]? {
        guard let inputIndent = lines.first?.indent else { return [] }
        var inputs: [CodeWorkflowInput] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            guard line.indent == inputIndent, let entry = GitHubWorkflowJobsParser.key(of: line.text) else { return nil }
            var body: [GitHubWorkflowJobsParser.Line] = []
            index += 1
            while index < lines.count, lines[index].indent > inputIndent {
                body.append(lines[index])
                index += 1
            }
            if index < lines.count, lines[index].indent < inputIndent { return nil }
            if !entry.value.isEmpty, entry.value != "{}" { return nil }
            guard let input = parseInput(name: entry.key, body: body) else { return nil }
            inputs.append(input)
        }
        return inputs
    }

    private static func parseInput(name: String, body: [GitHubWorkflowJobsParser.Line]) -> CodeWorkflowInput? {
        var fields: [String: String] = [:]
        var options: [String] = []
        var index = 0
        let fieldIndent = body.first?.indent ?? 0
        while index < body.count {
            let line = body[index]
            guard line.indent == fieldIndent, let entry = GitHubWorkflowJobsParser.key(of: line.text) else { return nil }
            index += 1
            var nested: [GitHubWorkflowJobsParser.Line] = []
            // A compact block list may sit at the field's own indentation.
            while index < body.count,
                  body[index].indent > fieldIndent || (body[index].indent == fieldIndent && body[index].text.hasPrefix("-")) {
                nested.append(body[index])
                index += 1
            }
            let value = entry.value
            if value.hasPrefix("&") || value.hasPrefix("*") { return nil }
            switch entry.key {
            case "options":
                if value.hasPrefix("[") {
                    guard let list = GitHubWorkflowJobsParser.inlineList(value) else { return nil }
                    options = list
                } else if value.isEmpty {
                    for item in nested {
                        guard item.text.hasPrefix("-") else { return nil }
                        let option = GitHubWorkflowJobsParser.unquote(String(item.text.dropFirst()).trimmingCharacters(in: .whitespaces))
                        if !option.isEmpty { options.append(option) }
                    }
                } else {
                    return nil
                }
            case "description":
                if value.isEmpty || value.hasPrefix("|") || value.hasPrefix(">") {
                    fields["description"] = nested.map(\.text).joined(separator: " ")
                } else {
                    fields["description"] = GitHubWorkflowJobsParser.unquote(value)
                }
            default:
                if !value.isEmpty {
                    fields[entry.key] = GitHubWorkflowJobsParser.unquote(value)
                }
            }
        }

        let required = fields["required"]?.lowercased() == "true"
        var defaultValue = fields["default"]
        let kind: CodeWorkflowInput.Kind
        switch fields["type"]?.lowercased() {
        case "choice"?:
            kind = options.isEmpty ? .string : .choice
        case "boolean"?:
            kind = .boolean
            defaultValue = defaultValue.map { $0.lowercased() == "true" ? "true" : "false" }
        case "number"?:
            kind = .number
        default:
            // string, environment, or no type.
            kind = .string
        }
        let summary = fields["description"].flatMap { $0.isEmpty ? nil : $0 }
        return CodeWorkflowInput(name: name, summary: summary, kind: kind, defaultValue: defaultValue,
                                 options: kind == .choice ? options : [], isRequired: required)
    }
}
