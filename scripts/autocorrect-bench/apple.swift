import AppKit

// The same cases through macOS's own autocorrect, for comparison. It doesn't get
// touch positions, so only the typed-text categories are a fair comparison.
let checker = NSSpellChecker.shared
let lang = ["en_AU", "en_GB", "en"].first { checker.availableLanguages.contains($0) }!
let verbose = CommandLine.arguments.count > 2 ? Set(CommandLine.arguments[2].split(separator: ",").map(String.init)) : []
var right: [String: Int] = [:], total: [String: Int] = [:], bad: [String: Int] = [:], order: [String] = []
for line in try! String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8).split(separator: "\n") {
    let p = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
    let prev = p[1].isEmpty ? "zzz" : p[1]
    let prefix = prev == "<s>" ? "" : prev + " "
    let text = prefix + p[2]
    let range = NSRange(location: (prefix as NSString).length, length: (p[2] as NSString).length)
    let got = checker.correction(forWordRange: range, in: text, language: lang, inSpellDocumentWithTag: 0) ?? p[2]
    if total[p[0]] == nil { order.append(p[0]) }
    total[p[0], default: 0] += 1
    if got == p[3] { right[p[0], default: 0] += 1 } else if got != p[2] { bad[p[0], default: 0] += 1 }
    if got != p[3], verbose.contains(p[0]) { print("  \(p[0]): \(p[2]) → \(got)  (wanted \(p[3]))") }
}
print("language", lang)
for c in order {
    print(c.padding(toLength: 22, withPad: " ", startingAt: 0), total[c]!, String(format: "right %.1f%%  wrong change %.1f%%", 100 * Double(right[c] ?? 0) / Double(total[c]!), 100 * Double(bad[c] ?? 0) / Double(total[c]!)))
}
