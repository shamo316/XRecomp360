import Foundation
import XRecomp360Core
import Testing

struct PackageQueueTests {
    private let one = URL(filePath: "/games/one.iso"), two = URL(filePath: "/games/two.iso"), three = URL(filePath: "/games/three.iso")

    @Test func takesOneGameAtATimeInOrder() {
        var queue = PackageQueue()
        queue.add([one, two])
        #expect(queue.startNext() == nil, "Nothing runs before Start")
        queue.start()
        let first = queue.startNext()
        #expect(first?.url == one)
        #expect(queue.startNext() == nil, "Only one game runs")
        queue.add([three])
        queue.start()
        queue.finish(first!.id, .failed(AppError(title: "No", explanation: "", suggestion: "")), warnings: ["Look"], log: URL(filePath: "/one.log"))
        #expect(queue.items[0].log == URL(filePath: "/one.log"))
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
        queue.start()
        let first = queue.startNext()!
        queue.add([one])
        #expect(queue.items.count == 2, "It runs already")
        queue.finish(first.id, .cancelled)
        queue.add([one])
        #expect(queue.items.map(\.url) == [two, one], "It gets a new turn at the end")
        #expect(queue.waiting == 1 && queue.chosen == 1, "It needs a new Start")
    }

    @Test func gamesThatAreAddedLaterNeedTheirOwnStart() {
        var queue = PackageQueue()
        queue.add([one])
        queue.start()
        let first = queue.startNext()!
        queue.add([two])
        queue.finish(first.id, .done(URL(filePath: "/one.pkg")))
        #expect(queue.startNext() == nil && queue.canStart)
        queue.start()
        #expect(queue.startNext()?.url == two)
    }

    @Test func aCancelHoldsTheWaitingGamesBackAndATryAgainStartsOnlyItsGame() {
        var queue = PackageQueue()
        queue.add([one, two])
        queue.start()
        let first = queue.startNext()!
        queue.finish(first.id, .cancelled)
        queue.holdBack()
        #expect(queue.waiting == 0 && queue.held == 1 && queue.chosen == 0, "It stays in the queue")
        queue.add([two, three])
        #expect(queue.items.count == 3, "A held game is there already")
        queue.start()
        #expect(queue.waiting == 1 && queue.held == 1, "Start is for the chosen games only")
        queue.remove(queue.items[2].id)
        queue.retry(first.id)
        let again = queue.startNext()
        #expect(again?.url == one)
        #expect(queue.items.map(\.url) == [two, one] && queue.held == 1 && queue.open == 2)
        queue.resume()
        queue.finish(again!.id, .done(URL(filePath: "/one.pkg")))
        #expect(queue.startNext()?.url == two && queue.finished.map(\.url) == [one])
    }

    @Test func keepsTheSwitchesOfAGame() {
        var queue = PackageQueue()
        queue.add([one, two])
        #expect(queue.items[0].switches == .init(holdsAt30: false, showsPS5Buttons: true))
        let switches = PackageQueue.Switches(holdsAt30: true, showsPS5Buttons: false, sharpensPicture: true, smoothsEdges: true)
        queue.set(switches, for: queue.items[0].id)
        queue.start()
        let first = queue.startNext()!
        #expect(first.switches == switches && queue.items[1].switches == .init())
        queue.finish(first.id, .cancelled)
        queue.retry(first.id)
        #expect(queue.items[1].switches == switches)
    }

    @Test func removesWaitingAndFinishedGamesButNotTheRunningOne() {
        var queue = PackageQueue()
        queue.add([one, two, three])
        queue.start()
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

struct GameDiscTests {
    private func disc(_ number: Int, of count: Int = 3, game: String? = "555308B6 1.0", _ name: String = "") -> GameDisc {
        GameDisc(url: URL(filePath: "/games/disc \(number)\(name).iso"), number: number, count: count, game: game, program: "a")
    }

    @Test func joinsTheDiscsOfAGameInTheirOrder() {
        var queue = PackageQueue()
        queue.add([disc(3), GameDisc(url: URL(filePath: "/games/other.iso")), disc(1)])
        #expect(queue.items.map { $0.discs.map(\.number) } == [[1, 3], [1]])
        #expect(queue.items[0].url.lastPathComponent == "disc 1.iso" && queue.items[0].missingDiscs == [2])
        #expect(queue.items[1].missingDiscs.isEmpty)
        queue.add([disc(2)])
        #expect(queue.items[0].missingDiscs.isEmpty && queue.items.count == 2)
    }

    @Test func usesTheSameDiscOnce() {
        var queue = PackageQueue()
        queue.add([disc(1), disc(1, " copy")])
        #expect(queue.items.count == 1 && queue.items[0].discs.count == 1)
        let again = queue.insert(disc(1, " copy"), into: queue.items[0].id)
        #expect(!again)
    }

    @Test func doesNotJoinOtherReleasesOrUnknownGames() {
        var queue = PackageQueue()
        queue.add([disc(1), disc(2, game: "555308B6 2.0", " new"), disc(2, of: 2, " short"), disc(2, game: nil, " odd"), disc(3, game: nil)])
        #expect(queue.items.count == 5)
        let other = queue.insert(disc(2, game: "555308B6 2.0"), into: queue.items[0].id)
        #expect(!other)
    }

    @Test func aTryAgainKeepsTheAnswerAboutAMissingDisc() throws {
        var queue = PackageQueue()
        queue.add([disc(1, of: 2)])
        #expect(!queue.items[0].goesWithoutDiscs && !queue.canStart)
        queue.start()
        #expect(queue.waiting == 0, "Start does not run a game with an open question about a disc")
        queue.goWithoutDiscs(queue.items[0].id)
        queue.start()
        let started = queue.startNext(), item = try #require(started)
        #expect(item.goesWithoutDiscs)
        queue.finish(item.id, .cancelled)
        queue.retry(item.id)
        #expect(queue.items.map(\.goesWithoutDiscs) == [true] && queue.waiting == 1)
        queue.finish(queue.items[0].id, .cancelled)
        queue.add([disc(1, of: 2)])
        #expect(queue.items.map(\.goesWithoutDiscs) == [false], "Chosen anew, so the question comes again")
    }

    @Test func aRunningGameTakesNoMoreDiscsAndATryAgainKeepsThemAll() {
        var queue = PackageQueue()
        queue.add([disc(1, of: 2), disc(2, of: 2)])
        queue.start()
        let first = queue.startNext()!
        queue.add([disc(2, of: 2)])
        #expect(queue.items.count == 1, "It runs already")
        queue.finish(first.id, .cancelled)
        queue.retry(first.id)
        #expect(queue.items.map { $0.discs.map(\.number) } == [[1, 2]] && queue.waiting == 1)
    }

    @Test func readsTheNumbersOfAnExecutable() {
        var info = ProfileAndHintTests.info()
        let url = URL(filePath: "/x")
        info.disc = 2; info.discCount = 2; info.titleID = "555308B6"; info.version = "1.0"
        #expect(GameDisc(url: url, info: info).number == 2 && GameDisc(url: url, info: info).game == "555308B6 1.0")
        info.disc = 0
        #expect(GameDisc(url: url, info: info).count == 1)
        info.disc = nil; info.discCount = nil
        #expect(GameDisc(url: url, info: info).count == 1)
    }
}

struct KeptQueueTests {
    @Test func theQueueComesBackAndWaitsForThePerson() throws {
        func url(_ name: String) -> URL { URL(filePath: "/games/\(name).iso") }
        var queue = PackageQueue()
        queue.add([url("done"), url("failed"), url("running"), url("waiting")])
        queue.add([GameDisc(url: url("two"), number: 2, count: 2, game: "A 1", program: "x")])
        let two = try #require(queue.items.last).id
        queue.goWithoutDiscs(two)
        queue.set(.init(holdsAt30: true, showsPS5Buttons: false, sharpensPicture: true), for: two)
        queue.rename(two, "Second Disc")
        queue.start()
        queue.finish(queue.startNext()!.id, .done(url("pkg")))
        queue.finish(queue.startNext()!.id, .failed(AppError(title: "No", explanation: "", suggestion: "")))
        _ = queue.startNext()
        queue.add([url("chosen")])
        queue.warn(try #require(queue.items.last).id, ["Look"])

        var back = try PackageQueue(kept: queue.kept())
        #expect(back.items.map(\.url) == ["running", "waiting", "two", "chosen"].map(url))
        #expect(back.items.map(\.state) == [.held, .held, .held, .chosen] && back.startNext() == nil, "Nothing starts by itself")
        let kept = back.items[2]
        #expect(kept.name == "Second Disc" && kept.goesWithoutDiscs && kept.switches == .init(holdsAt30: true, showsPS5Buttons: false, sharpensPicture: true) && kept.discs == queue.items.first { $0.id == two }?.discs)
        #expect(back.items[3].warnings == ["Look"])
        #expect(try back.kept() == PackageQueue(kept: back.kept()).kept())
        back.resume()
        #expect(back.startNext()?.url == url("running"))
        #expect(throws: (any Error).self) { try PackageQueue(kept: Data("{".utf8)) }
    }

    /// The test version of v0.6.1 kept the triggers of the DualSense with the switches. They are only set in the game now.
    @Test func aQueueWithTriggersFromATestVersionLoads() throws {
        var queue = PackageQueue()
        queue.add([URL(filePath: "/games/one.iso")])
        let switches = PackageQueue.Switches(holdsAt30: true, sharpensPicture: true)
        queue.set(switches, for: queue.items[0].id)
        let now = String(decoding: try queue.kept(), as: UTF8.self)
        let old = now.replacing(#""holdsAt30":true"#, with: #""holdsAt30":true,"pedals":{"brake":2,"throttle":1,"buzz":3}"#)
        #expect(old != now)
        let back = try PackageQueue(kept: Data(old.utf8))
        #expect(back.items.count == 1 && back.items.first?.switches == switches)
        #expect(!String(decoding: try back.kept(), as: UTF8.self).contains("pedals"))
    }
}
