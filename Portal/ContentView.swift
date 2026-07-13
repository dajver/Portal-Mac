//
//  ContentView.swift
//  Portal
//

import SwiftUI

struct ContentView: View {
    @State private var caster = ScreenCaster()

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
        .onAppear { caster.refreshDevices() }
    }

    // MARK: Sections

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "rectangle.on.rectangle.angled")
                .font(.system(size: 28))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("Portal").font(.title2.bold())
                Text("Cast your Android screen to the Mac")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var devicePicker: some View {
        HStack(spacing: 8) {
            Picker("Device", selection: Binding(
                get: { caster.selectedSerial ?? "" },
                set: { caster.selectedSerial = $0.isEmpty ? nil : $0 }
            )) {
                if caster.devices.isEmpty {
                    Text("No devices found").tag("")
                }
                ForEach(caster.devices) { device in
                    Text(device.label).tag(device.serial)
                }
            }
            .disabled(caster.isCasting)

            Button {
                caster.refreshDevices()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("Refresh device list")
            .disabled(caster.isCasting)
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Keep device awake while casting", isOn: $caster.stayAwake)
            Toggle("Turn the device screen off", isOn: $caster.turnScreenOff)
            Toggle("Open in fullscreen", isOn: $caster.fullscreen)
        }
        .toggleStyle(.checkbox)
        .disabled(caster.isCasting)
    }

    private var castButton: some View {
        Button {
            caster.toggle()
        } label: {
            Label(caster.isCasting ? "Stop Casting" : "Cast",
                  systemImage: caster.isCasting ? "stop.fill" : "play.fill")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
        }
        .controlSize(.large)
        .buttonStyle(.borderedProminent)
        .tint(caster.isCasting ? .red : .accentColor)
        .keyboardShortcut(.defaultAction)
        .disabled(!caster.toolsAvailable || caster.selectedSerial == nil)
    }

    @ViewBuilder
    private var statusLine: some View {
        switch caster.status {
        case .casting:
            Label("Casting — the mirror window is open.", systemImage: "dot.radiowaves.left.and.right")
                .foregroundStyle(.green)
        case .error(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .multilineTextAlignment(.leading)
        case .idle:
            Label(idleHint, systemImage: "info.circle")
                .foregroundStyle(.secondary)
        }
    }

    private var idleHint: String {
        if !caster.toolsAvailable { return caster.toolStatus }
        if caster.devices.isEmpty {
            return "Connect a device with USB debugging on, then Refresh."
        }
        return "Press Cast to open the mirror window."
    }
}

#Preview {
    ContentView()
}
