// A stand-in app to record, so that a test never films a real desktop.
//
//     stage X Y W H SECONDS
//
// Opens a borderless window at a top left point, prints its window number and leaves after SECONDS.
// The strip of squares along its bottom edge is the time in milliseconds, 20 bits, highest first,
// white for one. A test reads the time a picture was taken straight out of the pixels.
import AppKit

let bits = 20
let args = CommandLine.arguments.dropFirst().compactMap(Double.init)
guard args.count == 5 else { fatalError("stage X Y W H SECONDS") }

func rgb(_ hex: Int) -> NSColor {
	NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

final class Stage: NSView {
	var now = 0.0
	let rows = [
		("Launch plan", "Everything that has to land before Friday"),
		("Interview notes", "Six people, one clear pattern"),
		("Colour study", "Warm greys beat cool greys on paper"),
		("Shot list", "Open on the wide, end on the detail"),
		("Budget", "Two lines moved, nothing over"),
		("Reading", "Tufte, Rams, Kare, Tschichold"),
	]

	override var isFlipped: Bool { true }

	func text(_ s: String, _ x: Double, _ y: Double, _ size: Double, _ weight: NSFont.Weight, _ colour: NSColor, digits: Bool = false) {
		let font = digits ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
		(s as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: font, .foregroundColor: colour])
	}

	func block(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double, _ colour: NSColor) {
		colour.setFill()
		NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r).fill()
	}

	override func draw(_ dirty: NSRect) {
		let w = bounds.width, h = bounds.height, side = min(230, w * 0.3)
		rgb(0xFBFAF7).setFill()
		bounds.fill()
		block(0, 0, side, h, 0, rgb(0xEFEDE7))
		for (i, c) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() { block(18 + Double(i) * 20, 18, 12, 12, 6, rgb(c)) }
		for (i, row) in rows.enumerated() {
			let y = 58 + Double(i) * 34
			if i == 0 { block(10, y - 7, side - 20, 30, 8, rgb(0xE0DCD2)) }
			block(22, y, 14, 14, 4, rgb([0xE4572E, 0x17BEBB, 0xFFC914, 0x76B041, 0x6C5CE7, 0x2E86AB][i]))
			text(row.0, 46, y - 2, 13, .medium, rgb(0x3A3733))
		}
		let x = side + 40
		text("Launch plan", x, 48, 30, .bold, rgb(0x1E1C1A))
		text("Everything that has to land before Friday", x, 88, 14, .regular, rgb(0x8A857C))
		block(w - 130, 50, 96, 32, 9, rgb(0x2F6BFF))
		text("Share", w - 103, 57, 14, .semibold, .white)
		for (i, row) in rows.dropFirst().enumerated() {
			let y = 134 + Double(i) * 56
			if y > h - 90 { break }
			block(x, y, w - x - 34, 44, 10, .white)
			let done = now * 0.8 > Double(i + 1)
			block(x + 14, y + 13, 18, 18, 6, done ? rgb(0x2F6BFF) : rgb(0xE4E1DA))
			text(row.0, x + 44, y + 6, 14, .semibold, rgb(0x2A2825))
			text(row.1, x + 44, y + 24, 11, .regular, rgb(0x9A958B))
		}
		block(x + (now * 160).truncatingRemainder(dividingBy: max(w - x - 80, 1)), h - 58, 36, 14, 7, rgb(0xE4572E))
		let ms = Int(now * 1000), cell = w / Double(bits)
		for i in 0..<bits {
			(ms >> (bits - 1 - i) & 1 == 1 ? NSColor.white : .black).setFill()
			NSRect(x: Double(i) * cell, y: h - 24, width: cell + 1, height: 24).fill()
		}
	}
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let top = NSScreen.screens[0].frame.height
let window = NSWindow(contentRect: NSRect(x: args[0], y: top - args[1] - args[3], width: args[2], height: args[3]), styleMask: [.borderless], backing: .buffered, defer: false)
let stage = Stage()
window.title = "Stage"
window.contentView = stage
window.orderFrontRegardless()
let start = Date()
Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { _ in
	stage.now = Date().timeIntervalSince(start)
	stage.needsDisplay = true
	if stage.now > args[4] { exit(0) }
}
print(window.windowNumber)
fflush(stdout)
app.run()
