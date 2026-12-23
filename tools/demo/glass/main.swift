// Photographs an app's windows with their real glass, which only macOS draws, over a picture of a desktop.
//   glass <picture> <pid> <seconds> <out.png> [<seconds> <out.png> ...]
// The picture lies below everything on the screen, and macOS is asked for
// that window and the app's alone, so nothing else that is open gets into the photographs. Needs an unlocked Mac, and
// permission to record the screen for the program that runs it.
import AppKit
import ScreenCaptureKit

let args = CommandLine.arguments
let start = Date()
let pid = pid_t(args[2])!
let shots = stride(from: 3, to: args.count - 1, by: 2).map { (at: Double(args[$0])!, out: args[$0 + 1]) }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let screen = NSScreen.screens[0]
let below = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
below.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
below.ignoresMouseEvents = true
below.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
let view = NSImageView(frame: NSRect(origin: .zero, size: screen.frame.size))
view.image = NSImage(contentsOfFile: args[1])
view.imageScaling = .scaleAxesIndependently
below.contentView = view
below.orderFrontRegardless()

@MainActor func photograph(to out: String) async throws {
    let all = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    let backdrop = CGWindowID(below.windowNumber)
    let ours = all.windows.filter { $0.windowID == backdrop || $0.owningApplication?.processID == pid }
    guard ours.count > 1, let display = all.displays.first(where: { $0.displayID == CGMainDisplayID() }) else {
        throw NSError(domain: "glass", code: 1, userInfo: [NSLocalizedDescriptionKey: "the app has no window on this space of the screen"])
    }
    let how = SCStreamConfiguration()
    how.width = Int(screen.frame.width * screen.backingScaleFactor)
    how.height = Int(screen.frame.height * screen.backingScaleFactor)
    how.showsCursor = false
    how.captureResolution = .best
    let picture = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: display, including: ours), configuration: how)
    try NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
}

Task { @MainActor in
    do {
        for shot in shots {
            let wait = shot.at - Date().timeIntervalSince(start)
            if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
            try await photograph(to: shot.out)
        }
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("glass: \(error.localizedDescription)\n".utf8))
        exit(1)
    }
}
app.run()
