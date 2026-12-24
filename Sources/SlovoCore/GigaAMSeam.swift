import Foundation

/// Joins the texts of neighbouring GigaAM chunks.
///
/// Every chunk is punctuated as a complete text, so a chunk that continues the sentence of
/// the one before it still starts with a capital, often after a false period. A short window
/// decoded across the cut hears both sides, so the punctuation and case there come from it.
/// The words always come from the chunks.
enum GigaAMSeam {
    /// Audio taken on each side of a cut. On the owner's recordings 3 seconds repaired as
    /// many seams as 4 or 6 and is the cheapest.
    static let sideSamples = Int(3 * AudioLoader.sampleRate)

    static func window(at cut: Int) -> Range<Int> {
        max(0, cut - sideSamples)..<(cut + sideSamples)
    }

    /// Joins chunk text and collapses the double spaces CTC sometimes emits.
    ///
    /// `heard[i]` is the text of the window between chunks `i` and `i + 1`. Without one, or
    /// when its words do not line up with the chunks, only a function word loses its capital:
    /// «открой файл» + «И посмотри».
    static func join(_ chunks: [String], heard: [String] = []) -> String {
        var text = ""
        var previous = ""
        for (index, chunk) in chunks.enumerated() {
            let piece = normalized(chunk)
            defer { previous = piece }
            guard !piece.isEmpty, !text.isEmpty else {
                text += piece
                continue
            }
            if index <= heard.count, let seam = seam(previous, piece, heard: normalized(heard[index - 1])) {
                text.removeLast(seam.dropped)
                text += seam.continuation
            } else {
                text += " " + (endsSentence(text) ? piece : lowercasingFunctionWord(piece))
            }
        }
        return text
    }

    private static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: - Decoded window

    private struct Word {
        /// From the first letter or digit to the last one.
        let range: Range<String.Index>
        let key: String
    }

    private static func words(_ text: String) -> [Word] {
        text.split(separator: " ").compactMap { token in
            guard let first = token.firstIndex(where: TextScanning.isWordCharacter),
                  let last = token.lastIndex(where: TextScanning.isWordCharacter) else { return nil }
            return Word(range: first..<token.index(after: last),
                        key: TextScanning.fold(String(token.filter(TextScanning.isWordCharacter))))
        }
    }

    private static let marks: Set<Character> = [" ", ".", ",", "!", "?", "…", ":", ";", "—", "–", "-"]

    /// How many characters to drop from the end of `left` and what to write instead, or nil
    /// when the window does not hold the words around the cut exactly once.
    private static func seam(_ left: String, _ right: String, heard: String) -> (dropped: Int, continuation: String)? {
        let before = words(left)
        let after = words(right)
        let window = words(heard)
        guard let last = before.last, let first = after.first, first.range.lowerBound == right.startIndex else { return nil }
        let hits = window.indices.dropFirst().filter { index in
            window[index - 1].key == last.key && window[index].key == first.key
                && (before.count < 2 || index < 2 || window[index - 2].key == before[before.count - 2].key)
                && (after.count < 2 || index + 1 >= window.count || window[index + 1].key == after[1].key)
        }
        guard hits.count == 1, let hit = hits.first else { return nil }
        let trailing = left[last.range.upperBound...]
        let between = heard[window[hit - 1].range.upperBound..<window[hit].range.lowerBound]
        guard trailing.allSatisfy(marks.contains), between.allSatisfy(marks.contains) else { return nil }

        // A Latin word keeps its capital: it is more often a name.
        let word = right[first.range]
        let continues = heard[window[hit].range.lowerBound].isLowercase && word.allSatisfy { !TextScanning.isLatinLetter($0) }
        return (trailing.count, between + (continues ? lowercasingInitial(right, of: word) : right))
    }

    // MARK: - No window

    private static func endsSentence(_ text: String) -> Bool {
        text.last { !"\"'»”’)]}".contains($0) }.map(".!?…".contains) ?? false
    }

    /// Only a function word loses its capital: any other word may be a name («Роман»,
    /// «Вера»), and a wrong lowercase name is worse than a stray capital.
    private static func lowercasingFunctionWord(_ piece: String) -> String {
        let word = piece.prefix { $0.isLetter || $0.isNumber || $0 == "-" }
        // «Из-за», «Кто-то» and «По-русски» are recognized by their first part.
        // «Ту-154» is a name.
        guard !word.contains(where: \.isNumber), let first = word.split(separator: "-").first,
              functionWords.contains(TextScanning.fold(first)) else { return piece }
        return lowercasingInitial(piece, of: word)
    }

    /// Leaves acronyms and mixed case alone: «НА», «ВКонтакте».
    private static func lowercasingInitial(_ piece: String, of word: Substring) -> String {
        guard !word.dropFirst().contains(where: \.isUppercase) else { return piece }
        return piece.prefix(1).lowercased() + piece.dropFirst()
    }

    /// Prepositions, conjunctions, particles, pronouns and common adverbs that are never
    /// names. Lowercase, ё written as е.
    private static let functionWords = Set("""
        а без более бы был была были было быть в вам вами вас ваш ваша ваше ваши вдруг ведь весь во вообще вот все всегда \
        всего всей всем всеми всему всех всю вся вы где да даже для до другие другой его ее ей ему если есть еще ею же за \
        затем зачем здесь и из или им именно ими иногда их к каждый как какая какие какой когда которая которого которое \
        которой котором которую которые который которых кто куда либо лишь меня между мне много мной может можно мои мой моя \
        мы на над надо нам нами например нас наш наша наше наши не него нее ней нельзя нем нему несколько нет ни нибудь \
        никогда ним ними них ничего но ну нужно о об обо один однако он она они оно от откуда очень перед по под пока после \
        потом потому почему почти при про просто пусть с сам сами свое своего своей свои свой свою себе себя сейчас сначала \
        снова со собой совсем также так такая такие такой там твой тебе тебя тем теми теперь тех то тобой тогда того тоже \
        той только тот ту тут ты у уж уже хотя чего чем через что чтоб чтобы эта эти этим этих это этого этой этом \
        этому этот эту я кое
        """.split(separator: " ").map(String.init))
}
