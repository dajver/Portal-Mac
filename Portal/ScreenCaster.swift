//
//  ScreenCaster.swift
//  Portal
//
//  Casts an Android device screen to a window on the Mac by driving
//  scrcpy (which handles capture, H.264 decoding and low-latency
//  rendering, plus touch/keyboard control back to the device).
//

import Foundation
import Observation

struct AndroidDevice: Identifiable, Hashable {
    let serial: String
    let model: String
    var id: String { serial }
    var label: String { model.isEmpty ? serial : "\(model) (\(serial))" }
}

@MainActor
@Observable
final class ScreenCaster {

    enum Status: Equatable {
        case idle
        case casting
        case error(String)
    }

    // MARK: Published state
    private(set) var devices: [AndroidDevice] = []
    var selectedSerial: String?
    private(set) var status: Status = .idle
    private(set) var toolStatus: String = ""

    // MARK: Options
    var stayAwake = true
    var turnScreenOff = false
    var fullscreen = false

    // MARK: Tooling
    private let scrcpyPath: String?
    private let adbPath: String?

    // MARK: Process
    private var scrcpy: Process?

    // Tools bundled inside the .app (self-contained builds), if present.
    private static let bundledToolsDir = Bundle.main.resourceURL?
        .appendingPathComponent("tools", isDirectory: true).path
    private let bundledServerPath: String?

    init() {
        let bundled = Self.bundledToolsDir
        // Prefer the copies bundled inside the app so a clean Mac (no Homebrew,
        // no Android SDK) works; fall back to system installs for dev builds.
        adbPath = Self.locate("adb", candidates: [
            bundled.map { "\($0)/adb" } ?? "",
            "\(NSHomeDirectory())/Library/Android/sdk/platform-tools/adb",
            "/opt/homebrew/bin/adb",
            "/usr/local/bin/adb",
            (ProcessInfo.processInfo.environment["ANDROID_HOME"].map { "\($0)/platform-tools/adb" }) ?? "",
            (ProcessInfo.processInfo.environment["ANDROID_SDK_ROOT"].map { "\($0)/platform-tools/adb" }) ?? "",
        ])
        scrcpyPath = Self.locate("scrcpy", candidates: [
            bundled.map { "\($0)/scrcpy" } ?? "",
            "/opt/homebrew/bin/scrcpy",
            "/usr/local/bin/scrcpy",
        ])
        // Bundled scrcpy needs its server file pointed at explicitly.
        bundledServerPath = bundled
            .map { "\($0)/scrcpy-server" }
            .flatMap { FileManager.default.isReadableFile(atPath: $0) ? $0 : nil }

        var missing: [String] = []
        if scrcpyPath == nil { missing.append("scrcpy  (brew install scrcpy)") }
        if adbPath == nil { missing.append("adb (Android platform-tools)") }
        if missing.isEmpty {
            toolStatus = "Ready"
        } else {
            let list = missing.joined(separator: ", ")
            toolStatus = "Missing: \(list)"
            status = .error("Missing required tools: \(list)")
        }
    }

    var toolsAvailable: Bool { scrcpyPath != nil && adbPath != nil }
    var isCasting: Bool { status == .casting }

    // MARK: - Device discovery

    func refreshDevices() {
        guard let adbPath else { return }
        let out = Self.runCapturing(adbPath, ["devices", "-l"]) ?? ""
        var found: [AndroidDevice] = []
        for line in out.split(separator: "\n").dropFirst() {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 2, parts[1] == "device" else { continue }
            let serial = String(parts[0])
            let model = parts
                .first(where: { $0.hasPrefix("model:") })
                .map { String($0.dropFirst("model:".count)).replacingOccurrences(of: "_", with: " ") } ?? ""
            found.append(AndroidDevice(serial: serial, model: model))
        }
        devices = found
        if selectedSerial == nil || !found.contains(where: { $0.serial == selectedSerial }) {
            selectedSerial = found.first?.serial
        }
    }

    // MARK: - Casting lifecycle

    func start() {
        guard let scrcpyPath, let serial = selectedSerial, scrcpy == nil else { return }
        let device = devices.first(where: { $0.serial == serial })
        let title = device.map { "Portal — \($0.label)" } ?? "Portal"

        var args = ["-s", serial, "--window-title", title]
        if stayAwake { args.append("--stay-awake") }
        if turnScreenOff { args.append("--turn-screen-off") }
        if fullscreen { args.append("--fullscreen") }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: scrcpyPath)
        proc.arguments = args

        // Ensure scrcpy can find adb even with the app's minimal launch PATH.
        var env = ProcessInfo.processInfo.environment
        if let adbPath { env["ADB"] = adbPath }
        if let bundledServerPath { env["SCRCPY_SERVER_PATH"] = bundledServerPath }
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        proc.environment = env
        proc.standardError = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice

        // scrcpy exiting (window closed, or device unplugged) returns us to idle.
        proc.terminationHandler = { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.scrcpy = nil
                if self.status == .casting { self.status = .idle }
            }
        }

        do {
            try proc.run()
            scrcpy = proc
            status = .casting
        } catch {
            status = .error("Failed to launch scrcpy: \(error.localizedDescription)")
        }
    }

    func stop() {
        guard let proc = scrcpy else { return }
        proc.terminationHandler = nil
        if proc.isRunning { proc.terminate() }
        scrcpy = nil
        if status == .casting { status = .idle }
    }

    func toggle() {
        if isCasting { stop() } else { start() }
    }

    // MARK: - Helpers

    private static func locate(_ name: String, candidates: [String]) -> String? {
        let fm = FileManager.default
        for path in candidates where !path.isEmpty {
            if fm.isExecutableFile(atPath: path) { return path }
        }
        let which = Process()
        which.executableURL = URL(fileURLWithPath: "/usr/bin/which")
        which.arguments = [name]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        which.environment = env
        let pipe = Pipe()
        which.standardOutput = pipe
        which.standardError = FileHandle.nullDevice
        do {
            try which.run()
            which.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let path = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !path.isEmpty, fm.isExecutableFile(atPath: path) { return path }
        } catch { }
        return nil
    }

    private static func runCapturing(_ launchPath: String, _ args: [String]) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: launchPath)
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        } catch {
            return nil
        }
    }
}
