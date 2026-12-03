//
//  ContentView.swift
//  Portal
//

import SwiftUI

struct ContentView: View {
    @State private var caster = ScreenCaster()
    @State private var iosCaster = IOSScreenCaster()
    @State private var selection: Target?

    /// The device picked in the list — Android (adb serial) or iOS (capture device ID).
    private enum Target: Hashable {
        case android(String)
        case ios(String)
    }

    private var isCasting: Bool { caster.isCasting || iosCaster.isCasting }
    private var noDevices: Bool { caster.devices.isEmpty && iosCaster.devices.isEmpty }

    var body: some View {
        VStack(spacing: 20) {
            header

            GroupBox {
                VStack(alignment: .leading, spacing: 14) {
                    devicePicker
                    Divider()
                    options
                }
                .padding(6)
            }

            castButton
            statusLine
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(width: 420, height: 380)
        .onAppear {
            iosCaster.activate()
            caster.refreshDevices()
            normalizeSelection()
        }
        .onChange(of: caster.devices) { normalizeSelection() }
        .onChange(of: iosCaster.devices) { normalizeSelection() }
    }

    // MARK: Sections

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "rectangle.on.rectangle.angled")
                .font(.system(size: 28))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("Portal").font(.title2.bold())
                Text("Cast your Android or iOS screen to the Mac")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var devicePicker: some View {
        HStack(spacing: 8) {
            Picker("Device", selection: $selection) {
                if noDevices {
                    Text("No devices found").tag(Target?.none)
                }
                if !caster.devices.isEmpty {
                    Section("Android") {
                        ForEach(caster.devices) { device in
                            Text(device.label).tag(Target?.some(.android(device.serial)))
                        }
                    }
                }
                if !iosCaster.devices.isEmpty {
                    Section("iOS") {
                        ForEach(iosCaster.devices) { device in
                            Text(device.name).tag(Target?.some(.ios(device.id)))
                        }
                    }
                }
            }
            .disabled(isCasting)

            Button {
                caster.refreshDevices()
                iosCaster.refreshDevices()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("Refresh device list")
            .disabled(isCasting)
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 8) {
            if case .ios = selection {
                Toggle("Play device audio on the Mac", isOn: $iosCaster.playAudio)
            } else {
                Toggle("Keep device awake while casting", isOn: $caster.stayAwake)
                Toggle("Turn the device screen off", isOn: $caster.turnScreenOff)
            }
            Toggle("Open in fullscreen", isOn: $caster.fullscreen)
        }
        .toggleStyle(.checkbox)
        .disabled(isCasting)
    }

    private var castButton: some View {
        Button {
            toggleCast()
        } label: {
            Label(isCasting ? "Stop Casting" : "Cast",
                  systemImage: isCasting ? "stop.fill" : "play.fill")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
        }
        .controlSize(.large)
        .buttonStyle(.borderedProminent)
        .tint(isCasting ? .red : .accentColor)
        .keyboardShortcut(.defaultAction)
        .disabled(!canCast && !isCasting)
    }

    private var canCast: Bool {
        switch selection {
        case .android: caster.toolsAvailable
        case .ios: true
        case nil: false
        }
    }

    private func toggleCast() {
        if isCasting {
            caster.stop()
            iosCaster.stop()
            return
        }
        switch selection {
        case .android(let serial):
            caster.selectedSerial = serial
            caster.start()
        case .ios(let id):
            iosCaster.start(deviceID: id, fullscreen: caster.fullscreen)
        case nil:
            break
        }
    }

    /// Keeps the selection pointing at a connected device as the lists change.
    private func normalizeSelection() {
        let valid: Bool = switch selection {
        case .android(let serial): caster.devices.contains { $0.serial == serial }
        case .ios(let id): iosCaster.devices.contains { $0.id == id }
        case nil: false
        }
        guard !valid else { return }
        selection = caster.devices.first.map { .android($0.serial) }
            ?? iosCaster.devices.first.map { .ios($0.id) }
    }

    @ViewBuilder
    private var statusLine: some View {
        if isCasting {
            Label("Casting — the mirror window is open.", systemImage: "dot.radiowaves.left.and.right")
                .foregroundStyle(.green)
        } else if let message = errorMessage {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .multilineTextAlignment(.leading)
        } else {
            Label(idleHint, systemImage: "info.circle")
                .foregroundStyle(.secondary)
        }
    }

    /// The error relevant to the selected device's platform, if any.
    private var errorMessage: String? {
        if case .error(let message) = iosCaster.status { return message }
        if case .ios = selection { return nil }   // Android tooling problems don't apply
        if case .error(let message) = caster.status { return message }
        return nil
    }

    private var idleHint: String {
        switch selection {
        case .ios:
            return "Press Cast to open the mirror window (view only)."
        case .android:
            return caster.toolsAvailable ? "Press Cast to open the mirror window." : caster.toolStatus
        case nil:
            return "Connect an Android device with USB debugging on, or an unlocked "
                + "iPhone/iPad over USB (tap Trust), then Refresh."
        }
    }
}

#Preview {
    ContentView()
}
