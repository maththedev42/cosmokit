//
//  QAScenario.swift
//  cosmokit CLI
//
//  Markdown release-test scenarios: a human-readable checklist that the QA
//  runner executes step by step. Format:
//
//      # Title
//
//      - app: com.example.app
//      - device: iPhone 17 Pro
//
//      1. First action
//         - Expect: what the screen should show
//      2. Second action
//
//  `- key: value` bullets before the first step become metadata; numbered
//  list items are steps; nested `- Expect:` bullets are expectations.
//

import Foundation

public struct QAStep: Codable, Equatable {
    public let id: Int
    public let action: String
    public let expectations: [String]

    public init(id: Int, action: String, expectations: [String] = []) {
        self.id = id
        self.action = action
        self.expectations = expectations
    }
}

public struct QAScenario: Codable, Equatable {
    public let title: String
    public let metadata: [String: String]
    public let steps: [QAStep]

    public init(title: String, metadata: [String: String] = [:], steps: [QAStep]) {
        self.title = title
        self.metadata = metadata
        self.steps = steps
    }

    public func step(withID id: Int) -> QAStep? {
        steps.first { $0.id == id }
    }

    public static func parse(_ markdown: String) throws -> QAScenario {
        var title: String?
        var metadata: [String: String] = [:]
        var steps: [QAStep] = []
        var currentAction: String?
        var currentExpectations: [String] = []

        func flushStep() {
            guard let action = currentAction else { return }
            steps.append(QAStep(id: steps.count + 1, action: action, expectations: currentExpectations))
            currentAction = nil
            currentExpectations = []
        }

        for rawLine in markdown.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            if line.hasPrefix("# ") {
                if currentAction == nil && steps.isEmpty && title == nil {
                    title = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
                }
                continue
            }

            if line.hasPrefix("##") { continue }

            if let action = numberedStepText(in: line) {
                flushStep()
                currentAction = action
                continue
            }

            if line.hasPrefix("-") {
                let rest = line.dropFirst().trimmingCharacters(in: .whitespaces)
                if currentAction != nil {
                    if rest.lowercased().hasPrefix("expect:") {
                        let text = rest.dropFirst("expect:".count).trimmingCharacters(in: .whitespaces)
                        if !text.isEmpty { currentExpectations.append(text) }
                    }
                } else if steps.isEmpty {
                    if let colon = rest.firstIndex(of: ":") {
                        let key = rest[rest.startIndex..<colon].trimmingCharacters(in: .whitespaces)
                        let value = rest[rest.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                        if !key.isEmpty { metadata[key] = value }
                    }
                }
            }
        }
        flushStep()

        guard let title, !title.isEmpty else {
            throw CLIError(commandError: CommandError(
                code: .usage,
                message: "QA scenario is missing a `# Title` heading"
            ))
        }
        guard !steps.isEmpty else {
            throw CLIError(commandError: CommandError(
                code: .usage,
                message: "QA scenario has no numbered steps"
            ))
        }
        return QAScenario(title: title, metadata: metadata, steps: steps)
    }

    /// Returns the text of a Markdown numbered list item (`1. action`), or
    /// nil when the line is not a numbered item.
    private static func numberedStepText(in line: String) -> String? {
        guard let dot = line.firstIndex(of: ".") else { return nil }
        let number = line[line.startIndex..<dot]
        guard !number.isEmpty, number.allSatisfy({ $0.isNumber }) else { return nil }
        let rest = line[line.index(after: dot)...]
        guard let first = rest.first, first == " " || first == "\t" else { return nil }
        let text = rest.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }
}
