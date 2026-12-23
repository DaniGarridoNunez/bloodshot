// What the pictures of the README show: somebody reads a recipe, ticks off what is in the kitchen, saves it
// and writes a note.
//
//     demo PHOTO OUT.mov OUT.txt      draws the screen for BLOODSHOT_SCREEN and writes the hand for BLOODSHOT_POINTER
//     demo PHOTO OUT.png SECOND       draws one moment of it, to look at
//
// The hand and the page come from the same places below, so a press always lands on what it presses.
import AVFoundation
import SwiftUI

let screen = CGSize(width: 1728, height: 1117), window = CGRect(x: 264, y: 158.5, width: 1200, height: 800)
let seconds = 18.0
let food = [("Flour", "250 g"), ("Eggs", "2"), ("Milk", "300 ml"), ("Ripe banana", "1"), ("Maple syrup", "as you like")]
let note = "Double it, Leo is coming for breakfast"

// Where things are, from the window's top left.
func row(_ i: Int) -> CGRect { CGRect(x: 550, y: 306 + 54 * Double(i), width: 610, height: 46) }
func tick(_ i: Int) -> CGPoint { CGPoint(x: row(i).minX + 27, y: row(i).midY) }
let save = CGRect(x: 1034, y: 166, width: 126, height: 42)
let paper = CGRect(x: 40, y: 522, width: 470, height: 92)

// When it happens.
let ticks: [Int: Double] = [0: 2.4, 1: 3.6, 4: 15.2]
let hearted = 7.6, opened = 9.0, typing = 9.3...11.3

func letters() -> [Double] {
	(0..<note.count).map { i in typing.lowerBound + (typing.upperBound - typing.lowerBound) * (Double(i) + 0.35 * sin(Double(i) * 2.7)) / Double(note.count) }
}

/// Everything about a moment that can be seen. Two moments that are equal are the same picture.
struct Moment: Hashable {
	var ticked: [Double], saved: Double, typed: Int, caret: Bool, open: Bool
	init(_ t: Double) {
		/// 0 before, 1 after, and a little over it on the way.
		func since(_ at: Double) -> Double {
			let k = (t - at) / 0.32
			return k <= 0 ? 0 : k >= 1 ? 1 : 1 - pow(1 - k, 3) * cos(k * 5)
		}
		ticked = food.indices.map { i in ticks[i].map(since) ?? 0 }
		saved = since(hearted)
		typed = letters().count { $0 <= t }
		open = t >= opened && t < 14.6
		caret = open && (typing.contains(t) || (t - opened).truncatingRemainder(dividingBy: 1) < 0.55)
	}
}

extension Color {
	init(_ hex: Int) { self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
}
let ink = Color(0x2B2420), faint = Color(0x8D8178), line = Color(0xEDE4DA), warm = Color(0xE8703A), green = Color(0x4B9B69)

struct Page: View {
	let now: Moment, photo: NSImage

	func put<V: View>(_ r: CGRect, _ align: Alignment = .leading, @ViewBuilder _ v: () -> V) -> some View {
		v().frame(width: r.width, height: r.height, alignment: align).offset(x: r.minX, y: r.minY)
	}

	var body: some View {
		ZStack(alignment: .topLeading) {
			Color(0xFFFCF8)
			toolbar
			site
			put(CGRect(x: 40, y: 136, width: 470, height: 362)) {
				Image(nsImage: photo).resizable().scaledToFill().frame(width: 470, height: 362).clipShape(.rect(cornerRadius: 20, style: .continuous))
			}
			notes
			put(CGRect(x: 550, y: 134, width: 300, height: 18)) { Text("BREAKFAST").font(.system(size: 12, weight: .bold)).kerning(1.4).foregroundStyle(warm) }
			put(CGRect(x: 550, y: 156, width: 470, height: 56)) { Text("Fluffy pancakes").font(.system(size: 46, weight: .bold, design: .serif)).foregroundStyle(ink) }
			facts
			button
			put(CGRect(x: 550, y: 268, width: 300, height: 28)) { Text("Ingredients").font(.system(size: 20, weight: .semibold, design: .serif)).foregroundStyle(ink) }
			ForEach(food.indices, id: \.self) { i in ingredient(i) }
			put(CGRect(x: 550, y: 596, width: 300, height: 28)) { Text("Method").font(.system(size: 20, weight: .semibold, design: .serif)).foregroundStyle(ink) }
			ForEach(Array(["Mash the banana. Whisk in the eggs and the milk.", "Fold in the flour. A few lumps are fine.", "Fry on a low heat until bubbles open on top, then flip."].enumerated()), id: \.offset) { i, s in
				put(CGRect(x: 550, y: 634 + 44 * Double(i), width: 610, height: 32)) {
					HStack(spacing: 14) {
						Text("\(i + 1)").font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(warm).frame(width: 28, height: 28).background(warm.opacity(0.13), in: .circle)
						Text(s).font(.system(size: 15)).foregroundStyle(ink.opacity(0.85))
					}
				}
			}
			tips
		}
		.frame(width: window.width, height: window.height)
		.clipShape(.rect(cornerRadius: 14, style: .continuous))
	}

	var toolbar: some View {
		ZStack(alignment: .topLeading) {
			Color(0xF4EFE9).frame(width: window.width, height: 52)
			line.frame(width: window.width, height: 1).offset(y: 51)
			ForEach(Array([0xFF5F57, 0xFEBC2E, 0x28C840].enumerated()), id: \.offset) { i, c in Circle().fill(Color(c)).frame(width: 12, height: 12).offset(x: 20 + 20 * Double(i), y: 20) }
			put(CGRect(x: 100, y: 0, width: 70, height: 52)) { HStack(spacing: 20) { Image(systemName: "chevron.left"); Image(systemName: "chevron.right").opacity(0.35) }.font(.system(size: 15, weight: .medium)) }
			put(CGRect(x: 340, y: 11, width: 520, height: 30), .center) {
				HStack(spacing: 6) { Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(faint); Text("littlekitchen.example").font(.system(size: 13)) }
					.frame(width: 520, height: 30).background(.white, in: .rect(cornerRadius: 9, style: .continuous))
			}
			put(CGRect(x: 1090, y: 0, width: 90, height: 52), .trailing) { HStack(spacing: 20) { Image(systemName: "square.and.arrow.up"); Image(systemName: "plus") }.font(.system(size: 15, weight: .medium)) }
		}
		.foregroundStyle(ink.opacity(0.75))
	}

	var site: some View {
		ZStack(alignment: .topLeading) {
			put(CGRect(x: 40, y: 52, width: 220, height: 60)) {
				HStack(spacing: 9) {
					Image(systemName: "frying.pan.fill").font(.system(size: 15)).foregroundStyle(.white).frame(width: 30, height: 30).background(warm, in: .rect(cornerRadius: 9, style: .continuous))
					Text("Little Kitchen").font(.system(size: 18, weight: .bold, design: .serif)).foregroundStyle(ink)
				}
			}
			put(CGRect(x: 550, y: 52, width: 320, height: 60)) {
				HStack(spacing: 28) { Text("Breakfast").foregroundStyle(ink).fontWeight(.semibold); Text("Dinner"); Text("Baking"); Text("My recipes") }.font(.system(size: 14)).foregroundStyle(faint).fixedSize()
			}
			put(CGRect(x: 910, y: 52, width: 250, height: 60), .trailing) {
				HStack(spacing: 10) {
					Text(verbatim: "mia@example.com").font(.system(size: 13)).foregroundStyle(faint)
					Text("M").font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(.white).frame(width: 30, height: 30).background(Color(0x6E8FB8), in: .circle)
				}
			}
			line.frame(width: window.width - 80, height: 1).offset(x: 40, y: 112)
		}
	}

	var facts: some View {
		put(CGRect(x: 550, y: 222, width: 600, height: 24)) {
			HStack(spacing: 22) {
				Label("20 min", systemImage: "clock"); Label("Serves 4", systemImage: "person.2")
				HStack(spacing: 5) { Image(systemName: "star.fill").foregroundStyle(Color(0xF2B33D)); Text("4.8").foregroundStyle(ink).fontWeight(.semibold); Text("(212)") }
			}
			.font(.system(size: 14)).foregroundStyle(faint)
		}
	}

	var button: some View {
		put(save) {
			HStack(spacing: 7) {
				Image(systemName: now.saved > 0.5 ? "heart.fill" : "heart").scaleEffect(now.saved > 0 && now.saved != 1 ? 0.8 + 0.4 * now.saved : 1)
				Text(now.saved > 0.5 ? "Saved" : "Save")
			}
			.font(.system(size: 15, weight: .semibold)).foregroundStyle(now.saved > 0.5 ? warm : .white)
			.frame(width: save.width, height: save.height)
			.background { RoundedRectangle(cornerRadius: 21).fill(warm); RoundedRectangle(cornerRadius: 21).fill(Color(0xFDE9DF)).opacity(min(1, now.saved)) }
		}
	}

	func ingredient(_ i: Int) -> some View {
		let k = now.ticked[i]
		return put(row(i)) {
			HStack(spacing: 13) {
				ZStack {
					Circle().strokeBorder(Color(0xD8CCBF), lineWidth: 1.8)
					Circle().fill(green).scaleEffect(max(0, k))
					Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white).scaleEffect(max(0, k)).opacity(k > 0.3 ? 1 : 0)
				}
				.frame(width: 24, height: 24)
				Text(food[i].0).font(.system(size: 16, weight: .medium)).foregroundStyle(ink.opacity(1 - 0.5 * min(1, max(0, k)))).strikethrough(k > 0.5, color: faint)
				Spacer()
				Text(food[i].1).font(.system(size: 15)).foregroundStyle(faint)
			}
			.padding(.horizontal, 15)
			.frame(width: row(i).width, height: row(i).height)
			.background(k > 0.5 ? Color(0xF3F8F2) : .white, in: .rect(cornerRadius: 13, style: .continuous))
			.overlay { RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(line) }
		}
	}

	var notes: some View {
		put(paper, .topLeading) {
			VStack(alignment: .leading, spacing: 9) {
				HStack(spacing: 6) { Image(systemName: "pencil"); Text("My note") }.font(.system(size: 12, weight: .semibold)).foregroundStyle(faint)
				HStack(spacing: 1) {
					if now.typed == 0 && !now.open { Text("Write something to remember").foregroundStyle(faint.opacity(0.75)) }
					Text(String(note.prefix(now.typed))).foregroundStyle(ink)
					Rectangle().fill(warm).frame(width: 2, height: 20).opacity(now.caret ? 1 : 0)
				}
				.font(.system(size: 17, design: .serif))
			}
			.padding(16)
			.frame(width: paper.width, height: paper.height, alignment: .topLeading)
			.background(Color(0xFFF6E3), in: .rect(cornerRadius: 16, style: .continuous))
			.overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(now.open ? warm.opacity(0.7) : Color(0xF3E3C3), lineWidth: now.open ? 2 : 1) }
		}
	}

	var tips: some View {
		ForEach(Array([("snowflake", "Freeze what is left"), ("leaf", "Oat milk works too")].enumerated()), id: \.offset) { i, tip in
			put(CGRect(x: 40 + 240 * Double(i), y: 634, width: 230, height: 64)) {
				HStack(spacing: 12) {
					Image(systemName: tip.0).font(.system(size: 16, weight: .medium)).foregroundStyle(green).frame(width: 36, height: 36).background(green.opacity(0.12), in: .circle)
					Text(tip.1).font(.system(size: 14, weight: .medium)).foregroundStyle(ink.opacity(0.85))
				}
				.padding(.horizontal, 14).frame(width: 230, height: 64, alignment: .leading)
				.background(.white, in: .rect(cornerRadius: 16, style: .continuous)).overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(line) }
			}
		}
	}
}

struct Desktop: View {
	let now: Moment, photo: NSImage
	var body: some View {
		ZStack(alignment: .topLeading) {
			MeshGradient(width: 3, height: 3, points: [[0, 0], [0.5, 0], [1, 0], [0, 0.45], [0.6, 0.55], [1, 0.4], [0, 1], [0.45, 1], [1, 1]],
				colors: [Color(0x8FB7C9), Color(0xBCD3D3), Color(0xF3D9B8), Color(0x6E9DB5), Color(0xF0C6A0), Color(0xEFA57F), Color(0x3F6E8C), Color(0xB98A8E), Color(0xD9735F)])
			HStack(spacing: 22) {
				Image(systemName: "circle.grid.2x2.fill"); Text("Browser").fontWeight(.bold)
				ForEach(["File", "Edit", "View", "History", "Window", "Help"], id: \.self) { Text($0) }
				Spacer()
				Image(systemName: "battery.75percent"); Image(systemName: "wifi"); Image(systemName: "magnifyingglass"); Text("Sun 9:41")
			}
			.font(.system(size: 13.5)).foregroundStyle(.white).padding(.horizontal, 20).frame(width: screen.width, height: 33).background(.black.opacity(0.13))
			RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black).frame(width: window.width, height: window.height)
				.shadow(color: .black.opacity(0.38), radius: 34, y: 24).offset(x: window.minX, y: window.minY)
			Page(now: now, photo: photo).offset(x: window.minX, y: window.minY)
		}
		.frame(width: screen.width, height: screen.height).environment(\.colorScheme, .light)
	}
}

func draw(_ m: Moment, _ photo: NSImage) -> CGImage {
	MainActor.assumeIsolated {
		let r = ImageRenderer(content: Desktop(now: m, photo: photo))
		r.scale = 2
		return r.cgImage!
	}
}

/// The hand: slow, fast, slow, and never quite straight.
func hand() -> String {
	var out: [(t: Double, x: Double, y: Double, what: String)] = []
	func on(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + window.minX, y: p.y + window.minY) }
	var at = on(CGPoint(x: 760, y: 700))
	func go(_ t0: Double, _ t1: Double, _ to: CGPoint, bend: Double) {
		let n = Int(((t1 - t0) * 60).rounded()), d = CGPoint(x: to.x - at.x, y: to.y - at.y)
		for i in 0...n {
			let k = Double(i) / Double(n), s = k * k * k * (k * (6 * k - 15) + 10), off = bend * sin(.pi * s)
			out.append((t0 + (t1 - t0) * k, at.x + d.x * s - d.y * off, at.y + d.y * s + d.x * off, "move"))
		}
		at = to
	}
	func press(_ t: Double) { out.append((t, at.x, at.y, "down")); out.append((t + 0.09, at.x, at.y, "up")) }
	let start = at
	out.append((0, at.x, at.y, "move"))
	go(1.2, 2.2, on(tick(0)), bend: 0.08); press(ticks[0]!)
	go(2.9, 3.4, on(tick(1)), bend: -0.1); press(ticks[1]!)
	go(6.2, 7.3, on(CGPoint(x: save.midX - 8, y: save.midY + 6)), bend: -0.07); press(hearted)
	go(8.0, 8.8, on(CGPoint(x: paper.minX + 210, y: paper.midY + 14)), bend: 0.06); press(opened)
	for t in letters() { out.append((t, at.x, at.y, "key")) }
	go(13.7, 14.9, on(tick(4)), bend: 0.06); press(ticks[4]!)
	go(16.0, 17.2, start, bend: 0.1)
	return out.sorted { $0.t < $1.t }.map { String(format: "%.4f %.2f %.2f ", $0.t, $0.x, $0.y) + $0.what }.joined(separator: "\n") + "\n"
}

let args = Array(CommandLine.arguments.dropFirst())
guard args.count == 3, let photo = NSImage(contentsOfFile: args[0]) else { fatalError("demo PHOTO OUT.mov OUT.txt, or demo PHOTO OUT.png SECOND") }
let out = URL(fileURLWithPath: args[1])
if let t = Double(args[2]) {
	let picture = draw(Moment(t), photo)
	try NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:])!.write(to: out)
	exit(0)
}
try hand().write(toFile: args[2], atomically: true, encoding: .utf8)
try? FileManager.default.removeItem(at: out)
let w = Int(screen.width * 2), h = Int(screen.height * 2), writer = try AVAssetWriter(url: out, fileType: .mov)
let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
	AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: w, AVVideoHeightKey: h, AVVideoCompressionPropertiesKey: [AVVideoQualityKey: 0.9],
	AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
])
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
	kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h, kCVPixelBufferIOSurfacePropertiesKey as String: [:],
])
writer.add(input)
writer.startWriting()
writer.startSession(atSourceTime: .zero)
var last: (Moment, CVPixelBuffer)?
for frame in 0..<Int(seconds * 60) {
	while !input.isReadyForMoreMediaData { usleep(1000) }
	let m = Moment(Double(frame) / 60)
	if last?.0 != m {
		var p: CVPixelBuffer!
		CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &p)
		CVPixelBufferLockBaseAddress(p, [])
		let g = CGContext(data: CVPixelBufferGetBaseAddress(p), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(p), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
		let picture = draw(m, photo)
		g.draw(picture, in: CGRect(x: 0, y: 0, width: w, height: h))
		CVPixelBufferUnlockBaseAddress(p, [])
		last = (m, p)
	}
	adaptor.append(last!.1, withPresentationTime: CMTime(value: Int64(frame), timescale: 60))
}
input.markAsFinished()
let done = DispatchSemaphore(value: 0)
writer.finishWriting { done.signal() }
done.wait()
if let e = writer.error { throw e }
