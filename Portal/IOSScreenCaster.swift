//
//  IOSScreenCaster.swift
//  Portal
//
//  Mirrors an iPhone/iPad screen in a window. Unlike Android (scrcpy), this is
//  native: a USB-connected iOS device shows up as a muxed AVCaptureDevice once
//  CoreMediaIO screen-capture devices are enabled (the same path QuickTime's
//  "New Movie Recording" uses). View-only — iOS offers no input channel.
//

import AppKit
@preconcurrency import AVFoundation
import CoreMediaIO
import Observation

struct IOSDevice: Identifiable, Hashable {
    let id: String      // AVCaptureDevice.uniqueID
    let name: String
}

@MainActor
@Observable
final class IOSScreenCaster {

    typealias Status = ScreenCaster.Status

    // MARK: Published state
    private(set) var devices: [IOSDevice] = []
    private(set) var status: Status = .idle
    var isCasting: Bool { status == .casting }

    // MARK: Options
    var playAudio = true

    // MARK: Capture
    @ObservationIgnored private var activated = false
    @ObservationIgnored private var starting = false
    @ObservationIgnored private var session: AVCaptureSession?
    @ObservationIgnored private var input: AVCaptureDeviceInput?
    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private var sessionObservers: [NSObjectProtocol] = []

    // MARK: - Device discovery

    /// Opts this process in to seeing iOS screen-capture devices and starts
    /// tracking hot-plug. Devices appear asynchronously (a second or two after
    /// opting in / plugging in), so the list is driven by notifications.
    func activate() {
        guard !activated else { return }
        activated = true

        var address = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyAllowScreenCaptureDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var allow: UInt32 = 1
        CMIOObjectSetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil,
                                  UInt32(MemoryLayout<UInt32>.size), &allow)

        let center = NotificationCenter.default
        for name in [AVCaptureDevice.wasConnectedNotification,
                     AVCaptureDevice.wasDisconnectedNotification] {
            _ = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshDevices() }
            }
        }
        refreshDevices()
    }

    func refreshDevices() {
        let found = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.external], mediaType: .muxed, position: .unspecified).devices
        devices = found.map { IOSDevice(id: $0.uniqueID, name: $0.localizedName) }

        // The device we were mirroring got unplugged.
        if let active = input?.device, !found.contains(where: { $0.uniqueID == active.uniqueID }) {
            stop()
        }
    }

    // MARK: - Casting lifecycle

    func start(deviceID: String, fullscreen: Bool) {
        guard session == nil, !starting else { return }
        starting = true
        Task {
            defer { starting = false }
            // Screen-capture devices sit behind the Camera privacy permission.
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                status = .error("Portal needs Camera access to mirror iOS devices. "
                                + "Allow it in System Settings → Privacy & Security → Camera.")
                return
            }
            begin(deviceID: deviceID, fullscreen: fullscreen)
        }
    }

    private func begin(deviceID: String, fullscreen: Bool) {
        guard let device = AVCaptureDevice(uniqueID: deviceID) else {
            status = .error("That device is no longer connected.")
            return
        }

        let session = AVCaptureSession()
        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: device)
        } catch {
            status = .error("Couldn't open \(device.localizedName) — unlock it and tap Trust. "
                            + "(\(error.localizedDescription))")
            return
        }
        guard session.canAddInput(input) else {
            status = .error("Couldn't start mirroring \(device.localizedName).")
            return
        }
        session.addInput(input)

        // While captured, the device routes its audio to the Mac; play it here.
        if playAudio {
            let audio = AVCaptureAudioPreviewOutput()
            audio.volume = 1
            if session.canAddOutput(audio) { session.addOutput(audio) }
        }

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = NSColor.black.cgColor
        let view = NSView()
        view.layer = layer          // layer-hosting: assign before wantsLayer
        view.wantsLayer = true

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 390, height: 844),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.title = "Portal — \(device.localizedName)"
        window.isReleasedWhenClosed = false
        window.contentView = view

        self.session = session
        self.input = input
        self.window = window
        fitWindowToVideo()
        window.center()

        let center = NotificationCenter.default
        sessionObservers = [
            // Closing the mirror window stops the cast.
            center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stop() }
            },
            // Device locked mid-cast, cable glitch, etc.
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] note in
                let message = (note.userInfo?[AVCaptureSessionErrorKey] as? NSError)?.localizedDescription
                MainActor.assumeIsolated {
                    self?.stop(error: "Mirroring stopped: \(message ?? "capture error").")
                }
            },
            // Video size is only known once frames flow, and changes on rotation.
            center.addObserver(forName: AVCaptureInput.Port.formatDescriptionDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.fitWindowToVideo() }
            },
        ]

        window.makeKeyAndOrderFront(nil)
        if fullscreen { window.toggleFullScreen(nil) }

        // startRunning blocks until the device responds — keep it off the main thread.
        DispatchQueue.global(qos: .userInitiated).async { session.startRunning() }
        status = .casting
    }

    func stop() { stop(error: nil) }

    private func stop(error: String?) {
        guard let session else {
            if let error { status = .error(error) }
            return
        }
        sessionObservers.forEach(NotificationCenter.default.removeObserver)
        sessionObservers = []
        let window = self.window
        self.session = nil
        self.input = nil
        self.window = nil
        window?.close()
        DispatchQueue.global(qos: .userInitiated).async { session.stopRunning() }
        status = error.map { .error($0) } ?? .idle
    }

    // MARK: - Window sizing

    /// Locks the window to the stream's aspect ratio and sizes it to fit the screen.
    private func fitWindowToVideo() {
        guard let window, let input,
              let format = input.ports.first(where: { $0.mediaType == .video })?.formatDescription
        else { return }
        let dims = CMVideoFormatDescriptionGetDimensions(format)
        guard dims.width > 0, dims.height > 0 else { return }
        let video = NSSize(width: CGFloat(dims.width), height: CGFloat(dims.height))

        window.contentAspectRatio = video
        guard !window.styleMask.contains(.fullScreen) else { return }

        let available = (window.screen ?? NSScreen.main)?.visibleFrame.size
            ?? NSSize(width: 1280, height: 800)
        let scale = min(available.width * 0.8 / video.width,
                        available.height * 0.8 / video.height, 1)
        window.setContentSize(NSSize(width: (video.width * scale).rounded(),
                                     height: (video.height * scale).rounded()))
    }
}
