import Foundation
import os

/// The last lines of a tool's output, for error details.
final class LineTail: Sendable {
    private let lines = OSAllocatedUnfairLock<[String]>(initialState: [])
    private let limit: Int

    init(limit: Int = 40) { self.limit = limit }

    func add(_ line: String) {
        lines.withLock {
            $0.append(line)
            if $0.count > limit { $0.removeFirst() }
        }
    }

    var text: String { lines.withLock { $0.joined(separator: "\n") } }
}
