//
//  PortalApp.swift
//  Portal
//
//  Casts an Android device screen to a window on the Mac.
//

import SwiftUI
import AppKit

@main
struct PortalApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("Portal") {
            ContentView()
        }
        .windowResizability(.contentSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // macOS 26 (Tahoe) shrinks legacy .icns icons into a gray box. Drawing
        // our own image into the Dock tile bypasses that and fills the tile.
        guard let image = NSImage(named: "DockIcon") else { return }
        let imageView = NSImageView(frame: NSRect(x: 0, y: 0, width: 128, height: 128))
        imageView.image = image
        imageView.imageScaling = .scaleProportionallyUpOrDown
        NSApp.dockTile.contentView = imageView
        NSApp.dockTile.display()
    }
}
