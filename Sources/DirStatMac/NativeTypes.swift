import AppKit
import SwiftUI
import DirStatCore

struct NativeTypesTable:NSViewRepresentable {
    let stats:[ExtensionStat]
    let rareMembers:[ExtensionStat]
    let selection:Set<String>
    let total:Int64
    let palette:TypeColors
    var onSelect:(Set<String>)->Void

    func makeCoordinator()->Coordinator {Coordinator(self)}
    func makeNSView(context:Context)->NSScrollView {
        let scroll=NSScrollView()
        let table=NSTableView()
        table.rowHeight=24
        table.usesAlternatingRowBackgroundColors=true
        table.allowsMultipleSelection=true
        table.allowsEmptySelection=true
        table.allowsColumnReordering=true
        table.allowsColumnResizing=true
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        for (id,title,width) in [("type","Type",110.0),("size","Size",88.0),("files","Files",66.0),("share","Share",62.0)] {
            let c=NSTableColumn(identifier:NSUserInterfaceItemIdentifier(id));c.title=title;c.width=width;c.minWidth=id=="type" ? 70:52
            c.sortDescriptorPrototype=NSSortDescriptor(key:id,ascending:id=="type")
            table.addTableColumn(c)
        }
        table.sortDescriptors=[NSSortDescriptor(key:"size",ascending:false)]
        table.delegate=context.coordinator;table.dataSource=context.coordinator
        table.target=context.coordinator;table.doubleAction=#selector(Coordinator.toggleGroup(_:))
        scroll.documentView=table;scroll.hasVerticalScroller=true;scroll.hasHorizontalScroller=true;scroll.autohidesScrollers=true
        context.coordinator.table=table
        context.coordinator.update(self,force:true)
        return scroll
    }
    func updateNSView(_ scroll:NSScrollView,context:Context){context.coordinator.update(self)}
    final class Coordinator:NSObject,NSTableViewDataSource,NSTableViewDelegate {
        var parent:NativeTypesTable
        weak var table:NSTableView?
        private var source:[ExtensionStat]=[]
        private(set) var rows:[ExtensionStat]=[]
        private var updating=false
        private var expanded=false
        private var memberKeys:Set<String>=[]
        @objc func toggleGroup(_ sender:NSTableView) {
            guard rows.indices.contains(sender.clickedRow),rows[sender.clickedRow].ext==TypeGrouping.other else{return}
            expanded.toggle();updating=true;defer{updating=false};reload();applySelection()
        }
        init(_ p:NativeTypesTable){parent=p}
        private func reload() {
            guard let table else{return}
            let sort=table.sortDescriptors.first
            let key=sort?.key ?? "size",ascending=sort?.ascending ?? false
            rows=source.sorted{a,b in
                switch key {
                case "type":
                    let cmp=FileType.label(a.ext).localizedStandardCompare(FileType.label(b.ext))
                    if cmp != .orderedSame{return ascending ? cmp == .orderedAscending:cmp == .orderedDescending}
                case "files":
                    if a.count != b.count{return ascending ? a.count<b.count:a.count>b.count}
                default:
                    if a.bytes != b.bytes{return ascending ? a.bytes<b.bytes:a.bytes>b.bytes}
                }
                return a.ext.localizedStandardCompare(b.ext) == .orderedAscending
            }
            if expanded,let i=rows.firstIndex(where:{$0.ext==TypeGrouping.other}) {
                rows.insert(contentsOf:parent.rareMembers,at:i+1)
            }
            table.reloadData()
        }
        private func applySelection() {
            guard let table else{return}
            let indices=IndexSet(rows.indices.filter{parent.selection.contains(rows[$0].ext)})
            if indices != table.selectedRowIndexes {table.selectRowIndexes(indices,byExtendingSelection:false)}
        }
        func update(_ value:NativeTypesTable,force:Bool=false) {
            let changed=force || parent.rareMembers.count != value.rareMembers.count || !zip(parent.rareMembers,value.rareMembers).allSatisfy{$0.ext==$1.ext && $0.bytes==$1.bytes && $0.count==$1.count} || parent.palette != value.palette || source.count != value.stats.count || parent.total != value.total || !zip(source,value.stats).allSatisfy{$0.ext==$1.ext && $0.bytes==$1.bytes && $0.count==$1.count}
            parent=value
            if changed {memberKeys=Set(value.rareMembers.map(\.ext))}
            updating=true;defer{updating=false}
            if changed{source=value.stats;reload()}
            applySelection()
        }
        func numberOfRows(in tableView:NSTableView)->Int {rows.count}
        func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int)->NSView? {
            guard row>=0,row<rows.count,let column=tableColumn else{return nil}
            let stat=rows[row],id=column.identifier
            if id.rawValue=="type" {
                let cell:NSTableCellView
                if let old=tableView.makeView(withIdentifier:id,owner:self) as? NSTableCellView{cell=old}
                else {
                    cell=NSTableCellView();cell.identifier=id
                    let swatch=NSImageView();swatch.translatesAutoresizingMaskIntoConstraints=false
                    swatch.image=NSImage(systemSymbolName:"square.fill",accessibilityDescription:nil)
                    let label=NSTextField(labelWithString:"");label.translatesAutoresizingMaskIntoConstraints=false;label.font=NSFont.systemFont(ofSize:12);label.lineBreakMode = .byTruncatingTail
                    cell.addSubview(swatch);cell.addSubview(label);cell.imageView=swatch;cell.textField=label
                    NSLayoutConstraint.activate([swatch.leadingAnchor.constraint(equalTo:cell.leadingAnchor,constant:3),swatch.centerYAnchor.constraint(equalTo:cell.centerYAnchor),swatch.widthAnchor.constraint(equalToConstant:13),swatch.heightAnchor.constraint(equalToConstant:13),label.leadingAnchor.constraint(equalTo:swatch.trailingAnchor,constant:5),label.trailingAnchor.constraint(equalTo:cell.trailingAnchor,constant:-2),label.centerYAnchor.constraint(equalTo:cell.centerYAnchor)])
                }
                cell.imageView?.contentTintColor=NSColor(MacDirStatPalette.color(at:parent.palette.index(for:stat.ext)))
                cell.textField?.stringValue=stat.ext==TypeGrouping.other ? (expanded ? "▾ " : "▸ ")+FileType.label(stat.ext) : (expanded && memberKeys.contains(stat.ext) ? "    "+FileType.label(stat.ext) : FileType.label(stat.ext))
                cell.toolTip=FileType.description(stat.ext)
                return cell
            }
            let label:NSTextField
            if let old=tableView.makeView(withIdentifier:id,owner:self) as? NSTextField{label=old}
            else{label=NSTextField(labelWithString:"");label.identifier=id;label.alignment = .right;label.font=NSFont.monospacedDigitSystemFont(ofSize:12,weight:.regular)}
            switch id.rawValue {
            case "size":label.stringValue=ByteCountFormatter.string(fromByteCount:stat.bytes,countStyle:.file)
            case "files":label.stringValue=stat.count.formatted()
            default:label.stringValue=parent.total>0 ? String(format:"%.1f%%",100*Double(stat.bytes)/Double(parent.total)):"—"
            }
            return label
        }
        func tableViewSelectionDidChange(_ notification:Notification){
            guard !updating,let table else{return}
            parent.onSelect(Set(table.selectedRowIndexes.compactMap{$0<rows.count ? rows[$0].ext:nil}))
        }
        func tableView(_ tableView:NSTableView,sortDescriptorsDidChange oldDescriptors:[NSSortDescriptor]){
            guard !updating else{return}
            updating=true;defer{updating=false};reload();applySelection()
        }
    }
}

struct NativePathBar:NSViewRepresentable {
    let url:URL
    var onReveal:(URL)->Void
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeNSView(context:Context)->NSPathControl{
        let view=NSPathControl()
        view.pathStyle = .standard
        view.controlSize = .small
        view.target=context.coordinator
        view.action=#selector(Coordinator.clicked(_:))
        view.toolTip="Click a path component to show it in Finder"
        view.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        return view
    }
    func updateNSView(_ view:NSPathControl,context:Context){context.coordinator.parent=self;if view.url != url{view.url=url}}
    final class Coordinator:NSObject {
        var parent:NativePathBar
        init(_ p:NativePathBar){parent=p}
        @objc func clicked(_ sender:NSPathControl){if let url=sender.clickedPathItem?.url{parent.onReveal(url)}}
    }
}
