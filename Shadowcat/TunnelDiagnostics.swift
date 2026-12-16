import Combine
import CoreTransferable
import Foundation
import Libbox
#if os(iOS)
import UIKit
#endif
import UniformTypeIdentifiers

struct CoreLogExport: Transferable, Sendable {
    private static let tempPrefix = "Shadowcat-Logs-"

    let makePayload: @Sendable () -> Data

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .plainText) { item in
            let tempDirectory = FileManager.default.temporaryDirectory
            prunePreviousExports(in: tempDirectory)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let name = "\(tempPrefix)\(formatter.string(from: Date())).txt"
            let url = tempDirectory.appendingPathComponent(name)
            try item.makePayload().write(to: url, options: .atomic)
            return SentTransferredFile(url, allowAccessingOriginalFile: false)
        }
    }

    private static func prunePreviousExports(in directory: URL) {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsSubdirectoryDescendants]
        ) else { return }
        for url in urls where url.lastPathComponent.hasPrefix(tempPrefix) && url.pathExtension == "txt" {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

final class CoreLogBuffer: @unchecked Sendable {
    static let maxLines = 1000
    static let maxBytes = 512 * 1024
    static let maxLineBytes = 2048

    private struct Entry {
        let message: String
        let byteCount: Int
    }

    private let lock = NSLock()
    private let capacity: Int
    private let byteLimit: Int
    private let lineByteLimit: Int
    private var storage: [Entry?]
    private var head = 0
    private var count = 0
    private var totalBytes = 0
    private var revision: UInt64 = 0
    private var activeGeneration: UUID?
    private var cachedExport: (revision: UInt64, text: String)?

    init(
        capacity: Int = CoreLogBuffer.maxLines,
        byteLimit: Int = CoreLogBuffer.maxBytes,
        lineByteLimit: Int = CoreLogBuffer.maxLineBytes
    ) {
        self.capacity = max(1, capacity)
        self.byteLimit = max(1024, byteLimit)
        self.lineByteLimit = max(128, lineByteLimit)
        self.storage = Array(repeating: nil, count: self.capacity)
    }

    var isEmpty: Bool {
        lock.withLock { count == 0 }
    }

    var lineCount: Int {
        lock.withLock { count }
    }

    /// Appends raw log lines off the main actor. Returns true only when transitioning from empty to non-empty.
    @discardableResult
    func appendRawBatch(_ rawLines: [String], generation: UUID? = nil) -> Bool {
        guard !rawLines.isEmpty else { return false }
        let slice = rawLines.count > capacity ? Array(rawLines.suffix(capacity)) : rawLines
        var prepared: [Entry] = []
        prepared.reserveCapacity(slice.count)
        for raw in slice {
            let cleaned = normalizeLine(raw)
            guard !cleaned.isEmpty else { continue }
            prepared.append(Entry(message: cleaned, byteCount: cleaned.utf8.count))
        }
        guard !prepared.isEmpty else { return false }

        return lock.withLock {
            if let generation, activeGeneration != generation {
                return false
            }
            let wasEmpty = count == 0
            for entry in prepared {
                if count == capacity {
                    evictOldestLocked()
                }
                let tail = (head + count) % capacity
                storage[tail] = entry
                count += 1
                totalBytes += entry.byteCount
                while totalBytes > byteLimit && count > 1 {
                    evictOldestLocked()
                }
            }
            revision &+= 1
            cachedExport = nil
            return wasEmpty && count > 0
        }
    }

    /// Starts a new capture generation, clearing prior entries and releasing their string storage.
    func reset(for generation: UUID) {
        lock.withLock {
            activeGeneration = generation
            clearLocked()
        }
    }

    /// Stops accepting callbacks from the ending session while keeping buffered lines for post-disconnect export.
    func deactivate() {
        lock.withLock {
            activeGeneration = nil
            cachedExport = nil
        }
    }

    /// Clears all buffered entries and releases string storage. Returns true if the buffer was non-empty.
    @discardableResult
    func clear(generation: UUID? = nil) -> Bool {
        lock.withLock {
            if let generation, activeGeneration != generation {
                return false
            }
            return clearLocked()
        }
    }

    @discardableResult
    private func clearLocked() -> Bool {
        let wasNonEmpty = count > 0
        for offset in 0..<count {
            storage[(head + offset) % capacity] = nil
        }
        head = 0
        count = 0
        totalBytes = 0
        revision &+= 1
        cachedExport = nil
        return wasNonEmpty
    }

    /// Releases only the cached export string while preserving the ring buffer entries.
    func releaseExportCache() {
        lock.withLock {
            cachedExport = nil
        }
    }

    /// Returns buffered log lines in chronological order, using a revision-keyed cache.
    func exportText() -> String {
        lock.withLock {
            if let cached = cachedExport, cached.revision == revision {
                return cached.text
            }
            guard count > 0 else { return "" }
            var output = String()
            output.reserveCapacity(totalBytes + count)
            for offset in 0..<count {
                guard let entry = storage[(head + offset) % capacity] else { continue }
                if offset > 0 { output.append("\n") }
                output.append(entry.message)
            }
            cachedExport = (revision, output)
            return output
        }
    }

    private func evictOldestLocked() {
        guard count > 0 else { return }
        if let oldest = storage[head] {
            totalBytes = max(0, totalBytes - oldest.byteCount)
            storage[head] = nil
        }
        head = (head + 1) % capacity
        count -= 1
    }

    private func normalizeLine(_ raw: String) -> String {
        var line = ProxyDomain.stripANSI(raw)
        while let last = line.last, last == "\n" || last == "\r" {
            line.removeLast()
        }
        guard line.utf8.count > lineByteLimit else { return line }
        var bytes = 0
        var end = line.startIndex
        for index in line.indices {
            let next = line.index(after: index)
            let charBytes = line[index..<next].utf8.count
            if bytes + charBytes > lineByteLimit { break }
            bytes += charBytes
            end = next
        }
        return String(line[..<end]) + "…"
    }
}

@MainActor
final class TunnelDiagnostics: ObservableObject {
    struct Route: Identifiable, Equatable, Sendable {
        let id: String
        let target: String
        let domain: ProxyDomain?
        let network: String
        let protocolName: String
        let outbound: String
        let rule: String

        var isDirect: Bool { outbound == "direct" }

        var outboundLabel: String {
            switch outbound {
            case "direct": String(localized: "直连")
            case "proxy": String(localized: "代理")
            default: outbound.hasPrefix("node-") ? String(localized: "代理节点") : outbound
            }
        }
    }

    struct Delay: Sendable {
        let timestamp: Int64
        let milliseconds: Int32
    }

    enum Update: Sendable {
        case traffic(Int64, Int64)
        case outbounds([String: Delay])
        case selected(String)
        case hasLogs(Bool)
        case routes([Route])
    }

    private enum Probe {
        case running(UUID, Int64)
        case result(Int32)
        case unavailable
    }

    @Published private(set) var upload = "—"
    @Published private(set) var download = "—"
    @Published private(set) var selectedTag: String?
    @Published private(set) var hasLogs = false
    @Published private(set) var routes: [Route] = []
    @Published private var probes: [String: Probe] = [:]

    private let logBuffer = CoreLogBuffer()
    private let worker: DiagnosticsWorker
    private var generation: UUID?
    #if os(iOS)
    private var memoryWarningObserver: NSObjectProtocol?
    #endif

    init() {
        self.worker = DiagnosticsWorker(logBuffer: logBuffer)
        #if os(iOS)
        let buffer = logBuffer
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { _ in
            buffer.releaseExportCache()
        }
        #endif
    }

    deinit {
        #if os(iOS)
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
        #endif
    }

    func setConnected(_ connected: Bool) {
        guard (generation != nil) != connected else { return }
        if !connected {
            generation = nil
            worker.disconnect()
            logBuffer.deactivate()
            selectedTag = nil
            probes = [:]
            upload = "—"
            download = "—"
            return
        }
        guard let directory = try? TunnelConfiguration.directory() else { return }
        let id = UUID()
        generation = id
        logBuffer.reset(for: id)
        if hasLogs { hasLogs = false }
        routes = []
        worker.connect(directory, generation: id) { [weak self] update in
            DispatchQueue.main.async {
                guard let self, self.generation == id else { return }
                self.apply(update)
            }
        }
    }

    func makeLogExport(
        startupFailure: TunnelConfiguration.StartupFailure?,
        tunnelError: String?
    ) -> CoreLogExport {
        let buffer = logBuffer
        return CoreLogExport {
            var sections: [String] = []
            if let startupFailure {
                let iso = ISO8601DateFormatter()
                sections.append("""
                [Startup Failure]
                Time: \(iso.string(from: startupFailure.timestamp))
                Stage: \(startupFailure.stage)
                Error: \(startupFailure.message)
                """)
            } else if let tunnelError, !tunnelError.isEmpty {
                sections.append("""
                [Tunnel Error]
                Error: \(TunnelConfiguration.sanitizeErrorText(tunnelError))
                """)
            }
            let coreLogs = buffer.exportText()
            if !coreLogs.isEmpty {
                sections.append(coreLogs)
            }
            let combined = sections.joined(separator: "\n\n")
            return Data(combined.utf8)
        }
    }

    func select(_ tag: String) { worker.select(tag) }

    func testAll(_ tags: [String]) {
        startProbe(tags)
    }

    func test(_ tag: String) {
        startProbe([tag])
    }

    func hasProbe(_ tag: String) -> Bool { probes[tag] != nil }

    func isTesting(_ tag: String) -> Bool {
        if case .running = probes[tag] { return true }
        return false
    }

    func isTestingAny(_ tags: [String]) -> Bool {
        tags.contains(where: isTesting)
    }

    func probeStatus(_ tag: String) -> String {
        switch probes[tag] {
        case .running: String(localized: "测试中…")
        case .result(let milliseconds): "\(milliseconds) ms"
        case .unavailable: String(localized: "本次测试未取得响应")
        case nil: String(localized: "未测试")
        }
    }

    private func startProbe(_ tags: [String]) {
        guard generation != nil else { return }
        let id = UUID()
        let started = Int64(Date().timeIntervalSince1970)
        tags.forEach { probes[$0] = .running(id, started) }
        worker.test()
        Task {
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            for tag in tags {
                if case .running(let active, _) = probes[tag], active == id {
                    probes[tag] = .unavailable
                }
            }
        }
    }

    private func apply(_ update: Update) {
        switch update {
        case .traffic(let up, let down):
            let formattedUp = ByteCountFormatter.string(fromByteCount: up, countStyle: .binary)
            let formattedDown = ByteCountFormatter.string(fromByteCount: down, countStyle: .binary)
            if upload != formattedUp { upload = formattedUp }
            if download != formattedDown { download = formattedDown }
        case .selected(let tag):
            if selectedTag != tag { selectedTag = tag }
        case .outbounds(let outbounds):
            for (tag, delay) in outbounds where delay.milliseconds > 0 {
                if case .running(_, let started) = probes[tag],
                   delay.timestamp >= started {
                    probes[tag] = .result(delay.milliseconds)
                }
            }
        case .hasLogs(let available):
            if hasLogs != available {
                hasLogs = available
            }
        case .routes(let recent):
            if routes != recent { routes = recent }
        }
    }
}

private final class DiagnosticsWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "me.alvinzhu.Shadowcat.diagnostics")
    private let logBuffer: CoreLogBuffer
    private var client: LibboxCommandClient?

    init(logBuffer: CoreLogBuffer) {
        self.logBuffer = logBuffer
        #if os(macOS)
        if TunnelConfiguration.usesSystemExtension {
            LibboxSetXPCDialer(SystemTunnelCommandDialer())
        }
        #endif
    }

    func connect(
        _ directory: URL,
        generation: UUID,
        emit: @escaping @Sendable (TunnelDiagnostics.Update) -> Void
    ) {
        queue.async {
            try? self.client?.disconnect()
            self.client = nil
            let options = LibboxSetupOptions()
            options.basePath = directory.deletingLastPathComponent().path
            options.workingPath = directory.appendingPathComponent("work", isDirectory: true).path
            options.tempPath = directory.appendingPathComponent("tmp", isDirectory: true).path
            var error: NSError?
            LibboxSetup(options, &error)
            guard error == nil else { return }
            let subscriptions = LibboxCommandClientOptions()
            subscriptions.statusInterval = 2_000_000_000
            subscriptions.addCommand(LibboxCommandStatus)
            subscriptions.addCommand(LibboxCommandGroup)
            subscriptions.addCommand(LibboxCommandOutbounds)
            subscriptions.addCommand(LibboxCommandLog)
            subscriptions.addCommand(LibboxCommandConnections)
            let handler = Handler(logBuffer: self.logBuffer, generation: generation, emit: emit)
            guard let client = LibboxNewCommandClient(handler, subscriptions) else { return }
            do {
                try client.connect()
                self.client = client
            } catch {
                if self.logBuffer.appendRawBatch([String(localized: "暂时无法读取核心运行状态。")], generation: generation) {
                    emit(.hasLogs(true))
                }
            }
        }
    }

    func disconnect() {
        queue.async {
            try? self.client?.disconnect()
            self.client = nil
        }
    }

    func test() {
        queue.async {
            guard let client = self.client else { return }
            do { try client.urlTest(ProductConfig.manualProbeTag) }
            catch { try? client.urlTest("proxy") }
        }
    }

    func select(_ tag: String) {
        queue.async { try? self.client?.selectOutbound("proxy", outboundTag: tag) }
    }

    private final class Handler: NSObject, LibboxCommandClientHandlerProtocol {
        let logBuffer: CoreLogBuffer
        let generation: UUID
        let emit: @Sendable (TunnelDiagnostics.Update) -> Void
        private let connections = LibboxNewConnections()

        init(logBuffer: CoreLogBuffer, generation: UUID, emit: @escaping @Sendable (TunnelDiagnostics.Update) -> Void) {
            self.logBuffer = logBuffer
            self.generation = generation
            self.emit = emit
        }

        func connected() {}
        func disconnected(_ message: String?) {}
        func clearLogs() {
            if logBuffer.clear(generation: generation) {
                emit(.hasLogs(false))
            }
        }
        func initializeClashMode(_ modeList: LibboxStringIteratorProtocol?, currentMode: String?) {}
        func setDefaultLogLevel(_ level: Int32) {}
        func updateClashMode(_ newMode: String?) {}

        func write(_ events: LibboxConnectionEvents?) {
            guard let events, let connections else { return }
            connections.apply(events)
            connections.sortByDate()
            guard let iterator = connections.iterator() else { return }
            var routes: [TunnelDiagnostics.Route] = []
            while routes.count < 100, iterator.hasNext(), let item = iterator.next() {
                let display = item.displayDestination()
                let fallback = item.domain.isEmpty ? item.destination : item.domain
                let target = display.isEmpty ? fallback : display
                let domain = ProxyDomain.parse(item.domain) ?? ProxyDomain.parse(item.destination)
                let rule = item.rule.isEmpty ? String(localized: "默认出站") : item.rule
                routes.append(.init(
                    id: item.id_,
                    target: target,
                    domain: domain,
                    network: item.network,
                    protocolName: item.`protocol`,
                    outbound: item.outbound,
                    rule: rule
                ))
            }
            emit(.routes(routes))
        }

        func writeGroups(_ message: LibboxOutboundGroupIteratorProtocol?) {
            guard let message else { return }
            while message.hasNext(), let group = message.next() {
                if group.tag == "proxy" { emit(.selected(group.selected)) }
            }
        }

        func writeOutbounds(_ message: LibboxOutboundGroupItemIteratorProtocol?) {
            guard let message else { return }
            var delays: [String: TunnelDiagnostics.Delay] = [:]
            while message.hasNext(), let item = message.next() {
                delays[item.tag] = .init(timestamp: item.urlTestTime, milliseconds: item.urlTestDelay)
            }
            emit(.outbounds(delays))
        }

        func writeLogs(_ message: LibboxLogIteratorProtocol?) {
            guard let message else { return }
            var incoming: [String] = []
            while message.hasNext(), let line = message.next() {
                incoming.append(line.message)
            }
            if logBuffer.appendRawBatch(incoming, generation: generation) {
                emit(.hasLogs(true))
            }
        }

        func writeStatus(_ message: LibboxStatusMessage?) {
            guard let message, message.trafficAvailable else { return }
            emit(.traffic(message.uplinkTotal, message.downlinkTotal))
        }
    }
}
