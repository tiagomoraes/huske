// Which words a transcript cleanup changed. The app underlines them in the
// cleaned text, so a reader can see where the model stepped in and hover to
// read what the transcriber actually heard.
//
// Word-level longest common subsequence over normalised words: case and
// punctuation alone never count as a change (cleanup fixes those almost
// everywhere, and marking them would mark everything).

import Foundation

public enum CleanupDiff {
    /// Spans of `cleaned` whose words are not in `heard`, adjacent changed
    /// words merged into one span. Empty when nothing changed, or when the
    /// two texts are too long to compare cheaply (`limit` word pairs).
    public static func changedSpans(
        cleaned: String, heard: String, limit: Int = 250_000
    ) -> [Range<String.Index>] {
        let cleanedWords = words(in: cleaned)
        let heardWords = words(in: heard)
        guard !cleanedWords.isEmpty else { return [] }
        let a = cleanedWords.map { normalize(cleaned[$0]) }
        let b = heardWords.map { normalize(heard[$0]) }
        let n = a.count, m = b.count
        guard n * max(m, 1) <= limit else { return [] }

        // lcs[i * (m + 1) + j]: common subsequence length of a[i...] and b[j...].
        var lcs = [Int](repeating: 0, count: (n + 1) * (m + 1))
        if m > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    lcs[i * (m + 1) + j] = a[i] == b[j]
                        ? lcs[(i + 1) * (m + 1) + j + 1] + 1
                        : max(lcs[(i + 1) * (m + 1) + j], lcs[i * (m + 1) + j + 1])
                }
            }
        }
        var kept = [Bool](repeating: false, count: n)
        var i = 0, j = 0
        while i < n, j < m {
            if a[i] == b[j] {
                kept[i] = true
                i += 1
                j += 1
            } else if lcs[(i + 1) * (m + 1) + j] >= lcs[i * (m + 1) + j + 1] {
                i += 1
            } else {
                j += 1
            }
        }

        var spans: [Range<String.Index>] = []
        var previousChanged = false
        for k in 0..<n {
            let changed = !kept[k] && !a[k].isEmpty
            if changed {
                if previousChanged, let last = spans.last {
                    spans[spans.count - 1] = last.lowerBound..<cleanedWords[k].upperBound
                } else {
                    spans.append(cleanedWords[k])
                }
            }
            previousChanged = changed
        }
        return spans
    }

    /// The ranges of the whitespace-separated words in `text`.
    static func words(in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var start: String.Index?
        var index = text.startIndex
        while index < text.endIndex {
            if text[index].isWhitespace {
                if let s = start {
                    ranges.append(s..<index)
                    start = nil
                }
            } else if start == nil {
                start = index
            }
            index = text.index(after: index)
        }
        if let s = start { ranges.append(s..<text.endIndex) }
        return ranges
    }

    /// Lowercased letters and digits only: "Monday," and "monday" match.
    static func normalize(_ word: Substring) -> String {
        String(word.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }
}
