import Foundation

/// The longest increasing subsequence: how many items of a list kept their
/// relative order, so the ones left out are the fewest that moved.
enum LongestIncreasingSubsequence {

    /// The positions in `values` (distinct numbers) of one longest increasing
    /// subsequence, in order.
    static func positions(in values: [Int]) -> [Int] {
        // tails[n]: position of the smallest end of an increasing subsequence
        // of length n + 1.
        var tails: [Int] = []
        var previous = [Int?](repeating: nil, count: values.count)
        for (position, value) in values.enumerated() {
            var low = 0, high = tails.count
            while low < high {
                let middle = (low + high) / 2
                if values[tails[middle]] < value { low = middle + 1 } else { high = middle }
            }
            previous[position] = low > 0 ? tails[low - 1] : nil
            if low == tails.count { tails.append(position) } else { tails[low] = position }
        }

        var result: [Int] = []
        var current = tails.last
        while let position = current {
            result.append(position)
            current = previous[position]
        }
        return result.reversed()
    }
}
