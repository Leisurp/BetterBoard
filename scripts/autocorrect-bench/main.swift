import UIKit

// Runs the keyboard's own autocorrect over make_cases.py's list (see run.sh).
setvbuf(stdout, nil, _IOLBF, 0)
let args = CommandLine.arguments
let verbose = args.count > 2 ? Set(args[2].split(separator: ",").map(String.init)) : []
// "BENCH=name=value,…" tries other weights.
for item in (ProcessInfo.processInfo.environment["BENCH"] ?? "").split(separator: ",") {
    let kv = item.split(separator: "="), v = Float(kv[1])!
    switch kv[0] {
    case "freq": WordModel.frequencyWeight = v
    case "missed": WordModel.missedKeyCost = v
    case "context": Autocorrector.Tuning.context = v
    case "guess": Autocorrector.Tuning.guess = v
    case "guessEdit": Autocorrector.Tuning.guessEdit = v
    case "trust": Autocorrector.Tuning.unlistedTrust = v
    case "name": Autocorrector.Tuning.name = v
    case "junk": Autocorrector.Tuning.junk = v
    case "unknown": Autocorrector.Tuning.unknownMargin = v
    case "known": Autocorrector.Tuning.knownMargin = v
    case "knownMax": Autocorrector.Tuning.knownMaxCost = v
    case "space": Autocorrector.Tuning.missedSpace = v
    case "slip": Autocorrector.Tuning.spaceSlip = v
    case "sound": WordModel.soundAlikeCost = v
    case "split": Autocorrector.Tuning.split = v
    case "first": WordModel.firstLetterExtra = v
    case "capital": Autocorrector.Tuning.capitalFreq = v
    case "nameMargin": Autocorrector.Tuning.nameMargin = v
    case "scale": Autocorrector.Tuning.costScale = v
    default: fatalError("unknown weight \(kv[0])")
    }
}
let auto = Autocorrector()
while !(auto.model.isReady && auto.predictor.isReady) { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }

struct Tally { var total = 0, right = 0, changedWrong = 0, inBar = 0 }
var tallies: [String: Tally] = [:]
var order: [String] = []
var times: [Double] = []
for line in try! String(contentsOfFile: args[1], encoding: .utf8).split(separator: "\n") {
    let p = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
    let offsets: [CGPoint] = p[4].split(separator: " ").map {
        let xy = $0.split(separator: ":"); return CGPoint(x: Double(xy[0])!, y: Double(xy[1])!)
    }
    // Cases without touches: dead centre of every letter, as in a deliberate typo.
    let touches = offsets.isEmpty ? Array(repeating: CGPoint.zero, count: p[2].filter(\.isLetter).count) : offsets
    let previous = p[1].isEmpty ? "zzz" : p[1]
    let start = CACurrentMediaTime()
    let a = auto.analyze(word: p[2], offsets: touches, previous: previous, autoApply: true, showEmoji: false)
    times.append((CACurrentMediaTime() - start) * 1000)
    var got = a.correction ?? p[2]
    // The word list is all lowercase, so capitals ("Luke") aren't errors there.
    if p[0].hasPrefix("touch") || p[0].hasPrefix("slip") { got = got.lowercased() }
    if tallies[p[0]] == nil { order.append(p[0]) }
    var t = tallies[p[0], default: Tally()]
    t.total += 1
    if got == p[3] { t.right += 1 } else if got != p[2] { t.changedWrong += 1 }
    if got == p[3] || a.suggestions.contains(where: { $0?.text == p[3] || $0?.text.lowercased() == p[3] }) { t.inBar += 1 }
    tallies[p[0]] = t
    if got != p[3], verbose.contains(p[0]) {
        print("  \(p[0]): \(p[2]) → \(got)  (wanted \(p[3]); bar \(a.suggestions.map { $0?.text ?? "-" }.joined(separator: ", ")))")
    }
}
func pad(_ s: String, _ n: Int) -> String { s.padding(toLength: n, withPad: " ", startingAt: 0) }
print(pad("category", 22), pad("cases", 7), pad("right", 8), pad("in bar", 8), "changed to something wrong")
for c in order {
    let t = tallies[c]!
    func pc(_ n: Int) -> String { String(format: "%.1f%%", 100 * Double(n) / Double(t.total)) }
    print(pad(c, 22), pad("\(t.total)", 7), pad(pc(t.right), 8), pad(pc(t.inBar), 8), pc(t.changedWrong))
}
times.sort()
print(String(format: "time per word: median %.2f ms, 99%% %.2f ms, worst %.2f ms", times[times.count / 2], times[times.count * 99 / 100], times.last!))
