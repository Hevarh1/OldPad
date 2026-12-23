import Foundation

final class SearchController {
    func filter(apps: [AppItem], query: String) -> [AppItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return apps }

        let needle = trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        var scored: [(app: AppItem, score: Int)] = []

        for app in apps {
            let name = app.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            let bundle = app.bundleID.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)

            if let score = matchScore(needle: needle, name: name, bundle: bundle) {
                scored.append((app, score))
            }
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return lhs.app.name.localizedCaseInsensitiveCompare(rhs.app.name) == .orderedAscending
        }

        return scored.map(\.app)
    }

    private func matchScore(needle: String, name: String, bundle: String) -> Int? {
        if name == needle {
            return 1000
        }
        if name.hasPrefix(needle) {
            return 900 - min(name.count, 50)
        }

        // Word-boundary prefix & initials scan (zero heap allocations per app)
        let needleScalars = Array(needle.unicodeScalars)
        var wordIndex = 0
        var inWord = false
        var initialMatchIndex = 0
        var initialsStillMatching = true
        var initialsMatched = false
        var i = name.startIndex

        while i < name.endIndex {
            let isAlnum = name[i].unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) }
            if isAlnum {
                if !inWord {
                    inWord = true
                    if name[i...].hasPrefix(needle) {
                        return 800 - wordIndex * 10 - min(name.count, 50)
                    }
                    if initialsStillMatching && initialMatchIndex < needleScalars.count {
                        if name[i].unicodeScalars.first == needleScalars[initialMatchIndex] {
                            initialMatchIndex += 1
                            if initialMatchIndex == needleScalars.count {
                                initialsMatched = true
                            }
                        } else {
                            initialsStillMatching = false
                        }
                    }
                    wordIndex += 1
                }
            } else {
                inWord = false
            }
            i = name.index(after: i)
        }

        if initialsMatched {
            return 720
        }

        if let range = name.range(of: needle) {
            let distance = name.distance(from: name.startIndex, to: range.lowerBound)
            return 600 - min(distance * 2, 100)
        }

        // Ordered fuzzy subsequence match
        if let fuzzy = fuzzyScore(needle: needle, haystack: name) {
            return 350 + fuzzy
        }

        if bundle.contains(needle) {
            return 200
        }

        return nil
    }

    private func fuzzyScore(needle: String, haystack: String) -> Int? {
        var nIdx = needle.startIndex
        var hIdx = haystack.startIndex
        var consecutive = 0
        var bonus = 0

        while nIdx < needle.endIndex && hIdx < haystack.endIndex {
            if needle[nIdx] == haystack[hIdx] {
                consecutive += 1
                bonus += consecutive * 6
                nIdx = needle.index(after: nIdx)
            } else {
                consecutive = 0
            }
            hIdx = haystack.index(after: hIdx)
        }

        return nIdx == needle.endIndex ? bonus : nil
    }
}
