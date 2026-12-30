//
//  WallLog.swift
//  One line per run and a plain log, kept on the phone until shared. No pictures, no names.
//

import Foundation

struct WallRun: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var app = AppInfo.version
    var phone = AppInfo.phoneModel
    var system = AppInfo.systemVersion

    var method: String
    var detail: String
    var laserReadingsOn: Bool
    var phoneHasLaser: Bool
    var secondsToPlace: Double
    var taps: Int
    var appDistanceAtPlacing: Float

    var tapeInches: Float?
    var appInches: Float?
    var marksRealInches: Float?
    var marksAppInches: Float?

    /// How much bigger (+) or smaller (-) than life a print looks on the wall, in percent.
    /// The marks measure this directly. The tape distance gives the same thing head-on.
    var sizeErrorFromMarks: Float? {
        guard let real = marksRealInches, let app = marksAppInches, app > 0 else { return nil }
        return (real / app - 1) * 100
    }
    var sizeErrorFromTape: Float? {
        guard let tape = tapeInches, let app = appInches, app > 0 else { return nil }
        return (tape / app - 1) * 100
    }

    var summary: String {
        var parts = ["\(method) \(detail)".trimmingCharacters(in: .whitespaces)]
        if let app = appInches, let tape = tapeInches {
            parts.append(String(format: "app %.1f in, tape %.1f in", app, tape))
        }
        if let error = sizeErrorFromMarks ?? sizeErrorFromTape {
            let factor = 1 + error / 100
            parts.append(String(format: "%+.1f%%, a 24x36 looks %.1f x %.1f", error, 24 * factor, 36 * factor))
        }
        return parts.joined(separator: " · ")
    }

    static let csvHeader = "date,app,phone,ios,method,detail,laser_readings_on,phone_has_laser,seconds,taps,"
        + "app_distance_at_placing_in,tape_in,app_in,marks_real_in,marks_app_in,size_error_marks_pct,size_error_tape_pct"

    var csvLine: String {
        func number(_ value: Float?) -> String { value.map { String(format: "%.2f", $0) } ?? "" }
        return [
            ISO8601DateFormatter().string(from: date), app, phone, system, method, detail,
            "\(laserReadingsOn)", "\(phoneHasLaser)", String(format: "%.1f", secondsToPlace), "\(taps)",
            number(appDistanceAtPlacing), number(tapeInches), number(appInches),
            number(marksRealInches), number(marksAppInches), number(sizeErrorFromMarks), number(sizeErrorFromTape)
        ].map { $0.replacingOccurrences(of: ",", with: ";") }.joined(separator: ",")
    }
}

enum AppInfo {
    static var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    static var systemVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    /// Like "iPhone17,1".
    static var phoneModel: String {
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { bytes in
            String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }
}

/// Saving never stops a test: if the disk refuses, the line still goes to the Xcode console.
final class WallLog {
    static let shared = WallLog()

    private let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    private var runsFile: URL { folder.appendingPathComponent("wall-runs.json") }
    var csvFile: URL { folder.appendingPathComponent("wall-runs.csv") }
    var logFile: URL { folder.appendingPathComponent("wall-log.txt") }

    func load() -> [WallRun] {
        guard let data = try? Data(contentsOf: runsFile) else { return [] }
        do {
            return try JSONDecoder().decode([WallRun].self, from: data)
        } catch {
            note("could not read old runs: \(error)")
            return []
        }
    }

    func save(_ runs: [WallRun]) {
        do {
            try JSONEncoder().encode(runs).write(to: runsFile, options: .atomic)
            let csv = ([WallRun.csvHeader] + runs.map(\.csvLine)).joined(separator: "\n") + "\n"
            try Data(csv.utf8).write(to: csvFile, options: .atomic)
        } catch {
            note("could not save runs: \(error)")
        }
    }

    func note(_ text: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(text)\n"
        print(line, terminator: "")
        do {
            if !FileManager.default.fileExists(atPath: logFile.path) {
                try Data().write(to: logFile)
            }
            let handle = try FileHandle(forWritingTo: logFile)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(line.utf8))
        } catch {
            print("log not written: \(error)")
        }
    }
}
