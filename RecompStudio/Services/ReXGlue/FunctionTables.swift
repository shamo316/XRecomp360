import Foundation

/// ReXGlue puts a table for calls through pointers right behind each executable in the game's memory. With DLL files, that place can hold another
/// executable. This finds free places for such tables.
enum FunctionTables {
    /// The memory that ReXGlue allows for tables, and the unit in which it gives it out.
    private static let end: UInt64 = 0x9000_0000, start: UInt64 = 0x8000_0000, unit: UInt64 = 0x1_0000

    /// The new places by module. A module that is not in the result keeps ReXGlue's place, or has not been read yet.
    static func places(for modules: [GameModule]) -> [Int64: UInt32] {
        let known = modules.compactMap { module in module.info.map { (id: module.id, info: $0) } }
        let images = known.map { UInt64($0.info.loadAddress)..<UInt64($0.info.loadAddress) + UInt64($0.info.imageSize) }
        var tables: [Range<UInt64>] = [], result: [Int64: UInt32] = [:]
        var homeless: [(id: Int64, size: UInt64)] = []
        for (module, image) in zip(known, images) {
            guard let size = size(for: module.info) else { continue }
            let table = image.upperBound..<image.upperBound + size
            if image.upperBound % unit == 0, table.lowerBound >= start, table.upperBound <= end, !(images + tables).contains(where: { $0.overlaps(table) }) { tables.append(table) } else { homeless.append((module.id, size)) }
        }
        for module in homeless {
            // From the top, because games ask for memory from the bottom.
            var top = end
            while top >= start + module.size {
                let table = top - module.size..<top
                guard let hit = (images + tables).filter({ $0.overlaps(table) }).map(\.lowerBound).min() else {
                    tables.append(table)
                    result[module.id] = UInt32(table.lowerBound)
                    break
                }
                top = hit / unit * unit
            }
        }
        return result
    }

    /// Eight bytes for each instruction from the first to the last executable section, and for 64 KB more, as in ReXGlue 0.15.
    private static func size(for info: ExecutableInfo) -> UInt64? {
        let code = info.sections.filter(\.executable)
        guard let first = code.map({ UInt64($0.address) }).min(), let last = code.map({ UInt64($0.address) + UInt64($0.size) }).max() else { return nil }
        return ((last - first + 0x1_0000) * 2 + unit - 1) / unit * unit
    }
}
