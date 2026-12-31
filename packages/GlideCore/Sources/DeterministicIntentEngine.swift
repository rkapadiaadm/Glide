import Foundation

/// Recognized deterministic Tier 0 intent requiring zero LLM inference.
public enum DeterministicIntent: Sendable, Equatable {
    case emergencyStop
    case pauseExecution
    case resumeExecution
    case cancelTask
    case undoLastChange
    case switchMode(OperatingMode)
    case openApplication(appName: String)
    case switchApplication(appName: String)
    case openWebsite(url: String)
    case createFolder(path: String)
    case renameFile(sourcePath: String, newName: String)
    case moveFile(sourcePath: String, destinationPath: String)
    case organizeFolder(path: String)
    case searchFiles(query: String, directory: String)
    case calculate(expression: String, result: Double)
    case navigationCommand(command: String)
    case adjustVolume(direction: String, value: Int?)
    case rememberPreference(statement: String)
    case forgetInformation(query: String)
    case createReminder(title: String, dueHint: String?)
    case createCalendarEvent(title: String, timeHint: String?)
    case explainOrGuide(mode: OperatingMode, query: String)
}

public struct IntentMatch: Sendable, Equatable {
    public let intent: DeterministicIntent
    public let confidence: Double
    public let latencyMs: Double
    public let proposedAction: GlideAction?

    public init(intent: DeterministicIntent, confidence: Double, latencyMs: Double, proposedAction: GlideAction?) {
        self.intent = intent
        self.confidence = confidence
        self.latencyMs = latencyMs
        self.proposedAction = proposedAction
    }
}

/// Tier 0 deterministic intent recognition engine designed for sub-20ms recognition
/// with zero LLM calls (Section 6 & 8A).
public struct DeterministicIntentEngine: Sendable {
    private let appAliases: [String: String]

    public init(customAliases: [String: String] = [:]) {
        var defaults: [String: String] = [
            "safari": "Safari",
            "chrome": "Google Chrome",
            "google chrome": "Google Chrome",
            "finder": "Finder",
            "settings": "System Settings",
            "system settings": "System Settings",
            "preferences": "System Settings",
            "calendar": "Calendar",
            "reminders": "Reminders",
            "notes": "Notes",
            "mail": "Mail",
            "textedit": "TextEdit",
            "text edit": "TextEdit",
            "preview": "Preview",
            "shortcuts": "Shortcuts",
            "vscode": "Visual Studio Code",
            "vs code": "Visual Studio Code",
            "code": "Visual Studio Code",
            "excel": "Microsoft Excel",
            "word": "Microsoft Word",
            "powerpoint": "Microsoft PowerPoint",
            "fusion": "Autodesk Fusion",
            "autodesk fusion": "Autodesk Fusion",
            "blender": "Blender",
            "davinci": "DaVinci Resolve",
            "davinci resolve": "DaVinci Resolve",
            "final cut": "Final Cut Pro",
            "obs": "OBS Studio",
            "terminal": "Terminal",
        ]
        for (k, v) in customAliases {
            defaults[k.lowercased()] = v
        }
        self.appAliases = defaults
    }

    public func recognize(_ rawInput: String, trust: ContentTrust = .userDirect) -> IntentMatch? {
        let start = GlideClock.monotonicMs()
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let cleaned = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: ".!?"))
        let lower = cleaned.lowercased()

        func finish(_ intent: DeterministicIntent, confidence: Double = 0.99, action: GlideAction? = nil) -> IntentMatch {
            IntentMatch(
                intent: intent,
                confidence: confidence,
                latencyMs: GlideClock.monotonicMs() - start,
                proposedAction: action
            )
        }

        // 1. Immediate control commands
        if ["stop", "halt", "abort", "emergency stop", "stop everything"].contains(lower) {
            return finish(.emergencyStop)
        }
        if ["pause", "hold on", "wait"].contains(lower) {
            return finish(.pauseExecution)
        }
        if ["resume", "continue", "keep going"].contains(lower) {
            return finish(.resumeExecution)
        }
        if ["cancel", "cancel that", "never mind", "nevermind"].contains(lower) {
            return finish(.cancelTask)
        }
        if ["undo", "undo that", "undo the last change", "rollback"].contains(lower) {
            return finish(.undoLastChange, action: GlideAction(
                type: "journal.undo_last",
                preferredPathways: [.deterministicLocal],
                trust: trust
            ))
        }

        // 2. Mode switching
        if let mode = parseModeSwitch(lower) {
            return finish(.switchMode(mode))
        }

        // 3. Guidance / explanation triggers
        if lower == "guide me instead" || lower.hasPrefix("guide me ") {
            return finish(.explainOrGuide(mode: .guide, query: cleaned))
        }
        if lower == "explain this" || lower.hasPrefix("explain ") {
            return finish(.explainOrGuide(mode: .ask, query: cleaned))
        }

        // 4. Memory commands
        if lower.hasPrefix("remember that ") || lower.hasPrefix("remember ") {
            let prefixLen = lower.hasPrefix("remember that ") ? 14 : 9
            let statement = String(cleaned.dropFirst(prefixLen)).trimmingCharacters(in: .whitespaces)
            if !statement.isEmpty {
                return finish(.rememberPreference(statement: statement), action: GlideAction(
                    type: "memory.remember",
                    parameters: ["statement": statement],
                    preferredPathways: [.deterministicLocal],
                    trust: trust
                ))
            }
        }
        if lower.hasPrefix("forget ") {
            let query = String(cleaned.dropFirst(7)).trimmingCharacters(in: .whitespaces)
            if !query.isEmpty {
                return finish(.forgetInformation(query: query), action: GlideAction(
                    type: "memory.forget",
                    parameters: ["query": query],
                    preferredPathways: [.deterministicLocal],
                    trust: trust
                ))
            }
        }

        // 5. Navigation & system controls
        let navMap: [String: String] = [
            "next tab": "browser.next_tab",
            "previous tab": "browser.previous_tab",
            "prev tab": "browser.previous_tab",
            "close tab": "browser.close_tab",
            "new tab": "browser.new_tab",
            "scroll down": "ui.scroll_down",
            "scroll up": "ui.scroll_up",
            "go back": "ui.go_back",
            "go forward": "ui.go_forward",
            "refresh": "browser.reload",
            "reload": "browser.reload",
        ]
        if let navAction = navMap[lower] {
            return finish(.navigationCommand(command: navAction), action: GlideAction(
                type: navAction,
                preferredPathways: [.deterministicLocal, .semanticAccessibility],
                trust: trust
            ))
        }

        // 6. Volume controls
        if lower == "volume up" || lower == "increase volume" {
            return finish(.adjustVolume(direction: "up", value: nil), action: GlideAction(
                type: "system.volume",
                parameters: ["direction": "up"],
                preferredPathways: [.nativeAPI, .deterministicLocal],
                trust: trust
            ))
        }
        if lower == "volume down" || lower == "decrease volume" {
            return finish(.adjustVolume(direction: "down", value: nil), action: GlideAction(
                type: "system.volume",
                parameters: ["direction": "down"],
                preferredPathways: [.nativeAPI, .deterministicLocal],
                trust: trust
            ))
        }
        if lower == "mute" || lower == "mute volume" {
            return finish(.adjustVolume(direction: "mute", value: 0), action: GlideAction(
                type: "system.volume",
                parameters: ["direction": "mute"],
                preferredPathways: [.nativeAPI, .deterministicLocal],
                trust: trust
            ))
        }
        if lower.hasPrefix("set volume to ") {
            let numStr = lower.dropFirst(14).replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
            if let val = Int(numStr), val >= 0, val <= 100 {
                return finish(.adjustVolume(direction: "set", value: val), action: GlideAction(
                    type: "system.volume",
                    parameters: ["direction": "set", "value": "\(val)"],
                    preferredPathways: [.nativeAPI, .deterministicLocal],
                    trust: trust
                ))
            }
        }

        // 7. Calculator fast-path
        if lower.hasPrefix("calculate ") || lower.hasPrefix("calc ") || lower.hasPrefix("what is ") {
            let expr: String
            if lower.hasPrefix("calculate ") { expr = String(cleaned.dropFirst(10)) }
            else if lower.hasPrefix("calc ") { expr = String(cleaned.dropFirst(5)) }
            else { expr = String(cleaned.dropFirst(8)) }
            if let value = SafeMathEvaluator.evaluate(expr) {
                return finish(.calculate(expression: expr.trimmingCharacters(in: .whitespaces), result: value), action: GlideAction(
                    type: "local.calculate",
                    parameters: ["expression": expr.trimmingCharacters(in: .whitespaces), "result": "\(value)"],
                    preferredPathways: [.deterministicLocal],
                    trust: trust
                ))
            }
        }

        // 8. File & Folder deterministic commands
        if lower.hasPrefix("create folder ") || lower.hasPrefix("create a new folder ") || lower.hasPrefix("make folder ") || lower.hasPrefix("mkdir ") {
            let path = extractAfterPrefix(cleaned, prefixes: ["create a new folder called ", "create a new folder ", "create folder ", "make folder ", "mkdir "])
            if !path.isEmpty {
                return finish(.createFolder(path: path), action: GlideAction(
                    type: "file.create_folder",
                    targetApp: "Finder",
                    targetResource: path,
                    parameters: ["path": path],
                    preferredPathways: [.nativeAPI, .deterministicLocal],
                    trust: trust
                ))
            }
        }

        if lower.hasPrefix("rename ") {
            let body = String(cleaned.dropFirst(7))
            if let range = body.range(of: " to ", options: .caseInsensitive) {
                let src = String(body[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let dst = String(body[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !src.isEmpty && !dst.isEmpty {
                    return finish(.renameFile(sourcePath: src, newName: dst), action: GlideAction(
                        type: "file.rename",
                        targetApp: "Finder",
                        targetResource: src,
                        parameters: ["source": src, "new_name": dst],
                        preferredPathways: [.nativeAPI, .deterministicLocal],
                        trust: trust
                    ))
                }
            }
        }

        if lower.hasPrefix("move ") {
            let body = String(cleaned.dropFirst(5))
            if let range = body.range(of: " to ", options: .caseInsensitive) {
                let src = String(body[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let dst = String(body[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !src.isEmpty && !dst.isEmpty {
                    return finish(.moveFile(sourcePath: src, destinationPath: dst), action: GlideAction(
                        type: "file.move",
                        targetApp: "Finder",
                        targetResource: src,
                        parameters: ["source": src, "destination": dst],
                        preferredPathways: [.nativeAPI, .deterministicLocal],
                        trust: trust
                    ))
                }
            }
        }

        if lower.hasPrefix("organize ") && (lower.contains("by file type") || lower.contains("by type")) {
            let body = String(cleaned.dropFirst(9))
            let target = body
                .replacingOccurrences(of: "by file type", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "by type", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "folder", with: "", options: .caseInsensitive)
                .trimmingCharacters(in: .whitespaces)
            if !target.isEmpty {
                return finish(.organizeFolder(path: target), action: GlideAction(
                    type: "file.organize_by_type",
                    targetApp: "Finder",
                    targetResource: target,
                    parameters: ["path": target],
                    preferredPathways: [.nativeAPI, .deterministicLocal],
                    trust: trust
                ))
            }
        }

        if lower.hasPrefix("search for ") || lower.hasPrefix("find file ") {
            let body = extractAfterPrefix(cleaned, prefixes: ["search for ", "find file "])
            if let inRange = body.range(of: " in ", options: .caseInsensitive) {
                let q = String(body[..<inRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                let dir = String(body[inRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                return finish(.searchFiles(query: q, directory: dir), action: GlideAction(
                    type: "file.search",
                    targetApp: "Finder",
                    targetResource: dir,
                    parameters: ["query": q, "directory": dir],
                    preferredPathways: [.nativeAPI, .deterministicLocal],
                    trust: trust
                ))
            }
        }

        // 9. Reminders & Calendar quick intents
        if lower.hasPrefix("remind me to ") || lower.hasPrefix("create a reminder ") || lower.hasPrefix("create reminder ") {
            let title = extractAfterPrefix(cleaned, prefixes: ["remind me to ", "create a reminder to ", "create a reminder ", "create reminder "])
            if !title.isEmpty {
                return finish(.createReminder(title: title, dueHint: nil), action: GlideAction(
                    type: "reminders.create",
                    targetApp: "Reminders",
                    parameters: ["title": title],
                    preferredPathways: [.nativeAPI, .applicationScripting],
                    trust: trust
                ))
            }
        }

        if lower.hasPrefix("create calendar event ") || lower.hasPrefix("schedule meeting ") {
            let title = extractAfterPrefix(cleaned, prefixes: ["create calendar event ", "schedule meeting "])
            if !title.isEmpty {
                return finish(.createCalendarEvent(title: title, timeHint: nil), action: GlideAction(
                    type: "calendar.create_event",
                    targetApp: "Calendar",
                    parameters: ["title": title],
                    preferredPathways: [.nativeAPI, .applicationScripting],
                    trust: trust
                ))
            }
        }

        // 10. Open website or application
        if lower.hasPrefix("open ") || lower.hasPrefix("launch ") || lower.hasPrefix("go to ") || lower.hasPrefix("switch to ") {
            let isSwitch = lower.hasPrefix("switch to ")
            let target = extractAfterPrefix(cleaned, prefixes: ["open ", "launch ", "go to ", "switch to "])
            let targetLower = target.lowercased()

            // Check website URL or domain first
            if targetLower.hasPrefix("http://") || targetLower.hasPrefix("https://") ||
               (!targetLower.contains(" ") && targetLower.contains(".") && appAliases[targetLower] == nil) {
                let normalizedURL = (targetLower.hasPrefix("http://") || targetLower.hasPrefix("https://"))
                    ? target
                    : "https://\(target)"
                return finish(.openWebsite(url: normalizedURL), action: GlideAction(
                    type: "browser.open_url",
                    targetApp: "Safari",
                    targetResource: normalizedURL,
                    parameters: ["url": normalizedURL],
                    preferredPathways: [.nativeAPI, .deterministicLocal, .browserDOM],
                    trust: trust
                ))
            }

            if let canonicalApp = appAliases[targetLower] {
                let intent: DeterministicIntent = isSwitch ? .switchApplication(appName: canonicalApp) : .openApplication(appName: canonicalApp)
                return finish(intent, action: GlideAction(
                    type: isSwitch ? "app.switch" : "app.open",
                    targetApp: canonicalApp,
                    parameters: ["app_name": canonicalApp],
                    preferredPathways: [.nativeAPI, .deterministicLocal],
                    trust: trust
                ))
            }
        }

        return nil
    }

    private func parseModeSwitch(_ lower: String) -> OperatingMode? {
        let patterns: [(String, OperatingMode)] = [
            ("ask mode", .ask),
            ("guide mode", .guide),
            ("act mode", .act),
            ("autopilot mode", .autopilot),
            ("teach mode", .teach),
            ("teach glide", .teach),
            ("private mode", .privateSession),
            ("private session", .privateSession),
            ("turbo mode", .turbo),
            ("battery saver", .batterySaver),
        ]
        for (needle, mode) in patterns {
            if lower == needle || lower == "switch to \(needle)" || lower == "enable \(needle)" || lower == "start \(needle)" {
                return mode
            }
        }
        return nil
    }

    private func extractAfterPrefix(_ text: String, prefixes: [String]) -> String {
        let lower = text.lowercased()
        for prefix in prefixes {
            if lower.hasPrefix(prefix) {
                return String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return text
    }
}

/// Safe recursive-descent arithmetic evaluator supporting +, -, *, /, %, ^, and parentheses.
/// Zero shell execution and zero code injection risk.
public enum SafeMathEvaluator {
    public static func evaluate(_ input: String) -> Double? {
        let tokens = tokenize(input)
        guard !tokens.isEmpty else { return nil }
        var parser = Parser(tokens: tokens)
        guard let result = parser.parseExpression(), parser.isAtEnd, result.isFinite else {
            return nil
        }
        return result
    }

    private enum Token {
        case number(Double)
        case op(Character)
        case lparen
        case rparen
    }

    private static func tokenize(_ input: String) -> [Token] {
        var tokens: [Token] = []
        let chars = Array(input)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c.isWhitespace {
                i += 1
            } else if c.isNumber || c == "." {
                var numStr = ""
                while i < chars.count && (chars[i].isNumber || chars[i] == ".") {
                    numStr.append(chars[i])
                    i += 1
                }
                guard let val = Double(numStr) else { return [] }
                tokens.append(.number(val))
            } else if "+-*/%^".contains(c) {
                tokens.append(.op(c))
                i += 1
            } else if c == "(" {
                tokens.append(.lparen)
                i += 1
            } else if c == ")" {
                tokens.append(.rparen)
                i += 1
            } else {
                return []
            }
        }
        return tokens
    }

    private struct Parser {
        let tokens: [Token]
        var index: Int = 0

        var isAtEnd: Bool { index >= tokens.count }

        mutating func parseExpression() -> Double? {
            guard var left = parseTerm() else { return nil }
            while index < tokens.count {
                if case let .op(c) = tokens[index], c == "+" || c == "-" {
                    index += 1
                    guard let right = parseTerm() else { return nil }
                    left = (c == "+") ? (left + right) : (left - right)
                } else {
                    break
                }
            }
            return left
        }

        mutating func parseTerm() -> Double? {
            guard var left = parsePower() else { return nil }
            while index < tokens.count {
                if case let .op(c) = tokens[index], c == "*" || c == "/" || c == "%" {
                    index += 1
                    guard let right = parsePower() else { return nil }
                    if c == "*" { left *= right }
                    else if c == "/" {
                        guard right != 0 else { return nil }
                        left /= right
                    } else {
                        guard right != 0 else { return nil }
                        left = left.truncatingRemainder(dividingBy: right)
                    }
                } else {
                    break
                }
            }
            return left
        }

        mutating func parsePower() -> Double? {
            guard var base = parseUnary() else { return nil }
            if index < tokens.count, case let .op(c) = tokens[index], c == "^" {
                index += 1
                guard let exp = parsePower() else { return nil }
                base = pow(base, exp)
            }
            return base
        }

        mutating func parseUnary() -> Double? {
            if index < tokens.count, case let .op(c) = tokens[index], c == "-" || c == "+" {
                index += 1
                guard let val = parseUnary() else { return nil }
                return c == "-" ? -val : val
            }
            return parsePrimary()
        }

        mutating func parsePrimary() -> Double? {
            guard index < tokens.count else { return nil }
            switch tokens[index] {
            case let .number(n):
                index += 1
                return n
            case .lparen:
                index += 1
                guard let inner = parseExpression(), index < tokens.count, case .rparen = tokens[index] else {
                    return nil
                }
                index += 1
                return inner
            default:
                return nil
            }
        }
    }
}
