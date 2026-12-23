import Foundation

/// Word error rate over case- and punctuation-normalized words.
public enum WordErrorRate {
    public struct Score: Sendable, Equatable {
        public let errors: Int
        public let referenceWords: Int
        public var rate: Double { referenceWords == 0 ? 0 : Double(errors) / Double(referenceWords) }
    }

    public static func normalize(_ text: String) -> [String] {
        text.lowercased()
            .replacingOccurrences(of: #"[^\p{L}\p{N}' ]+"#, with: " ", options: .regularExpression)
            .split(separator: " ")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            .filter { !$0.isEmpty }
    }

    public static func compute(reference: String, hypothesis: String) -> Score {
        let ref = normalize(reference)
        let hyp = normalize(hypothesis)
        if ref.isEmpty { return Score(errors: hyp.count, referenceWords: 0) }
        if hyp.isEmpty { return Score(errors: ref.count, referenceWords: ref.count) }

        var previous = Array(0...hyp.count)
        var current = [Int](repeating: 0, count: hyp.count + 1)
        for i in 1...ref.count {
            current[0] = i
            for j in 1...hyp.count {
                let substitution = previous[j - 1] + (ref[i - 1] == hyp[j - 1] ? 0 : 1)
                current[j] = min(substitution, previous[j] + 1, current[j - 1] + 1)
            }
            swap(&previous, &current)
        }
        return Score(errors: previous[hyp.count], referenceWords: ref.count)
    }
}
