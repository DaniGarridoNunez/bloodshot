// Makes words out of what the speech engine says.

struct Word: Encodable, Equatable {
    var a, b: Double // seconds
    var text: String
    var sure: Double
}

// A piece of text the engine gives one time to. It need not be a word: it can be a space, a comma, half
// a word or several.
struct Run {
    var text: String
    var a, b: Double
    var sure: Double
}

// Words are what stands between spaces. Chinese and Japanese have none, so there the engine's own
// pieces count. Words that share a run share its time by their length.
func split(_ runs: [Run]) -> [Word] {
    var out: [Word] = []
    var last: Character = " "
    for run in runs {
        let size = Double(run.text.count)
        for (i, c) in run.text.enumerated() {
            defer { last = c }
            if c.isWhitespace { continue }
            let a = run.a + (run.b - run.a) * Double(i) / size, b = run.a + (run.b - run.a) * Double(i + 1) / size
            if last.isWhitespace || i == 0 && unspaced(c) {
                out.append(Word(a: a, b: b, text: String(c), sure: run.sure))
            } else {
                out[out.count - 1].text.append(c)
                out[out.count - 1].b = b
                out[out.count - 1].sure = min(out[out.count - 1].sure, run.sure)
            }
        }
    }
    return out
}

// Kana and Chinese characters.
private func unspaced(_ c: Character) -> Bool {
    switch c.unicodeScalars.first!.value {
    case 0x3040...0x30FF, 0x3400...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3FFFF: true
    default: false
    }
}
