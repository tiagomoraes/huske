import AppKit
import HuskeKit
import SwiftUI

/// The Dock icon while a session is open: the app icon with the recording
/// light on it, a dot and no words (the menu bar, the microphone indicator
/// and the window already say more). Red while it records, grey while it is
/// paused; the plain icon otherwise.
@MainActor
enum DockTile {
    private static var shown: RecordingLight = .off

    static func show(_ light: RecordingLight) {
        guard light != shown else { return }
        shown = light
        let tile = NSApp.dockTile
        tile.badgeLabel = nil
        if light == .off {
            tile.contentView = nil
        } else {
            let view = DockTileView(frame: NSRect(origin: .zero, size: tile.size))
            view.light = light
            tile.contentView = view
        }
        tile.display()
    }
}

private final class DockTileView: NSView {
    var light: RecordingLight = .off

    override func draw(_ dirtyRect: NSRect) {
        NSApp.applicationIconImage?.draw(in: bounds)
        guard light != .off else { return }
        // Where the system puts a badge: the icon's top trailing corner.
        let side = (bounds.width * 0.24).rounded()
        let inset = bounds.width * 0.055
        let dot = NSRect(
            x: bounds.maxX - side - inset, y: bounds.maxY - side - inset,
            width: side, height: side)
        NSGraphicsContext.saveGraphicsState()
        // A soft edge, so the dot holds on any wallpaper and any icon tint.
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        shadow.shadowBlurRadius = bounds.width * 0.02
        shadow.shadowOffset = NSSize(width: 0, height: -bounds.width * 0.006)
        shadow.set()
        NSColor(light == .lit ? Theme.signal : Theme.ink3).setFill()
        NSBezierPath(ovalIn: dot).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}
