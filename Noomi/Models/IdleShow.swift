import Foundation

/// Picks which of the five clips to play while nothing else is going on.
enum IdleShow {
    /// Relative odds by time of day; the resting clip is what plays in between.
    static func odds(hour: Int) -> [(LookSlot, Int)] {
        switch hour {
        case 6..<10: [(.waking, 5), (.show, 3), (.celebrate, 2), (.thinking, 1), (.working, 1)]
        case 10..<12, 14..<18: [(.working, 5), (.thinking, 3), (.show, 2), (.flirt, 1), (.waking, 1), (.celebrate, 1)]
        case 12..<14: [(.waking, 3), (.celebrate, 3), (.show, 2), (.flirt, 2), (.thinking, 1), (.working, 1)]
        case 18..<23: [(.flirt, 4), (.celebrate, 4), (.show, 3), (.thinking, 2), (.waking, 2), (.working, 1)]
        default: [(.waking, 6), (.thinking, 1), (.celebrate, 1)]
        }
    }

    /// Never the same act twice in a row.
    static func next(hour: Int, after previous: LookSlot?) -> LookSlot {
        let choices = odds(hour: hour).filter { $0.0 != previous }
        var roll = Int.random(in: 0..<choices.reduce(0) { $0 + $1.1 })
        for (slot, weight) in choices {
            roll -= weight
            if roll < 0 { return slot }
        }
        return .waking
    }

    /// The clips last five seconds; some acts read better played through more than once.
    static func seconds(_ slot: LookSlot) -> Int {
        switch slot {
        case .working: 15
        case .thinking: 10
        case .waking, .celebrate, .idle, .flirt, .show: 5
        }
    }
}
