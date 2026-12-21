import Foundation

/// One exercise is named differently by each app: "Dumbbell Bench Press" and
/// "Bench Press (Dumbbell)". The service has the same rules in `library.name_key`.
enum ExerciseName {
    private static let words = [
        "db": "dumbbell", "bb": "barbell", "kb": "kettlebell", "one": "single", "flye": "fly", "flies": "fly",
        "pullup": "pull up", "chinup": "chin up", "pushup": "push up", "situp": "sit up",
    ]
    /// Words that add nothing once another is there: a leg press is a machine.
    private static let implied = [("curl", "bicep"), ("leg", "machine"), ("pulldown", "cable"), ("pushdown", "cable"), ("fly", "chest")]

    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: [String: String] = [:]

    /// The name to compare exercises by: its words, whatever their order, case,
    /// punctuation or plural. Words that change the lift ("incline", "cable",
    /// "close grip") stay, and a name that leaves the equipment out is its own.
    static func key(_ name: String) -> String {
        lock.lock(); defer { lock.unlock() }
        if let key = known[name] { return key }
        var found = Set<String>()
        for part in name.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) }) {
            var word = String(part)
            if word.count > 3, word.hasSuffix("ches") { word.removeLast(2) }
            else if word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss"), words[word] == nil { word.removeLast() }
            found.formUnion((words[word] ?? word).split(separator: " ").map(String.init))
        }
        for (present, word) in implied where found.contains(present) { found.remove(word) }
        let key = found.sorted().joined(separator: " ")
        known[name] = key
        return key
    }
}
