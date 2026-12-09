import Foundation

// MARK: - Workflow job

/// One job of a GitHub Actions workflow file (`jobs.<id>`), the fields the
/// run detail needs to list the jobs GitHub hasn't created yet (plan
/// `code-navigation.md`, phase 4).
struct GitHubWorkflowJob: Hashable, Sendable {
    /// The key under `jobs:`.
    let id: String
    /// `name:`, raw (it may hold `${{ … }}` expressions).
    var name: String?
    /// `needs:`: the ids of the jobs it runs after.
    var needs: [String] = []
    /// It has a `strategy.matrix`: GitHub names its runs "<name> (<values>)".
    var hasMatrix = false
    /// `if:`, raw.
    var condition: String?

    /// The name GitHub gives the job's runs: `name:` or the id.
    var runName: String { name ?? id }

    /// `runName` without its expressions: the literal text before the first
    /// `${{` ("Test ${{ matrix.os }}" → "Test"); the id when nothing is left.
    var literalName: String {
        guard let range = runName.range(of: "${{") else { return runName }
        let prefix = runName[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
        return prefix.isEmpty ? id : prefix
    }
}

// MARK: - Parser

/// A small, tolerant reader of the `jobs:` map of a workflow file: the job
/// ids and their `name:`, `needs:`, `strategy.matrix` and `if:`. Not a YAML
/// parser: block (indentation-based) mappings and sequences, inline lists,
/// quoted scalars and comments only. On anything it doesn't follow (tabs,
/// flow mappings, anchors, odd indentation) it answers `nil` and the run
/// detail lists only the jobs GitHub returned. Never crashes.
enum GitHubWorkflowJobsParser {

    /// The workflow's jobs in file order, or `nil` when unsure.
    static func jobs(in yaml: String) -> [GitHubWorkflowJob]? {
        guard let lines = significantLines(of: yaml) else { return nil }
        guard let jobsIndex = lines.firstIndex(where: { $0.indent == 0 && key(of: $0.text)?.key == "jobs" }),
              let jobsEntry = key(of: lines[jobsIndex].text), jobsEntry.value.isEmpty else { return nil }

        // The block under `jobs:`, up to the next top-level key.
        var block: [Line] = []
        for line in lines[(jobsIndex + 1)...] {
            if line.indent == 0 { break }
            block.append(line)
        }
        guard let jobIndent = block.first?.indent else { return nil }

        var jobs: [GitHubWorkflowJob] = []
        var index = 0
        while index < block.count {
            let line = block[index]
            guard line.indent == jobIndent, let entry = key(of: line.text), entry.value.isEmpty,
                  isJobId(entry.key) else { return nil }
            var body: [Line] = []
            index += 1
            while index < block.count, block[index].indent > jobIndent {
                body.append(block[index])
                index += 1
            }
            if index < block.count, block[index].indent < jobIndent { return nil }
            guard let job = parseJob(id: entry.key, body: body) else { return nil }
            jobs.append(job)
        }
        return jobs.isEmpty ? nil : jobs
    }

    // MARK: Job

    private static func parseJob(id: String, body: [Line]) -> GitHubWorkflowJob? {
        var job = GitHubWorkflowJob(id: id)
        guard let fieldIndent = body.first?.indent else { return job }
        /// The field whose value is a block (empty after the colon), and the
        /// lines under it.
        var openField: String?
        var openLines: [Line] = []

        func closeField() -> Bool {
            defer {
                openField = nil
                openLines = []
            }
            switch openField {
            case "needs"?:
                var needs: [String] = []
                for line in openLines {
                    guard line.text.hasPrefix("-") else { return false }
                    let item = unquote(String(line.text.dropFirst()).trimmingCharacters(in: .whitespaces))
                    if !item.isEmpty { needs.append(item) }
                }
                job.needs = needs
            case "strategy"?:
                guard let inner = openLines.first?.indent else { return true }
                job.hasMatrix = openLines.contains { $0.indent == inner && key(of: $0.text)?.key == "matrix" }
            case "if"?:
                job.condition = openLines.map(\.text).joined(separator: " ")
            default:
                break
            }
            return true
        }

        for line in body {
            if line.indent < fieldIndent { return nil }
            if line.indent > fieldIndent || (line.text.hasPrefix("-") && openField != nil) {
                // Inside the open field's block (a compact sequence may sit
                // at the field's own indentation).
                guard openField != nil else { return nil }
                openLines.append(line)
                continue
            }
            guard closeField(), let entry = key(of: line.text) else { return nil }
            if entry.key.hasPrefix("<<") { return nil }
            let value = entry.value
            if value.isEmpty || value == "|" || value == ">" || value.hasPrefix("|") || value.hasPrefix(">") {
                openField = entry.key
                if entry.key == "if", !value.isEmpty { job.condition = "" }
                continue
            }
            if value.hasPrefix("&") || value.hasPrefix("*") { return nil }
            switch entry.key {
            case "name":
                job.name = unquote(value)
            case "needs":
                if value.hasPrefix("[") {
                    guard let list = inlineList(value) else { return nil }
                    job.needs = list
                } else {
                    job.needs = [unquote(value)]
                }
            case "strategy":
                // `strategy: { matrix: … }`
                job.hasMatrix = value.contains("matrix")
            case "if":
                job.condition = unquote(value)
            default:
                break
            }
        }
        guard closeField() else { return nil }
        return job
    }

    // MARK: Lines

    struct Line: Equatable {
        let indent: Int
        /// Without indentation, comment and trailing spaces; never empty.
        let text: String
    }

    /// The lines with content, comments removed; `nil` when a line is
    /// indented with tabs (not YAML).
    static func significantLines(of yaml: String) -> [Line]? {
        var lines: [Line] = []
        for raw in yaml.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            let leading = raw.prefix { $0 == " " || $0 == "\t" }
            if leading.contains("\t") { return nil }
            let text = stripComment(String(raw.dropFirst(leading.count))).trimmingCharacters(in: .whitespaces)
            if text.isEmpty || text == "---" || text == "..." { continue }
            lines.append(Line(indent: leading.count, text: text))
        }
        return lines
    }

    /// `text` without a `#` comment (one at the start, or after a space,
    /// outside quotes).
    static func stripComment(_ text: String) -> String {
        var quote: Character?
        var previous: Character = " "
        for (offset, character) in text.enumerated() {
            if let open = quote {
                if character == open { quote = nil }
            } else if character == "\"" || character == "'" {
                if previous == " " || previous == ":" || previous == "[" || previous == "," || offset == 0 { quote = character }
            } else if character == "#", previous == " " || previous == "\t" || offset == 0 {
                return String(text.prefix(offset))
            }
            previous = character
        }
        return text
    }

    /// "key: value" → ("key", "value"); "key:" → ("key", ""); the key may be
    /// quoted. `nil` when the line isn't a mapping entry (a list item, a
    /// plain scalar).
    static func key(of text: String) -> (key: String, value: String)? {
        if text.hasPrefix("-") { return nil }
        var quote: Character?
        let characters = Array(text)
        for (offset, character) in characters.enumerated() {
            if let open = quote {
                if character == open { quote = nil }
                continue
            }
            if offset == 0, character == "\"" || character == "'" {
                quote = character
                continue
            }
            guard character == ":" else { continue }
            let isEnd = offset + 1 == characters.count
            guard isEnd || characters[offset + 1] == " " else { continue }
            let key = unquote(String(characters[..<offset]).trimmingCharacters(in: .whitespaces))
            let value = isEnd ? "" : String(characters[(offset + 1)...]).trimmingCharacters(in: .whitespaces)
            return key.isEmpty ? nil : (key, value)
        }
        return nil
    }

    /// GitHub's rule for job ids: a letter or `_`, then letters, digits, `-`
    /// or `_`.
    static func isJobId(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first,
              CharacterSet.letters.contains(first) || first == "_" else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return text.unicodeScalars.allSatisfy { allowed.contains($0) && $0.isASCII }
    }

    /// A quoted scalar's text ('' and \" unescaped); a plain one as is.
    static func unquote(_ text: String) -> String {
        guard text.count >= 2, let first = text.first, first == text.last, first == "\"" || first == "'" else { return text }
        let inner = String(text.dropFirst().dropLast())
        if first == "'" { return inner.replacingOccurrences(of: "''", with: "'") }
        return inner.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
    }

    /// "[a, 'b', "c"]" → ["a", "b", "c"]; `nil` when not closed.
    static func inlineList(_ text: String) -> [String]? {
        guard text.hasPrefix("["), text.hasSuffix("]") else { return nil }
        let inner = text.dropFirst().dropLast()
        var items: [String] = []
        var current = ""
        var quote: Character?
        for character in inner {
            if let open = quote {
                if character == open { quote = nil }
                current.append(character)
            } else if character == "\"" || character == "'" {
                quote = character
                current.append(character)
            } else if character == "," {
                items.append(current)
                current = ""
            } else if character == "[" || character == "{" {
                return nil
            } else {
                current.append(character)
            }
        }
        items.append(current)
        return items.map { unquote($0.trimmingCharacters(in: .whitespaces)) }.filter { !$0.isEmpty }
    }
}

// MARK: - Merge

/// The jobs of a GitHub run as the run detail lists them: the workflow
/// file's jobs in file order, each with the jobs GitHub returned for it
/// (several for a matrix or a reusable workflow) or, when GitHub has none
/// yet, a placeholder: waiting (it needs other jobs) or queued while the run
/// is live, not run once it's over. Jobs GitHub returned that match nothing
/// in the file follow, in GitHub's order.
enum GitHubWorkflowJobMerger {

    static func merge(listed: [CodePipelineJob], workflow: [GitHubWorkflowJob], run: CodePipelineRun) -> [CodePipelineJob] {
        guard !workflow.isEmpty else { return listed }
        var matched: [String: [CodePipelineJob]] = [:]
        var unmatched: [CodePipelineJob] = []
        for job in listed {
            if let owner = owner(of: job.name, in: workflow) {
                matched[owner.id, default: []].append(job)
            } else {
                unmatched.append(job)
            }
        }
        let names = Dictionary(workflow.map { ($0.id, $0.literalName) }, uniquingKeysWith: { first, _ in first })
        var result: [CodePipelineJob] = []
        for job in workflow {
            if let jobs = matched[job.id] {
                result += jobs
            } else {
                result.append(placeholder(for: job, run: run, needs: job.needs.map { names[$0] ?? $0 }))
            }
        }
        return result + unmatched
    }

    /// The workflow job a listed job belongs to: its exact name first, then
    /// a matrix ("build (ios, 18)") or reusable workflow ("deploy / upload")
    /// run of it, then a name with expressions by its literal start; by
    /// `name:` then by id.
    static func owner(of name: String, in workflow: [GitHubWorkflowJob]) -> GitHubWorkflowJob? {
        if let exact = workflow.first(where: { $0.runName == name || $0.id == name }) { return exact }
        func isRun(of base: String) -> Bool {
            name.hasPrefix("\(base) (") || name.hasPrefix("\(base) / ")
        }
        if let run = workflow.first(where: { isRun(of: $0.runName) || isRun(of: $0.id) }) { return run }
        return workflow.first { job in
            job.runName.contains("${{") && job.literalName != job.id && name.hasPrefix(job.literalName)
        }
    }

    static func placeholder(for job: GitHubWorkflowJob, run: CodePipelineRun, needs: [String]) -> CodePipelineJob {
        let isOver = run.state == .completed
        return CodePipelineJob(
            id: "workflow.\(job.id)",
            runId: run.id,
            name: job.literalName,
            stage: nil,
            state: isOver ? .completed : .queued,
            conclusion: isOver ? .skipped : nil,
            rawStatus: isOver ? "not_run" : "waiting",
            startedAt: nil,
            finishedAt: nil,
            webURL: run.webURL,
            hold: isOver || needs.isEmpty ? nil : .previousStage,
            waitsFor: needs.isEmpty ? nil : needs,
            isPlaceholder: true
        )
    }
}

// MARK: - Cache

/// The parsed jobs of each workflow file read, by host, repository, path and
/// commit (a file at a commit never changes), in memory only, capped. A file
/// that couldn't be parsed (or doesn't exist) is kept as such so it isn't
/// read again.
actor GitHubWorkflowJobsCache {

    static let shared = GitHubWorkflowJobsCache()

    /// The most files kept; the oldest go first.
    static let limit = 32

    enum Entry: Equatable, Sendable {
        case jobs([GitHubWorkflowJob])
        case unavailable
    }

    private var entries: [String: Entry] = [:]
    private var order: [String] = []

    static func key(baseURL: URL, repository: String, path: String, sha: String) -> String {
        "\(baseURL.absoluteString)|\(repository)|\(path)|\(sha)"
    }

    func entry(for key: String) -> Entry? {
        entries[key]
    }

    func store(_ entry: Entry, for key: String) {
        if entries[key] == nil { order.append(key) }
        entries[key] = entry
        while order.count > Self.limit {
            entries[order.removeFirst()] = nil
        }
    }
}
