// Checks how mac/words/split.swift makes words out of what the engine says.
@main struct Check {
    static func main() {
        // What the engine is known to do: one space as a run of its own, and a word in several runs.
        expect([Run(text: "Hel", a: 0, b: 0.2, sure: 0.9), Run(text: "lo,", a: 0.2, b: 0.4, sure: 0.5),
                Run(text: " ", a: 0.4, b: 0.5, sure: 1), Run(text: "you", a: 0.5, b: 0.8, sure: 0.7), Run(text: ".", a: 0.8, b: 0.8, sure: 1)],
               [Word(a: 0, b: 0.4, text: "Hello,", sure: 0.5), Word(a: 0.5, b: 0.8, text: "you.", sure: 0.7)])
        // One time for several words.
        expect([Run(text: " to be\n", a: 1, b: 8, sure: 1)],
               [Word(a: 2, b: 4, text: "to", sure: 1), Word(a: 5, b: 7, text: "be", sure: 1)])
        // No spaces: the engine's pieces are the words, and a full stop belongs to the one before it.
        expect([Run(text: "你好", a: 0, b: 1, sure: 1), Run(text: "世界", a: 1, b: 2, sure: 1), Run(text: "。", a: 2, b: 2, sure: 1), Run(text: "再见", a: 3, b: 4, sure: 1)],
               [Word(a: 0, b: 1, text: "你好", sure: 1), Word(a: 1, b: 2, text: "世界。", sure: 1), Word(a: 3, b: 4, text: "再见", sure: 1)])
        // Korean has spaces.
        expect([Run(text: "안녕 하세요", a: 0, b: 6, sure: 1)], [Word(a: 0, b: 2, text: "안녕", sure: 1), Word(a: 3, b: 6, text: "하세요", sure: 1)])
        expect([], [])
        expect([Run(text: "", a: 0, b: 1, sure: 1), Run(text: "  ", a: 1, b: 2, sure: 1)], [])
        print("ok  words out of what the engine says")
    }

    static func expect(_ runs: [Run], _ want: [Word], line: Int = #line) {
        let got = split(runs)
        if got != want { fatalError("line \(line): \(got)") }
    }
}
