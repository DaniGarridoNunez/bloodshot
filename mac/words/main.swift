// Hears the words in a recording with the speech engine that comes with macOS. Only Swift can reach it,
// so this is a program of its own, which lens/mac/words.m runs. Nothing leaves the Mac.
//
//   bloodshot-words <movie> <language, or empty for the Mac's own>
//
// It says one thing on each line:
//   model <share>   the language is being fetched from Apple
//   listen <share>
//   words <json>    the last line when all went well
//   fail <sentence> the last line when it did not
// Whoever runs it watches the clock, because the engine can hang where nothing in here gets a turn.
// It ends when its stdin closes, so it never outlives Bloodshot.
import AVFoundation
import Speech

struct Failure: Error { let why: String }

func say(_ line: String) { FileHandle.standardOutput.write(Data((line + "\n").utf8)) }

// The microphone is the sound track of one channel. Without one, what the Mac played is heard.
func sound(of movie: URL) async throws -> (AVURLAsset, AVAssetTrack) {
    let asset = AVURLAsset(url: movie)
    guard let tracks = try? await asset.loadTracks(withMediaType: .audio) else { throw Failure(why: "The recording cannot be read.") }
    for track in tracks {
        if try await track.load(.formatDescriptions).first?.audioStreamBasicDescription?.mChannelsPerFrame == 1 { return (asset, track) }
    }
    guard let track = tracks.first else { throw Failure(why: "This recording has no sound.") }
    return (asset, track)
}

// The one the engine knows that comes closest: the same region, or the language's largest one.
func locale(for wish: String) async throws -> Locale {
    let id = wish.isEmpty ? Locale.preferredLanguages.first ?? "en-US" : wish
    let known = await SpeechTranscriber.supportedLocales
    let language = Locale(identifier: id).language
    let main = Locale(identifier: Locale.Language(identifier: language.minimalIdentifier).maximalIdentifier).language
    let same = known.filter { $0.language.languageCode == language.languageCode }
    if let found = same.first(where: { $0.region == language.region }) ?? same.first(where: { $0.region == main.region }) ?? same.first { return found }
    let name = Locale(identifier: "en").localizedString(forIdentifier: id) ?? id
    throw Failure(why: "macOS cannot write down \(name) yet.")
}

func fetch(for transcriber: SpeechTranscriber, _ locale: Locale) async throws {
    // A program may hold on to a few languages only.
    for old in await AssetInventory.reservedLocales where old != locale { await AssetInventory.release(reservedLocale: old) }
    // Even a language that is here has to be requested, and the inventory calls it missing until then.
    let here = await SpeechTranscriber.installedLocales.contains { $0.identifier == locale.identifier }
    guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else { return }
    if !here { say("model 0") }
    let watch = request.progress.observe(\.fractionCompleted) { p, _ in if !here { say("model \(p.fractionCompleted)") } }
    defer { watch.invalidate() }
    do { try await request.downloadAndInstall() } catch {
        throw Failure(why: "The language could not be downloaded. \(error.localizedDescription)")
    }
}

func hear(_ movie: URL, _ language: String) async throws {
    let (asset, track) = try await sound(of: movie)
    guard SpeechTranscriber.isAvailable else { throw Failure(why: "This Mac has no speech engine.") }
    let locale = try await locale(for: language)
    let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                                        attributeOptions: [.audioTimeRange, .transcriptionConfidence])
    try await fetch(for: transcriber, locale)
    say("listen 0")
    guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
        throw Failure(why: "The speech engine of this Mac does not answer. Restarting the Mac usually helps.")
    }
    let duration = try await asset.load(.duration).seconds
    let reader = try AVAssetReader(asset: asset)
    var settings = format.settings
    settings[AVLinearPCMIsNonInterleaved] = false
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
    output.alwaysCopiesSampleData = false
    reader.add(output)
    guard reader.startReading() else { throw Failure(why: "The recording cannot be read.") }

    // Read as the engine asks for it, so an hour of sound is never in memory at once. The recorder
    // leaves no gaps in it, so counting samples is enough to know the time.
    nonisolated(unsafe) let source = output
    let input = AsyncStream<AnalyzerInput> {
        while let sample = source.copyNextSampleBuffer() {
            let n = AVAudioFrameCount(sample.numSamples)
            guard n > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n) else { continue }
            buffer.frameLength = n
            CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(n), into: buffer.mutableAudioBufferList)
            return AnalyzerInput(buffer: buffer)
        }
        return nil
    }

    let analyzer = SpeechAnalyzer(modules: [transcriber])
    // Moves on through silence too, where there are no results.
    await analyzer.setVolatileRangeChangedHandler { range, _, _ in
        if range.start.isNumeric { say("listen \(min(range.start.seconds / duration, 1))") }
    }
    async let heard: [Run] = {
        var runs: [Run] = []
        for try await result in transcriber.results {
            for run in result.text.runs {
                let time = run.audioTimeRange ?? result.range
                runs.append(Run(text: String(result.text[run.range].characters), a: time.start.seconds, b: time.end.seconds, sure: run.transcriptionConfidence ?? 1))
            }
            say("listen \(min(result.range.end.seconds / duration, 1))")
        }
        return runs
    }()
    if let end = try await analyzer.analyzeSequence(input) {
        try await analyzer.finalizeAndFinish(through: end)
    } else {
        await analyzer.cancelAndFinishNow()
    }
    if reader.status == .failed { throw Failure(why: "The recording cannot be read.") }
    struct File: Encodable { let language: String; let words: [Word] }
    let file = File(language: locale.identifier(.bcp47), words: split(try await heard))
    say("words " + String(decoding: try JSONEncoder().encode(file), as: UTF8.self))
}

@main struct Main {
    static func main() async {
        let parent = DispatchSource.makeReadSource(fileDescriptor: 0, queue: .global())
        parent.setEventHandler { @Sendable in
            var byte: UInt8 = 0
            if read(0, &byte, 1) <= 0 { _exit(1) }
        }
        parent.resume()
        do {
            try await hear(URL(fileURLWithPath: CommandLine.arguments[1]), CommandLine.arguments[2])
        } catch let failure as Failure {
            say("fail " + failure.why)
        } catch {
            // Only the first line: the engine adds its whole stack.
            let e = error as NSError
            fputs("bloodshot-words: \(e.domain) \(e.code) \(e.localizedDescription.prefix { $0 != "\n" })\n", stderr)
            say("fail The speech engine of this Mac does not answer. Restarting the Mac usually helps.")
        }
        _exit(0) // the engine's own threads may be stuck
    }
}
