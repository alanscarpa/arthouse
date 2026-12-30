import FirebaseCrashlytics
import Foundation
import os
import UIKit

/// The phone's half of the log (README, "Logs"). The app writes down each step it
/// takes: what was asked, what came back, how long it took. The server writes its half under the
/// same tap ID (functions/log.js).
///
/// - Debug builds send the log to Arthouse's server a few seconds after something fails. If that
///   can't be done, or the app crashed, it goes on the next launch.
/// - Release builds never send it. The last steps go along with a crash report, through Crashlytics.
/// - Never in it: photos, sign-in tokens, keys, emails, names, addresses. `LogText` cleans every line, and the server
///   cleans it again.
enum PhoneLog {
    /// Something happened. Default tap: the one this task is working on.
    static func step(_ step: String, _ facts: [String: Any?] = [:], tap: String? = Trace.current) {
        add(step, LogText.facts(facts), tap, failed: false)
    }

    /// Something went wrong that the customer may not notice. A debug build sends its log.
    static func trouble(_ step: String, _ error: Error? = nil, _ facts: [String: Any?] = [:], tap: String? = Trace.current) {
        var words = LogText.facts(facts)
        if let error { words["error"] = LogText.reason(error) }
        add(step, words, tap, failed: true)
        #if DEBUG
        sendSoon()
        #endif
    }

    /// Something the customer asked for didn't happen. As `trouble`, and counted in Crashlytics too.
    static func fail(_ step: String, _ error: Error? = nil, _ facts: [String: Any?] = [:], tap: String? = Trace.current) {
        trouble(step, error, facts, tap: tap)
        guard Backend.isReady, !(error is CancellationError) else { return }
        Track.failed(step, error)
        guard Track.isAllowed else { return }
        if let code = (error as? URLError)?.code, code == .notConnectedToInternet || code == .cancelled { return }
        var info: [String: Any] = LogText.facts(facts)
        if let error { info["error"] = LogText.reason(error) }
        info["tapId"] = tap ?? "none"
        // Crashlytics groups these by name and number.
        Crashlytics.crashlytics().record(error: NSError(domain: "Arthouse: \(step)", code: error.map { ($0 as NSError).code } ?? 0, userInfo: info))
    }

    // MARK: Keeping it

    private static let queue = DispatchQueue(label: "com.thescarpagroup.ArtHouse.phonelog", qos: .utility)
    private static let console = Logger(subsystem: "com.thescarpagroup.ArtHouse", category: "phone")
    private static let most = 400
    // Only touched on `queue`.
    private static var lines: [LogLine] = []
    private static var count = 0

    private static func add(_ step: String, _ facts: [String: String], _ tap: String?, failed: Bool) {
        let at = (Date().timeIntervalSince1970 * 1000).rounded()
        if Backend.isReady, Track.isAllowed {
            // Crashlytics keeps the last steps and sends them only with a crash or a failure.
            let words = facts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
            Crashlytics.crashlytics().log("\(failed ? "! " : "")\(step) \(words)")
            if let tap { Crashlytics.crashlytics().setCustomValue(tap, forKey: "tapId") }
        }
        queue.async {
            count += 1
            let line = LogLine(n: count, at: at, tap: tap, step: LogText.clean(step, max: 80), failed: failed, facts: facts)
            lines.append(line)
            if lines.count > most { lines.removeFirst(lines.count - most) }
            #if DEBUG
            console.log("\(line.tap ?? "-", privacy: .public) \(line.failed ? "FAILED " : "", privacy: .public)\(line.step, privacy: .public) \(String(describing: line.facts), privacy: .public)")
            save(line)
            #endif
        }
    }

    /// Once, at launch, after Firebase is set up.
    @MainActor static func start() {
        #if DEBUG
        queue.sync { openFile() }
        #endif
        step("app opened", ["app": app, "ios": ios, "device": device])
        let center = NotificationCenter.default
        // A call that dies because the app was put away looks like a network error without these.
        for (name, words) in [(UIApplication.didEnterBackgroundNotification, "app put away"),
                              (UIApplication.willEnterForegroundNotification, "app back"),
                              (UIApplication.didReceiveMemoryWarningNotification, "low memory")] {
            center.addObserver(forName: name, object: nil, queue: nil) { _ in step(words) }
        }
        #if DEBUG
        let crashed = Backend.isReady && Crashlytics.crashlytics().didCrashDuringPreviousExecution()
        if crashed { step("the last run crashed") }
        if Track.isAllowed, crashed || UserDefaults.standard.bool(forKey: unsentKey) { Task { await sendLastRun() } }
        test()
        #endif
    }

    static var app: String {
        "\(Backend.appVersion) (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))\(isDebug ? " debug" : "")"
    }

    private static var isDebug: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    private static var ios: String { ProcessInfo.processInfo.operatingSystemVersionString }

    private static var device: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }
}

// MARK: - Sending it (debug builds only)

#if DEBUG
extension PhoneLog {
    private struct Upload: Encodable {
        let app: String
        let ios: String
        let device: String
        let sentAt: Double
        let lines: [LogLine]
    }

    /// Set from a failure until the server has the log, so a failed send is tried on the next launch.
    private static let unsentKey = "phonelog.unsent"
    private static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    private static var thisRun: URL { folder.appendingPathComponent("phonelog.jsonl") }
    private static var lastRun: URL { folder.appendingPathComponent("phonelog-last.jsonl") }
    // Only touched on `queue`.
    private static var file: FileHandle?
    private static var waiting = false
    private static var sentThrough = 0

    private static func openFile() {
        try? FileManager.default.removeItem(at: lastRun)
        try? FileManager.default.moveItem(at: thisRun, to: lastRun)
        FileManager.default.createFile(atPath: thisRun.path, contents: nil)
        file = try? FileHandle(forWritingTo: thisRun)
    }

    private static func save(_ line: LogLine) {
        guard let data = try? JSONEncoder().encode(line) else { return }
        try? file?.write(contentsOf: data + Data("\n".utf8))
    }

    /// A few seconds later, so the steps right after the failure, and other failures with it, go along.
    private static func sendSoon() {
        guard Track.isAllowed else { return }
        UserDefaults.standard.set(true, forKey: unsentKey)
        queue.async {
            guard !waiting else { return }
            waiting = true
            queue.asyncAfter(deadline: .now() + 3) {
                waiting = false
                let batch = lines.filter { $0.n > sentThrough }
                Task {
                    guard await send(batch), let last = batch.last?.n else { return }
                    queue.async {
                        sentThrough = max(sentThrough, last)
                        // Cleared only if nothing failed while this was on its way.
                        if !lines.contains(where: { $0.failed && $0.n > sentThrough }) { UserDefaults.standard.set(false, forKey: unsentKey) }
                    }
                }
            }
        }
    }

    private static func sendLastRun() async {
        guard let text = try? String(contentsOf: lastRun, encoding: .utf8) else { return }
        let old = text.split(separator: "\n").suffix(most).compactMap { try? JSONDecoder().decode(LogLine.self, from: Data($0.utf8)) }
        if await send(Array(old)) { UserDefaults.standard.set(false, forKey: unsentKey) }
    }

    /// Plain URLSession, and no log lines of its own: a log about sending the log would never end.
    private static func send(_ batch: [LogLine]) async -> Bool {
        guard Backend.isReady, !batch.isEmpty, let url = URL(string: "\(Backend.url)/v1/log"),
              let headers = try? await Backend.headers(quiet: true) else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(app, forHTTPHeaderField: Backend.appHeader)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = try? JSONEncoder().encode(Upload(app: app, ios: ios, device: device, sentAt: Date().timeIntervalSince1970 * 1000, lines: batch))
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    /// Two launch arguments that check all this without an order (README, "Logs"):
    /// `-logtest` asks the server what is for sale and sends the log; `-crash` crashes on purpose.
    private static func test() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-logtest") {
            let tap = LogText.newTapID()
            Task {
                await Trace.$current.withValue(tap) {
                    _ = try? await Backend.call("GET", "v1/catalog")
                    trouble("log test, nothing is wrong")
                }
            }
        }
        if args.contains("-crash") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { fatalError("Crash test, asked for with -crash") }
        }
    }
}
#endif

// MARK: - The shared ID

/// One ID per tap that starts something. It goes with every call that tap causes, so the phone's and
/// the server's lines match.
enum Trace {
    @TaskLocal static var current: String?

    /// Runs `work` under a new ID.
    @MainActor static func tap<T>(_ what: String, _ work: @MainActor () async throws -> T) async rethrows -> T {
        let id = LogText.newTapID()
        PhoneLog.step(what, tap: id)
        return try await $current.withValue(id) { try await work() }
    }
}
