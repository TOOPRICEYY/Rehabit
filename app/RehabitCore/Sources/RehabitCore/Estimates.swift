import Foundation

extension WorkoutSet {
    /// A row spread evenly from a watch's per-exercise totals: its reps and its
    /// load are averages, not a set anyone did. It counts toward the tissue's
    /// load (the totals are right) but is no record, no top set and no load to
    /// judge a jump from. Rows made before the import marked them say so in
    /// their notes.
    public var isEstimate: Bool {
        estimated == true || notes.hasPrefix("From Garmin totals")
    }
}
