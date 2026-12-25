import Foundation
import RecompStudioCore
import Testing

struct PackageQueueTests {
    private let one = URL(filePath: "/games/one.iso"), two = URL(filePath: "/games/two.iso"), three = URL(filePath: "/games/three.iso")

    @Test func takesOneGameAtATimeInOrder() {
        var queue = PackageQueue()
        queue.add([one, two])
        let first = queue.startNext()
        #expect(first?.url == one)
        #expect(queue.startNext() == nil, "Only one game runs")
        queue.add([three])
        queue.finish(first!.id, .failed(AppError(title: "No", explanation: "", suggestion: "")), warnings: ["Look"])
        #expect(queue.items[0].warnings == ["Look"])
        let second = queue.startNext()
        #expect(second?.url == two, "A failed game does not stop the others")
        queue.finish(second!.id, .done(URL(filePath: "/two.pkg")))
        #expect(queue.startNext()?.url == three)
    }

    @Test func addsAGameOnceUntilItHasEnded() {
        var queue = PackageQueue()
        queue.add([one, two, one])
        #expect(queue.items.map(\.url) == [one, two])
        let first = queue.startNext()!
        queue.add([one])
        #expect(queue.items.count == 2, "It runs already")
        queue.finish(first.id, .cancelled)
        queue.add([one])
        #expect(queue.items.map(\.url) == [two, one], "It gets a new turn at the end")
        #expect(queue.waiting == 2)
    }

    @Test func removesWaitingAndFinishedGamesButNotTheRunningOne() {
        var queue = PackageQueue()
        queue.add([one, two, three])
        let first = queue.startNext()!
        queue.remove(first.id)
        queue.remove(queue.items[1].id)
        #expect(queue.items.map(\.url) == [one, three])
        queue.finish(first.id, .done(URL(filePath: "/one.pkg")))
        #expect(queue.hasFinished)
        queue.removeFinished()
        #expect(queue.items.map(\.url) == [three])
    }
}
