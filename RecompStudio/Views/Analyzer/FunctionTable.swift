import AppKit
import RecompStudioCore
import SwiftUI

/// The function list as an AppKit table. A SwiftUI table compares all rows on every change, which is slow for tens of thousands of functions.
struct FunctionTable: NSViewRepresentable {
    private struct Column {
        let key: FunctionSort.Key
        let title: String
        let width: CGFloat
        var isMonospaced = false
        let text: @MainActor (FunctionEntry) -> String
    }

    let rows: [FunctionEntry]
    let version: Int
    let module: String
    @Binding var sort: FunctionSort
    @Binding var selection: UInt32?

    private static let columns: [Column] = [
        Column(key: .address, title: "Address", width: 92, isMonospaced: true) { $0.function.address.hexAddress },
        Column(key: .name, title: "Name", width: 190) { $0.function.name },
        Column(key: .status, title: "Status", width: 140) { $0.primary.title },
        Column(key: .size, title: "Size", width: 80) { $0.function.byteCount.map { "\($0) bytes" } ?? "Not known" },
        Column(key: .problem, title: "Problem", width: 220) { $0.problems.joined(separator: ". ") },
        Column(key: .imports, title: "Console Functions", width: 180) { $0.function.imports.joined(separator: ", ") },
        Column(key: .compatibility, title: "Compatibility", width: 130) { $0.importStatus == .notUsed ? "No direct calls" : $0.importStatus.title },
        Column(key: .implementation, title: "Own Code", width: 120) { $0.hook.map { "\($0.file.lastPathComponent):\($0.line)" } ?? "" },
    ]

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView()
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 22
        table.usesAutomaticRowHeights = false
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = true
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.style = .fullWidth
        for item in Self.columns {
            let column = NSTableColumn(identifier: .init(item.key.rawValue))
            column.title = item.title
            column.width = item.width
            column.minWidth = 50
            column.sortDescriptorPrototype = NSSortDescriptor(key: item.key.rawValue, ascending: true)
            table.addTableColumn(column)
        }
        let module = NSTableColumn(identifier: .init("module"))
        module.title = "Module"
        module.width = 90
        table.addTableColumn(module)
        table.sortDescriptors = [NSSortDescriptor(key: sort.key.rawValue, ascending: sort.ascending)]
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.setAccessibilityIdentifier("analyzer.functions")
        table.setAccessibilityLabel("Functions")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? NSTableView else { return }
        let coordinator = context.coordinator
        let reload = coordinator.parent.version != version || !coordinator.hasLoaded
        coordinator.parent = self
        coordinator.isUpdating = true
        defer { coordinator.isUpdating = false }
        if reload {
            coordinator.hasLoaded = true
            table.reloadData()
        }
        let row = selection.flatMap { address in rows.firstIndex { $0.id == address } } ?? -1
        if table.selectedRow != row {
            if row < 0 { table.deselectAll(nil) } else {
                table.selectRowIndexes([row], byExtendingSelection: false)
                table.scrollRowToVisible(row)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var parent: FunctionTable
        var isUpdating = false
        var hasLoaded = false

        init(_ parent: FunctionTable) { self.parent = parent }

        func numberOfRows(in tableView: NSTableView) -> Int { parent.rows.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn, parent.rows.indices.contains(row) else { return nil }
            let entry = parent.rows[row], column = FunctionTable.columns.first { $0.key.rawValue == tableColumn.identifier.rawValue }
            let cell = tableView.makeView(withIdentifier: tableColumn.identifier, owner: nil) as? NSTableCellView ?? makeCell(tableColumn.identifier, monospaced: column?.isMonospaced == true)
            let text = column?.text(entry) ?? parent.module
            cell.textField?.stringValue = text
            cell.toolTip = text.count > 20 ? text : nil
            cell.textField?.textColor = if column?.key == .status { color(entry.primary) } else { .labelColor }
            return cell
        }

        private func color(_ status: FunctionStatus) -> NSColor {
            switch status {
            case .failed: .systemRed
            case .needsImplementation: .systemOrange
            case .tested: .systemGreen
            default: .labelColor
            }
        }

        private func makeCell(_ id: NSUserInterfaceItemIdentifier, monospaced: Bool) -> NSTableCellView {
            let cell = NSTableCellView(), field = NSTextField(labelWithString: "")
            cell.identifier = id
            field.lineBreakMode = .byTruncatingTail
            field.font = monospaced ? .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular) : .systemFont(ofSize: NSFont.systemFontSize)
            field.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(field)
            cell.textField = field
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2), field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !isUpdating, let first = tableView.sortDescriptors.first, let key = first.key.flatMap(FunctionSort.Key.init(rawValue:)) else { return }
            parent.sort = FunctionSort(key, ascending: first.ascending)
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isUpdating, let table = notification.object as? NSTableView else { return }
            parent.selection = parent.rows.indices.contains(table.selectedRow) ? parent.rows[table.selectedRow].id : nil
        }
    }
}
