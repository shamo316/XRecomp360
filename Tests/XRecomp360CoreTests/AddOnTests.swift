import Foundation
import Testing
@testable import XRecomp360Core

/// A made-up package with the header and the list of files that the app reads. There is no game data in it.
enum TestAddOn {
    static func package(_ name: String = "Example Pack", title: UInt32 = 0x1122_3344, kind: UInt32 = 2, form: UInt32 = 0, files: [String] = ["readme.txt"]) -> Data {
        var data = Data(count: 0xB000 + 3 * 0x1000)
        func put(_ offset: Int, _ bytes: [UInt8]) { data.replaceSubrange(offset..<offset + bytes.count, with: bytes) }
        func number(_ value: UInt32) -> [UInt8] { withUnsafeBytes(of: value.bigEndian, Array.init) }
        put(0, Array("LIVE".utf8))
        put(0x340, number(0xAD0E))
        put(0x344, number(kind))
        put(0x360, number(title))
        put(0x379, [0x24, 0, 1, 1, 0, 0, 0, 0])
        put(0x395, number(2))
        put(0x3A9, number(form))
        put(0x411, name.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] })
        // One table of checksums comes before the first block, which holds the list.
        for (index, file) in files.enumerated() {
            put(0xC000 + 64 * index, Array(file.utf8))
            put(0xC000 + 64 * index + 0x28, [UInt8(file.utf8.count)])
        }
        return data
    }
}

struct AddOnTests {
    let sandbox: Sandbox
    init() throws { sandbox = try Sandbox() }

    @Test func readsWhatAnAddOnSaysAboutItself() throws {
        let file = try sandbox.file("a/00000002/ABC", TestAddOn.package("Example  Pack \u{e9}"))
        let addOn = try #require(try AddOnReader.read(file))
        #expect(addOn == GameAddOn(url: file, titleID: "11223344", name: "Example Pack \u{e9}", byteCount: 0xE000))
        #expect(AddOnReader.programs(in: addOn).isEmpty)
        let nameless = try #require(try AddOnReader.read(sandbox.file("NAMELESS", TestAddOn.package(""))))
        #expect(nameless.name == "NAMELESS")
        let code = try #require(try AddOnReader.read(sandbox.file("CODE", TestAddOn.package(files: ["a.bin", "Extra.XEX", "more.dll"]))))
        #expect(AddOnReader.programs(in: code) == ["Extra.XEX", "more.dll"])
    }

    @Test func leavesOutWhatAGameCouldNotUse() throws {
        #expect(try AddOnReader.read(sandbox.file("save", TestAddOn.package(kind: 1))) == nil)
        #expect(try AddOnReader.read(sandbox.file("text", "text")) == nil)
        func title(_ name: String, _ data: Data) throws -> String? {
            let file = try sandbox.file(name, data)
            do { _ = try AddOnReader.read(file) } catch { return (error as? AppError)?.title }
            return nil
        }
        #expect(try title("half", TestAddOn.package().prefix(0xC800)) == "“Example Pack” is not complete")
        #expect(try title("parts", TestAddOn.package(form: 1)) == "“Example Pack” has a form that the app cannot use")
        #expect(try title(String(repeating: "A", count: 43), TestAddOn.package()) == "The file name of “Example Pack” is too long")
        #expect(try title(String(repeating: "A", count: 42), TestAddOn.package()) == nil)
    }

    @Test func looksThroughFolders() throws {
        try sandbox.file("dlc/00000002/B", TestAddOn.package("Two"))
        try sandbox.file("dlc/00000002/A", TestAddOn.package("One"))
        try sandbox.file("dlc/00000002/.DS_Store", "x")
        try sandbox.file("dlc/notes.txt", "x")
        try sandbox.file("dlc/copy/a", TestAddOn.package("One again"))
        try sandbox.file("dlc/half", TestAddOn.package("Half").prefix(0xC800))
        let found = AddOnReader.find(in: [sandbox.url("dlc")])
        #expect(found.addOns.map(\.name) == ["One", "Two"], "Two files of one name cannot be in one folder")
        #expect(found.problems.map(\.title) == ["“Half” is not complete"])
        #expect(AddOnReader.find(in: [sandbox.url("dlc/notes.txt")]).problems.map(\.title) == ["“notes.txt” is not an add-on"])
        #expect(AddOnReader.isAddOn(sandbox.url("dlc/half")) && !AddOnReader.isAddOn(sandbox.url("dlc/notes.txt")))
    }

    @Test func theQueueKeepsAddOnsWithTheirGame() throws {
        func addOn(_ name: String, _ title: String = "11223344") -> GameAddOn { GameAddOn(url: URL(filePath: "/dlc/\(name)"), titleID: title, name: name, byteCount: 1) }
        var queue = PackageQueue()
        queue.add([GameDisc(url: URL(filePath: "/one.iso"), game: "11223344 1.0"), GameDisc(url: URL(filePath: "/unread.iso"))])
        let (one, unread) = (queue.items[0].id, queue.items[1].id)
        #expect(queue.add([addOn("A"), addOn("B"), addOn("C", "55667788")], to: one) == [addOn("C", "55667788")])
        #expect(queue.add([addOn("A")], to: one).isEmpty)
        #expect(queue.items[0].addOns.map(\.name) == ["A", "B"])
        #expect(queue.add([addOn("C", "55667788")], to: unread).isEmpty, "It is checked when the package is made")
        #expect(try PackageQueue(kept: queue.kept()).items.map(\.addOns) == queue.items.map(\.addOns))
        queue.removeAddOn("A", from: one)
        queue.start()
        queue.finish(queue.startNext()!.id, .cancelled)
        queue.retry(one)
        #expect(queue.items.last?.addOns.map(\.name) == ["B"], "Try Again keeps them")
        // As a queue from version 0.5.9 was kept.
        let old = Data(#"[{"discs":[{"count":1,"number":1,"url":"file:///one.iso"}],"goesWithoutDiscs":false,"isChosen":true,"name":"One","switches":{"holdsAt30":false,"showsPS5Buttons":true},"warnings":[]}]"#.utf8)
        #expect(try PackageQueue(kept: old).items.map(\.addOns) == [[]])
        #expect(try PackageQueue(kept: old).items.map(\.switches) == [.init()], "It had fewer switches")
    }
}
