//
//  LogStream.swift
//  cosmokit CLI
//
//  Live, agent-readable iOS Simulator log stream. Normalizes `simctl log
//  stream --style ndjson` and `simctl launch --console-pty` output into
//  NDJSON entries persisted per simulator so agents can tail a foreground
//  stream or poll with a sequence cursor.
//

import Foundation
import Darwin

public struct LogEntry: Codable, Equatable {
    public let category: String
    public let level: String
    public let message: String
    public let pid: Int
    public let process: String
    public let seq: Int
    public let source: String
    public let subsystem: String
    public let ts: String

    public init(category: String, level: String, message: String, pid: Int, process: String, seq: Int, source: String, subsystem: String, ts: String) {
        self.category = category
        self.level = level
        self.message = message
        self.pid = pid
        self.process = process
        self.seq = seq
        self.source = source
        self.subsystem = subsystem
        self.ts = ts
    }
}

public struct LogStreamOptions: Equatable {
    public var bundle: String?
    public var predicate: String?
    public var level: String
    public var launch: Bool
    public var device: String?
    public var foreground: Bool
    public var after: Int?
    public var max: Int
    public var grep: String?
    public var wait: Double

    public init(bundle: String? = nil,
                predicate: String? = nil,
                level: String = "default",
                launch: Bool = false,
                device: String? = nil,
                foreground: Bool = false,
                after: Int? = nil,
                max: Int = 200,
                grep: String? = nil,
                wait: Double = 0) {
        self.bundle = bundle
        self.predicate = predicate
        self.level = level
        self.launch = launch
        self.device = device
        self.foreground = foreground
        self.after = after
        self.max = max
        self.grep = grep
        self.wait = wait
    }
}

public struct LogStreamState: Codable {
    public let pid: Int
    public let path: String
    public let predicate: String?
    public let bundle: String?
    public let startedAt: String

    public init(pid: Int, path: String, predicate: String?, bundle: String?, startedAt: String) {
        self.pid = pid
        self.path = path
        self.predicate = predicate
        self.bundle = bundle
        self.startedAt = startedAt
    }
}

public enum LogStream {
    public static let streamLevels = ["default", "info", "debug"]
    public static let readLevels = ["debug", "info", "default", "error", "fault"]

    public static func streamArguments(udid: String, predicate: String?, level: String) -> [String] {
        var args = ["spawn", udid, "log", "stream", "--style", "ndjson", "--level", level]
        if let predicate, !predicate.isEmpty {
            args += ["--predicate", predicate]
        }
        return args
    }

    public static func predicate(bundle: String?, executable: String?, explicit: String?) -> String? {
        if let explicit, !explicit.isEmpty { return explicit }
        guard let bundle, !bundle.isEmpty else { return nil }
        if let executable, !executable.isEmpty {
            return "process == \"\(executable)\" OR subsystem == \"\(bundle)\""
        }
        return "subsystem == \"\(bundle)\""
    }

    public static func normalize(ndjsonLine: String, seq: Int) -> LogEntry? {
        let trimmed = ndjsonLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let ts = (object["timestamp"] as? String) ?? ""
        let rawLevel = (object["messageType"] as? String) ?? "Default"
        let message = (object["eventMessage"] as? String) ?? (object["formatString"] as? String) ?? ""
        let pid = (object["processID"] as? NSNumber)?.intValue ?? 0
        let imagePath = (object["processImagePath"] as? String) ?? ""
        let process = imagePath.isEmpty ? "" : (imagePath as NSString).lastPathComponent
        let subsystem = (object["subsystem"] as? String) ?? ""
        let category = (object["category"] as? String) ?? ""
        return LogEntry(
            category: category,
            level: normalizeLevel(rawLevel),
            message: message,
            pid: pid,
            process: process,
            seq: seq,
            source: "oslog",
            subsystem: subsystem,
            ts: ts
        )
    }

    public static func stdoutEntry(line: String, seq: Int, process: String, pid: Int, timestamp: Date = Date()) -> LogEntry {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let name = process.isEmpty ? "stdout" : (process as NSString).lastPathComponent
        return LogEntry(
            category: "",
            level: "default",
            message: line,
            pid: pid,
            process: name,
            seq: seq,
            source: "stdout",
            subsystem: "",
            ts: formatter.string(from: timestamp)
        )
    }

    public static func humanLine(_ entry: LogEntry) -> String {
        "\(timeString(entry.ts)) \(entry.level) [\(entry.category)] \(entry.message)"
    }

    public static func levelRank(_ level: String) -> Int {
        switch level.lowercased() {
        case "debug": return 0
        case "info": return 1
        case "default": return 2
        case "error": return 3
        case "fault": return 4
        default: return 2
        }
    }

    private static func normalizeLevel(_ raw: String) -> String {
        switch raw.lowercased() {
        case "debug": return "debug"
        case "info": return "info"
        case "error": return "error"
        case "fault": return "fault"
        default: return "default"
        }
    }

    private static func timeString(_ ts: String) -> String {
        let trimmed = ts.trimmingCharacters(in: .whitespacesAndNewlines)
        let token: String
        if let space = trimmed.firstIndex(of: " ") {
            token = String(trimmed[trimmed.index(after: space)...])
        } else if let marker = trimmed.firstIndex(of: "T") {
            token = String(trimmed[trimmed.index(after: marker)...])
        } else {
            token = trimmed
        }
        let clock = String(token.prefix(8))
        guard clock.count == 8, clock.contains(":") else {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "HH:mm:ss.SSS"
            return formatter.string(from: Date())
        }
        let afterClock = token.dropFirst(8)
        var millis = "000"
        if afterClock.hasPrefix(".") {
            let digits = afterClock.dropFirst().prefix(3)
            millis = String(digits) + String(repeating: "0", count: max(0, 3 - digits.count))
        }
        return "\(clock).\(millis)"
    }

    // MARK: State file helpers

    public static func stateFile(udid: String, directory: URL) -> URL {
        directory.appendingPathComponent("logs-\(udid).json")
    }

    public static func readState(udid: String, directory: URL) -> LogStreamState? {
        let file = stateFile(udid: udid, directory: directory)
        guard let data = try? Data(contentsOf: file),
              let state = try? JSONDecoder().decode(LogStreamState.self, from: data) else { return nil }
        return state
    }

    public static func isAlive(pid: Int) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid_t(pid), 0) == 0
    }

    public static func status(udid: String, directory: URL = LogStore.defaultDirectory) -> LogStreamStatusPayload {
        let file = stateFile(udid: udid, directory: directory)
        guard let state = readState(udid: udid, directory: directory) else {
            return LogStreamStatusPayload(running: false, pid: nil, path: nil, udid: udid, predicate: nil, bundle: nil)
        }
        guard isAlive(pid: state.pid) else {
            try? FileManager.default.removeItem(at: file)
            return LogStreamStatusPayload(running: false, pid: nil, path: nil, udid: udid, predicate: nil, bundle: nil)
        }
        let path = state.path.isEmpty ? LogStore(directory: directory, udid: udid).currentURL.path : state.path
        return LogStreamStatusPayload(running: true, pid: state.pid, path: path, udid: udid, predicate: state.predicate, bundle: state.bundle)
    }

    public static func stop(udid: String, directory: URL = LogStore.defaultDirectory) -> LogStreamStatusPayload {
        let file = stateFile(udid: udid, directory: directory)
        let stopped = LogStreamStatusPayload(running: false, pid: nil, path: nil, udid: udid, predicate: nil, bundle: nil)
        guard let state = readState(udid: udid, directory: directory) else { return stopped }
        if isAlive(pid: state.pid) {
            kill(pid_t(state.pid), SIGTERM)
            let deadline = Date().addingTimeInterval(2.0)
            while isAlive(pid: state.pid) && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if isAlive(pid: state.pid) {
                kill(pid_t(state.pid), SIGKILL)
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
        try? FileManager.default.removeItem(at: file)
        return stopped
    }
}

public final class LogStore {
    public let directory: URL
    public let udid: String
    public let byteCap: Int
    private let lock = NSLock()

    public init(directory: URL, udid: String, byteCap: Int = 5 * 1024 * 1024) {
        self.directory = directory
        self.udid = udid
        self.byteCap = byteCap
    }

    public static var defaultDirectory: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/cosmokit")
    }

    public var currentURL: URL { directory.appendingPathComponent("logs-\(udid).ndjson") }
    public var rotatedURL: URL { directory.appendingPathComponent("logs-\(udid).ndjson.1") }
    public var stateURL: URL { directory.appendingPathComponent("logs-\(udid).json") }
    public var daemonLogURL: URL { directory.appendingPathComponent("logs-\(udid).daemon.log") }

    public func append(_ entry: LogEntry) {
        lock.lock()
        defer { lock.unlock() }
        guard let data = encodeLine(entry) else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let current = currentURL
        let existingSize = ((try? fm.attributesOfItem(atPath: current.path))?[.size] as? NSNumber)?.intValue ?? 0
        if existingSize > 0 && existingSize + data.count > byteCap {
            try? fm.removeItem(at: rotatedURL)
            try? fm.moveItem(at: current, to: rotatedURL)
        }
        if !fm.fileExists(atPath: current.path) {
            fm.createFile(atPath: current.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: current) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }

    public func read(after: Int? = nil, max: Int = 200, grep: String? = nil, minLevel: String? = nil) -> LogReadPayload {
        lock.lock()
        let all = loadEntriesLocked()
        lock.unlock()

        let state = LogStream.readState(udid: udid, directory: directory)
        let running = state.map { LogStream.isAlive(pid: $0.pid) } ?? false

        let earliest = all.first?.seq
        let lastOnDisk = all.last?.seq ?? 0
        var dropped = 0
        if let after, let earliest, earliest > after + 1 {
            dropped = earliest - after - 1
        }

        var entries = all.filter { entry in
            if let after, entry.seq <= after { return false }
            if let minLevel, LogStream.levelRank(entry.level) < LogStream.levelRank(minLevel) { return false }
            if let grep, !grep.isEmpty, !entry.message.localizedCaseInsensitiveContains(grep) { return false }
            return true
        }
        if max <= 0 {
            entries = []
        } else if entries.count > max {
            entries = Array(entries.suffix(max))
        }

        let nextSeq = Swift.max(lastOnDisk, after ?? 0) + 1
        return LogReadPayload(entries: entries, nextSeq: nextSeq, dropped: dropped, running: running, path: currentURL.path)
    }

    public func lastSeq() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return loadEntriesLocked().last?.seq ?? 0
    }

    private func loadEntriesLocked() -> [LogEntry] {
        var entries: [LogEntry] = []
        let decoder = JSONDecoder()
        for url in [rotatedURL, currentURL] {
            guard let data = try? Data(contentsOf: url) else { continue }
            for rawLine in data.split(separator: 0x0A) {
                let lineData = Data(rawLine)
                if let entry = try? decoder.decode(LogEntry.self, from: lineData) {
                    entries.append(entry)
                }
            }
        }
        return entries.sorted { $0.seq < $1.seq }
    }

    private func encodeLine(_ entry: LogEntry) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard var data = try? encoder.encode(entry) else { return nil }
        data.append(0x0A)
        return data
    }
}

public final class LogStreamRunner {
    public let device: Device
    public let predicate: String?
    public let bundle: String?
    public let executable: String?
    public let level: String
    public let launch: Bool
    public let store: LogStore
    public let onEntry: ((LogEntry) -> Void)?

    private let queue = DispatchQueue(label: "com.cosmokit.logstream.runner")
    private var logProcess: Process?
    private var launchProcess: Process?
    private var logBuffer = Data()
    private var launchBuffer = Data()
    private var nextSeq = 1
    private var stateWritten = false
    private var stopped = false
    private var sigintSource: DispatchSourceSignal?
    private var sigtermSource: DispatchSourceSignal?

    private enum InputSource {
        case oslog
        case stdout
    }

    public init(device: Device,
                predicate: String?,
                bundle: String?,
                executable: String?,
                level: String = "default",
                launch: Bool = false,
                store: LogStore,
                onEntry: ((LogEntry) -> Void)? = nil) {
        self.device = device
        self.predicate = predicate
        self.bundle = bundle
        self.executable = executable
        self.level = level
        self.launch = launch
        self.store = store
        self.onEntry = onEntry
    }

    public func start() throws {
        nextSeq = store.lastSeq() + 1
        try? FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        writeState()
        installSignalHandlers()
        try startLogProcess()
        if launch, let bundle {
            try startLaunchProcess(bundle: bundle)
        }
    }

    public func run() throws {
        try start()
        RunLoop.current.run()
    }

    public func stop() {
        queue.sync {
            stopLocked()
        }
    }

    private func writeState() {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let state = LogStreamState(
            pid: Int(getpid()),
            path: store.currentURL.path,
            predicate: predicate,
            bundle: bundle,
            startedAt: formatter.string(from: Date())
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(state) {
            try? data.write(to: store.stateURL, options: .atomic)
            stateWritten = true
        }
    }

    private func installSignalHandlers() {
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)

        let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        sigint.setEventHandler { [weak self] in
            self?.stop()
            exit(0)
        }
        sigint.resume()
        sigintSource = sigint

        let sigterm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        sigterm.setEventHandler { [weak self] in
            self?.stop()
            exit(0)
        }
        sigterm.resume()
        sigtermSource = sigterm
    }

    private func startLogProcess() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["simctl"] + LogStream.streamArguments(udid: device.udid, predicate: predicate, level: level)
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        attach(stdout.fileHandleForReading, source: .oslog)
        attach(stderr.fileHandleForReading, source: .oslog)
        do {
            try process.run()
        } catch {
            throw SimctlError(kind: .launchFailed, message: "could not start log stream: \(error.localizedDescription)")
        }
        logProcess = process
    }

    private func startLaunchProcess(bundle: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["simctl", "launch", "--console-pty", "--terminate-running-process", device.udid, bundle]
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        attach(stdout.fileHandleForReading, source: .stdout)
        attach(stderr.fileHandleForReading, source: .stdout)
        do {
            try process.run()
        } catch {
            throw SimctlError(kind: .launchFailed, message: "could not launch \(bundle): \(error.localizedDescription)")
        }
        launchProcess = process
    }

    private func attach(_ handle: FileHandle, source: InputSource) {
        handle.readabilityHandler = { [weak self] readable in
            let data = readable.availableData
            guard !data.isEmpty else {
                readable.readabilityHandler = nil
                return
            }
            self?.queue.async { [weak self] in
                self?.ingest(data, source: source)
            }
        }
    }

    private func ingest(_ data: Data, source: InputSource) {
        guard !stopped else { return }
        switch source {
        case .oslog:
            var buffer = logBuffer
            buffer.append(data)
            while let index = buffer.firstIndex(of: 0x0A) {
                let line = String(decoding: buffer[buffer.startIndex..<index], as: UTF8.self)
                    .trimmingCharacters(in: .newlines)
                buffer = Data(buffer[buffer.index(after: index)...])
                guard !line.isEmpty else { continue }
                guard let entry = LogStream.normalize(ndjsonLine: line, seq: nextSeq) else { continue }
                emit(entry)
            }
            logBuffer = buffer
        case .stdout:
            var buffer = launchBuffer
            buffer.append(data)
            while let index = buffer.firstIndex(of: 0x0A) {
                let line = String(decoding: buffer[buffer.startIndex..<index], as: UTF8.self)
                    .trimmingCharacters(in: .newlines)
                buffer = Data(buffer[buffer.index(after: index)...])
                guard !line.isEmpty else { continue }
                let pid = Int(launchProcess?.processIdentifier ?? 0)
                let name = executable ?? bundle ?? "stdout"
                let entry = LogStream.stdoutEntry(line: line, seq: nextSeq, process: name, pid: pid)
                emit(entry)
            }
            launchBuffer = buffer
        }
    }

    private func emit(_ entry: LogEntry) {
        nextSeq += 1
        store.append(entry)
        onEntry?(entry)
    }

    private func stopLocked() {
        guard !stopped else { return }
        stopped = true
        let processes = [logProcess, launchProcess].compactMap { $0 }
        for process in processes where process.isRunning {
            process.terminate()
        }
        let deadline = Date().addingTimeInterval(1.0)
        while processes.contains(where: { $0.isRunning }) && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        for process in processes where process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
        logProcess = nil
        launchProcess = nil
        if stateWritten {
            try? FileManager.default.removeItem(at: store.stateURL)
            stateWritten = false
        }
    }
}
