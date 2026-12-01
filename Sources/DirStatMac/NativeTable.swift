import AppKit
import SwiftUI
import DirStatCore

struct FileRow: Identifiable { let node: Node; let depth: Int; var id: String { node.id } }
struct RowSnapshot {
    let rows:[FileRow]; let version:UUID
    init(_ rows:[FileRow]) { self.rows=rows; version=UUID() }
}

// NSOutlineView owns indentation, disclosure controls, keyboard navigation,
// range selection, noncontiguous selection, and accessibility.
final class OutlineItem:NSObject {
    let node:Node
    init(_ node:Node){self.node=node}
}
final class FileOutline:NSOutlineView {
    var deleteSelection:(()->Void)?
    override func keyDown(with event:NSEvent) {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command),
           event.keyCode==51 || event.keyCode==117 {
            deleteSelection?();return
        }
        super.keyDown(with:event)
    }
    override func menu(for event:NSEvent)->NSMenu? {
        let row=row(at:convert(event.locationInWindow,from:nil))
        guard row>=0 else{return nil}
        if !selectedRowIndexes.contains(row){selectRowIndexes(IndexSet(integer:row),byExtendingSelection:false)}
        return super.menu(for:event)
    }
}
struct NativeFileTable:NSViewRepresentable {
    let snapshot:RowSnapshot?
    let root:Node
    let mode:SizeMode
    let expanded:Set<String>
    let selected:[Node]
    let canTrash:Bool
    var onSelect:([Node])->Void
    var onExpansion:(Set<String>)->Void
    var onOpen:([Node])->Void
    var onTrash:([Node])->Void
    func makeCoordinator()->Coordinator {Coordinator(self)}
    func makeNSView(context:Context)->NSScrollView {
        let scroll=NSScrollView()
        let outline=FileOutline()
        outline.rowHeight=24
        outline.intercellSpacing=NSSize(width:4,height:1)
        outline.usesAlternatingRowBackgroundColors=true
        outline.allowsMultipleSelection=true
        outline.allowsEmptySelection=true
        outline.allowsColumnReordering=true
        outline.allowsColumnResizing=true
        outline.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outline.indentationPerLevel=17
        for (id,title,width) in [("name","Name",300.0),("size","Size",105.0),("share","Share",75.0),("location","Location",220.0)] {
            let column=NSTableColumn(identifier:NSUserInterfaceItemIdentifier(id));column.title=title;column.width=width
            column.minWidth=id=="name" ? 120:65
            column.isHidden=id=="location" && snapshot==nil
            column.sortDescriptorPrototype=NSSortDescriptor(key:id,ascending:id=="name")
            outline.addTableColumn(column)
            if id=="name"{outline.outlineTableColumn=column}
        }
        outline.sortDescriptors=[NSSortDescriptor(key:"size",ascending:false)]
        outline.delegate=context.coordinator;outline.dataSource=context.coordinator
        outline.target=context.coordinator;outline.doubleAction=#selector(Coordinator.doubleClick(_:))
        let menu=NSMenu()
        menu.addItem(withTitle:"Show in Finder",action:#selector(Coordinator.reveal(_:)),keyEquivalent:"")
        menu.addItem(.separator())
        menu.addItem(withTitle:"Move to Trash",action:#selector(Coordinator.trash(_:)),keyEquivalent:"")
        for item in menu.items{item.target=context.coordinator}
        outline.menu=menu
        outline.deleteSelection={[weak c=context.coordinator] in c?.trash(nil)}
        scroll.documentView=outline;scroll.hasVerticalScroller=true;scroll.hasHorizontalScroller=true
        scroll.autohidesScrollers=true
        context.coordinator.outline=outline
        context.coordinator.update(self,force:true)
        return scroll
    }
    func updateNSView(_ scroll:NSScrollView,context:Context) {context.coordinator.update(self)}
    final class Coordinator:NSObject,NSOutlineViewDataSource,NSOutlineViewDelegate,NSMenuItemValidation {
        var parent:NativeFileTable
        weak var outline:FileOutline?
        private var rootIdentity:NodeIdentity?
        private var version:UUID?
        private var sizeMode:SizeMode?
        private var lastExpansion=Set<String>()
        private var lastSelected=Set<NodeIdentity>()
        private var updating=false
        private var childrenCache:[NodeIdentity:[OutlineItem]]=[:]
        private var top:[OutlineItem]=[]
        init(_ parent:NativeFileTable){self.parent=parent}
        private func sorted(_ nodes:[Node])->[OutlineItem] {
            let sort=parent.snapshot==nil ? outline?.sortDescriptors.first:nil
            let key=sort?.key ?? "size",asc=sort?.ascending ?? false
            return nodes.sorted {a,b in
                if key=="name" {
                    let cmp=a.name.localizedStandardCompare(b.name)
                    if cmp != .orderedSame{return asc ? cmp == .orderedAscending:cmp == .orderedDescending}
                } else {
                    let x=a.bytes(parent.mode),y=b.bytes(parent.mode)
                    if x != y{return asc ? x<y:x>y}
                }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }.map(OutlineItem.init)
        }
        private func children(_ item:OutlineItem?)->[OutlineItem] {
            guard let item else{return top}
            if let cached=childrenCache[item.node.identity]{return cached}
            let list=sorted(item.node.children)
            childrenCache[item.node.identity]=list
            return list
        }
        private func rebuild() {
            childrenCache.removeAll(keepingCapacity:false)
            top=parent.snapshot.map{$0.rows.map{OutlineItem($0.node)}} ?? sorted(parent.root.children)
            outline?.reloadData()
            lastExpansion=[]
            applyExpansion(parent.expanded)
        }
        private func applyExpansion(_ desired:Set<String>) {
            guard let outline,parent.snapshot==nil else{return}
            // Collapse before expanding. Reopen only requested branches, including treemap ancestors.
            for row in (0..<outline.numberOfRows).reversed() {
                guard row<outline.numberOfRows,let item=outline.item(atRow:row) as? OutlineItem else{continue}
                if outline.isItemExpanded(item),!desired.contains(item.node.id){outline.collapseItem(item,collapseChildren:true);childrenCache.removeValue(forKey:item.node.identity)}
            }
            var row=0
            while row<outline.numberOfRows {
                if let item=outline.item(atRow:row) as? OutlineItem,item.node.directory,desired.contains(item.node.id),!outline.isItemExpanded(item){outline.expandItem(item)}
                row+=1
            }
            lastExpansion=desired
        }
        private func applySelection(scroll:Bool) {
            guard let outline else{return}
            let wanted=Set(parent.selected.map(\.identity))
            var indices=IndexSet()
            if !wanted.isEmpty {
                for row in 0..<outline.numberOfRows {
                    if let item=outline.item(atRow:row) as? OutlineItem,wanted.contains(item.node.identity){indices.insert(row);if indices.count==wanted.count{break}}
                }
            }
            if outline.selectedRowIndexes != indices{outline.selectRowIndexes(indices,byExtendingSelection:false)}
            if scroll,indices.count==1,let row=indices.first{outline.scrollRowToVisible(row)}
            lastSelected=wanted
        }
        func update(_ value:NativeFileTable,force:Bool=false) {
            let changed=force || rootIdentity != value.root.identity || version != value.snapshot?.version || sizeMode != value.mode
            parent=value
            guard outline != nil else{return}
            updating=true;defer{updating=false}
            if changed {
                if let outline {
                    for column in outline.tableColumns {
                        let key=column.identifier.rawValue
                        column.sortDescriptorPrototype=value.snapshot==nil && key != "location" ? NSSortDescriptor(key:key,ascending:key=="name"):nil
                        if key=="location"{column.isHidden=value.snapshot==nil}
                    }
                    if value.snapshot != nil{outline.sortDescriptors=[]}
                    else if outline.sortDescriptors.isEmpty{outline.sortDescriptors=[NSSortDescriptor(key:"size",ascending:false)]}
                }
                rootIdentity=value.root.identity;version=value.snapshot?.version;sizeMode=value.mode
                rebuild()
            } else if lastExpansion != value.expanded {applyExpansion(value.expanded)}
            let ids=Set(value.selected.map(\.identity))
            if changed || ids != lastSelected {applySelection(scroll:!changed)}
        }
        func outlineView(_ outlineView:NSOutlineView,numberOfChildrenOfItem item:Any?)->Int {
            if let item=item as? OutlineItem{return parent.snapshot==nil ? item.node.childCount:0}
            return top.count
        }
        func outlineView(_ outlineView:NSOutlineView,child index:Int,ofItem item:Any?)->Any {children(item as? OutlineItem)[index]}
        func outlineView(_ outlineView:NSOutlineView,isItemExpandable item:Any)->Bool {
            guard parent.snapshot==nil,let item=item as? OutlineItem else{return false}
            return item.node.directory && item.node.childCount>0
        }
        func outlineView(_ outlineView:NSOutlineView,viewFor tableColumn:NSTableColumn?,item:Any)->NSView? {
            guard let item=item as? OutlineItem,let col=tableColumn else{return nil}
            let n=item.node,identifier=col.identifier
            if identifier.rawValue=="name" {
                let cell:NSTableCellView
                if let old=outlineView.makeView(withIdentifier:identifier,owner:self) as? NSTableCellView {cell=old}
                else {
                    cell=NSTableCellView();cell.identifier=identifier
                    let icon=NSImageView();icon.translatesAutoresizingMaskIntoConstraints=false
                    icon.imageScaling = .scaleProportionallyDown
                    let label=NSTextField(labelWithString:"");label.translatesAutoresizingMaskIntoConstraints=false
                    label.lineBreakMode = .byTruncatingMiddle;label.font=NSFont.systemFont(ofSize:12)
                    cell.addSubview(icon);cell.addSubview(label);cell.imageView=icon;cell.textField=label
                    NSLayoutConstraint.activate([icon.leadingAnchor.constraint(equalTo:cell.leadingAnchor,constant:2),icon.centerYAnchor.constraint(equalTo:cell.centerYAnchor),icon.widthAnchor.constraint(equalToConstant:17),icon.heightAnchor.constraint(equalToConstant:17),label.leadingAnchor.constraint(equalTo:icon.trailingAnchor,constant:5),label.trailingAnchor.constraint(equalTo:cell.trailingAnchor,constant:-2),label.centerYAnchor.constraint(equalTo:cell.centerYAnchor)])
                }
                cell.textField?.stringValue=n.name
                cell.imageView?.image=NSImage(systemSymbolName:n.directory ? "folder.fill":"doc",accessibilityDescription:nil)
                cell.imageView?.contentTintColor=n.directory ? .systemBlue:.secondaryLabelColor
                cell.toolTip=n.id
                return cell
            }
            let label:NSTextField
            if let old=outlineView.makeView(withIdentifier:identifier,owner:self) as? NSTextField{label=old}
            else{label=NSTextField(labelWithString:"");label.identifier=identifier;label.font=NSFont.monospacedDigitSystemFont(ofSize:12,weight:.regular);label.alignment = .right}
            if identifier.rawValue=="size"{label.stringValue=ByteCountFormatter.string(fromByteCount:n.bytes(parent.mode),countStyle:.file)}
            else if identifier.rawValue=="location"{label.alignment = .left;label.lineBreakMode = .byTruncatingMiddle;let path=n.url.deletingLastPathComponent().path;let prefix=parent.root.id=="/" ? "/":parent.root.id+"/";label.stringValue=path==parent.root.id ? parent.root.name:(path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)):path);label.toolTip=path}
            else{let total=parent.root.bytes(parent.mode);label.stringValue=total>0 ? String(format:"%.1f%%",Double(n.bytes(parent.mode))*100/Double(total)):"—"}
            return label
        }
        func selectedNodes()->[Node] {
            guard let outline else{return []}
            return outline.selectedRowIndexes.compactMap{(outline.item(atRow:$0) as? OutlineItem)?.node}
        }
        func outlineViewSelectionDidChange(_ notification:Notification) {
            guard !updating else{return}
            let nodes=selectedNodes();lastSelected=Set(nodes.map(\.identity));parent.onSelect(nodes)
        }
        private func expansionChanged(_ notification:Notification,open:Bool) {
            guard !updating,let item=notification.userInfo?["NSObject"] as? OutlineItem else{return}
            var next=lastExpansion
            if open{next.insert(item.node.id)}
            else{let path=item.node.id;next=Set(next.filter{$0 != path && !$0.hasPrefix(path+"/")})}
            lastExpansion=next
            parent.onExpansion(next)
        }
        func outlineViewItemDidExpand(_ notification:Notification){expansionChanged(notification,open:true)}
        func outlineViewItemDidCollapse(_ notification:Notification){expansionChanged(notification,open:false)}
        func outlineView(_ outlineView:NSOutlineView,sortDescriptorsDidChange oldDescriptors:[NSSortDescriptor]){
            guard !updating,parent.snapshot==nil else{return}
            updating=true;defer{updating=false};rebuild();applySelection(scroll:false)
        }
        @objc func doubleClick(_ sender:NSOutlineView) {
            guard sender.clickedRow>=0,let item=sender.item(atRow:sender.clickedRow) as? OutlineItem else{return}
            if item.node.directory && parent.snapshot==nil {
                if sender.isItemExpanded(item){sender.collapseItem(item)}else{sender.expandItem(item)}
            }else{parent.onOpen([item.node])}
        }
        @objc func reveal(_ sender:Any?){let nodes=selectedNodes();if !nodes.isEmpty{parent.onOpen(nodes)}}
        @objc func trash(_ sender:Any?){let nodes=selectedNodes();if parent.canTrash && !nodes.isEmpty{parent.onTrash(nodes)}}
        func validateMenuItem(_ menuItem:NSMenuItem)->Bool{
            if menuItem.action==#selector(trash(_:)){return parent.canTrash && !selectedNodes().isEmpty}
            return !selectedNodes().isEmpty
        }
    }
}
