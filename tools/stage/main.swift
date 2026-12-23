// A made-up app to record, so that a test never films a real desktop.
//
//     stage X Y W H SECONDS        opens it in a window at a top left point and prints the window number
//     stage OUT.mov SECONDS [STEPS] draws a desktop with the app on it into a movie, for VIAL_SCREEN
//     stage phone OUT SECONDS      draws a phone with the app on it into OUT-tall.mov and OUT-wide.mov, for VIAL_PHONE
//
// The strip of squares along the bottom edge of the app is the time in milliseconds, 20 bits, highest
// first, white for one. A test reads the time a picture was taken straight out of the pixels.
// STEPS is a VIAL_POINTER script. A press on a row ticks it off. With it, the strip is left out.
import AVFoundation
import AppKit

let bits = 20

func rgb(_ hex: Int) -> NSColor {
	NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

final class Stage: NSView {
	var now = 0.0
	/// When and where the script presses, from the app's top left. Nil when nobody is at the pointer.
	var presses: [(t: Double, at: NSPoint)]?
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
		for (i, item) in rows.dropFirst().enumerated() {
			let y = 134 + Double(i) * 56
			if y > h - 90 { break }
			block(x, y, w - x - 34, 44, 10, .white)
			let row = NSRect(x: x, y: y, width: w - x - 34, height: 44)
			let done = presses.map { $0.filter { $0.t < now && row.contains($0.at) }.count % 2 == 1 } ?? (now * 0.8 > Double(i + 1))
			block(x + 14, y + 13, 18, 18, 6, done ? rgb(0x2F6BFF) : rgb(0xE4E1DA))
			text(item.0, x + 44, y + 6, 14, .semibold, rgb(0x2A2825))
			text(item.1, x + 44, y + 24, 11, .regular, rgb(0x9A958B))
		}
		if presses != nil { return }
		block(x + (now * 160).truncatingRemainder(dividingBy: max(w - x - 80, 1)), h - 58, 36, 14, 7, rgb(0xE4572E))
		let ms = Int(now * 1000), cell = w / Double(bits)
		for i in 0..<bits {
			(ms >> (bits - 1 - i) & 1 == 1 ? NSColor.white : .black).setFill()
			NSRect(x: Double(i) * cell, y: h - 24, width: cell + 1, height: 24).fill()
		}
	}
}

func openWindow(_ a: [Double]) {
	let app = NSApplication.shared
	app.setActivationPolicy(.accessory)
	let top = NSScreen.screens[0].frame.height
	let window = NSWindow(contentRect: NSRect(x: a[0], y: top - a[1] - a[3], width: a[2], height: a[3]), styleMask: [.borderless], backing: .buffered, defer: false)
	let stage = Stage()
	window.title = "Stage"
	window.contentView = stage
	window.orderFrontRegardless()
	let start = Date()
	Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { _ in
		stage.now = Date().timeIntervalSince(start)
		stage.needsDisplay = true
		if stage.now > a[4] { exit(0) }
	}
	print(window.windowNumber)
	fflush(stdout)
	app.run()
}

/// Writes a movie of `w` by `h` pixels. `paint` draws a frame from the top left, and is asked only
/// when `same` says that the picture is another one than before.
func film(_ movie: URL, _ w: Int, _ h: Int, scale: Double, seconds: Double, same: (Double, Double) -> Bool = { _, _ in false }, paint: (CGContext, Double) -> Void) throws {
	try? FileManager.default.removeItem(at: movie)
	let writer = try AVAssetWriter(url: movie, fileType: .mov)
	let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
		AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: w, AVVideoHeightKey: h,
		AVVideoCompressionPropertiesKey: [AVVideoQualityKey: 0.9],
		AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
	])
	let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
		kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
		kCVPixelBufferIOSurfacePropertiesKey as String: [:],
	])
	writer.add(input)
	writer.startWriting()
	writer.startSession(atSourceTime: .zero)
	var last: (t: Double, pixels: CVPixelBuffer)?
	for frame in 0..<Int(seconds * 60) {
		while !input.isReadyForMoreMediaData { usleep(1000) }
		autoreleasepool {
			let at = CMTime(value: Int64(frame), timescale: 60), t = Double(frame) / 60
			if let last, same(last.t, t) {
				adaptor.append(last.pixels, withPresentationTime: at)
				return
			}
			var pixels: CVPixelBuffer!
			CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pixels)
			CVPixelBufferLockBaseAddress(pixels, [])
			let g = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
			g.translateBy(x: 0, y: CGFloat(h))
			g.scaleBy(x: scale, y: -scale)
			NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: true)
			paint(g, t)
			CVPixelBufferUnlockBaseAddress(pixels, [])
			adaptor.append(pixels, withPresentationTime: at)
			last = (t, pixels)
		}
	}
	input.markAsFinished()
	let done = DispatchSemaphore(value: 0)
	writer.finishWriting { done.signal() }
	done.wait()
	if let e = writer.error { throw e }
}

/// The size of the main display, with the app where `StandIn.window` says it is.
func draw(movie: URL, seconds: Double, steps: String?) throws {
	let screen = CGDisplayBounds(CGMainDisplayID()).size, scale = 2.0
	let place = NSRect(x: (screen.width - 1200) / 2, y: (screen.height - 800) / 2, width: 1200, height: 800)
	let stage = Stage(frame: NSRect(origin: .zero, size: place.size))
	stage.presses = try steps.map { try String(contentsOfFile: $0, encoding: .utf8).split(separator: "\n").compactMap { line in
		let f = line.split(separator: " ")
		guard f.count == 4, f[3] == "down", let t = Double(f[0]), let x = Double(f[1]), let y = Double(f[2]) else { return nil }
		return (t, NSPoint(x: x - place.minX, y: y - place.minY))
	} }
	let desktop = NSGradient(colors: [rgb(0xB9D0DA), rgb(0xE8E0D4), rgb(0xE6B89C)])!
	// With a script only a press changes the picture.
	let same = { (a: Double, b: Double) in stage.presses.map { all in !all.contains { $0.t >= a && $0.t < b } } ?? false }
	try film(movie, Int(screen.width * scale), Int(screen.height * scale), scale: scale, seconds: seconds, same: same) { g, t in
		desktop.draw(in: NSRect(origin: .zero, size: screen), angle: 60)
		let shape = NSBezierPath(roundedRect: place, xRadius: stage.presses == nil ? 0 : 12, yRadius: stage.presses == nil ? 0 : 12)
		NSGraphicsContext.saveGraphicsState()
		let shadow = NSShadow()
		shadow.shadowColor = .black.withAlphaComponent(0.45)
		shadow.shadowBlurRadius = 60
		shadow.shadowOffset = NSSize(width: 0, height: -36)
		shadow.set()
		shape.fill()
		NSGraphicsContext.restoreGraphicsState()
		shape.addClip()
		g.translateBy(x: place.minX, y: place.minY)
		stage.now = t
		stage.draw(stage.bounds)
	}
}

/// An iPhone of 402 by 874 points, upright or on its side. The strip with the time lies in the app, 16 points a square.
func phone(_ size: NSSize, _ now: Double) {
	let stage = Stage(frame: NSRect(origin: .zero, size: size)), wide = size.width > size.height
	let left = wide ? 74.0 : 20.0, top = wide ? 24.0 : 74.0, w = size.width - 2 * left
	rgb(0xF6F4EF).setFill()
	NSRect(origin: .zero, size: size).fill()
	if !wide {
		stage.text("9:41", 52, 22, 17, .semibold, rgb(0x1E1C1A))
		for i in 0..<4 { stage.block(290 + Double(i) * 5, 36 - Double(i) * 2.5, 3.5, 4 + Double(i) * 2.5, 1, rgb(0x1E1C1A)) }
		stage.block(322, 27, 26, 13, 4, rgb(0x1E1C1A))
	}
	stage.text("Launch plan", left, top, 32, .bold, rgb(0x1E1C1A))
	stage.text("Everything before Friday", left, top + 40, 15, .regular, rgb(0x8A857C))
	let columns = wide ? 2 : 1, cell = (w - Double(columns - 1) * 12) / Double(columns)
	for (i, item) in stage.rows.enumerated() {
		let x = left + Double(i % columns) * (cell + 12), y = top + 78 + Double(i / columns) * 78
		stage.block(x, y, cell, 66, 16, .white)
		stage.block(x + 14, y + 18, 30, 30, 9, rgb([0xE4572E, 0x17BEBB, 0xFFC914, 0x76B041, 0x6C5CE7, 0x2E86AB][i]))
		stage.text(item.0, x + 58, y + 13, 16, .semibold, rgb(0x2A2825))
		stage.text(item.1, x + 58, y + 35, 12, .regular, rgb(0x9A958B))
	}
	let foot = size.height - (wide ? 58 : 150)
	stage.block(left + (now * 160).truncatingRemainder(dividingBy: w - 44), foot, 44, 14, 7, rgb(0xE4572E))
	let ms = Int(now * 1000), strip = (size.width - Double(bits) * 16) / 2
	for i in 0..<bits {
		(ms >> (bits - 1 - i) & 1 == 1 ? NSColor.white : .black).setFill()
		NSRect(x: strip + Double(i) * 16, y: foot + 24, width: 16, height: 12).fill()
	}
	stage.block(size.width / 2 - 70, size.height - 13, 140, 5, 2.5, rgb(0x1E1C1A))
}

let args = Array(CommandLine.arguments.dropFirst())
let numbers = args.compactMap(Double.init)
if numbers.count == 5 {
	openWindow(numbers)
} else if args.count == 3, args[0] == "phone", let seconds = Double(args[2]) {
	try film(URL(fileURLWithPath: args[1] + "-tall.mov"), 1206, 2622, scale: 3, seconds: seconds) { phone(NSSize(width: 402, height: 874), $1) }
	try film(URL(fileURLWithPath: args[1] + "-wide.mov"), 2622, 1206, scale: 3, seconds: seconds) { phone(NSSize(width: 874, height: 402), $1) }
} else if args.count >= 2, let seconds = Double(args[1]) {
	try draw(movie: URL(fileURLWithPath: args[0]), seconds: seconds, steps: args.count > 2 ? args[2] : nil)
} else {
	fatalError("stage X Y W H SECONDS, stage OUT.mov SECONDS [STEPS], or stage phone OUT SECONDS")
}
