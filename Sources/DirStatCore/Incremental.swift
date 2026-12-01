import Foundation
import CMacScan
public enum Reconciliation {
    // Only use partial results where the previous and replacement scan have complete
    // coverage and no hard links. Cross-directory hardlinks require global accounting.
    public static func update(_ old:ScanResult, changed:[String], cancelled:@escaping()->Bool={false}, progress:@escaping(Int)->Void={_ in}) throws -> ScanResult? {
        guard old.issues.isEmpty,old.skippedMounts==0,!old.hasHardLinks,old.root.directory else{return nil}
        let root=old.root.id
        // Clone reference counts may change outside the changed subtree.
        guard root.withCString({ms_is_apfs($0) == 0}) else{return nil}
        let prefix=root=="/" ? "/":root+"/"
        var names=Set<String>()
        for path in changed {
            guard path != root,path.hasPrefix(prefix),let first=path.dropFirst(prefix.count).split(separator:"/").first else{return nil}
            names.insert(String(first))
        }
        guard !names.isEmpty,names.count<=16 else{return nil}
        var children=old.root.children
        var count=old.fileCount
        func fileCount(_ node:Node)->Int {node.directory ? node.children.reduce(0){$0+fileCount($1)}:1}
        for name in names {
            if cancelled(){throw CancellationError()}
            guard let i=children.firstIndex(where:{$0.name==name && $0.directory}) else{return nil}
            let existing=children[i]
            // A top-level change or disappearing/replaced directory is reconciled by full scan.
            if changed.contains(existing.id){return nil}
            let next=try Scanner.scan(existing.url,cancelled:cancelled,progress:progress)
            guard next.root.directory,next.issues.isEmpty,next.skippedMounts==0,!next.hasHardLinks else{return nil}
            count += next.fileCount-fileCount(existing)
            children[i]=next.root
        }
        let rootNode=Node(url:old.root.url,directory:true,logical:children.reduce(0){$0+$1.logical},allocated:children.reduce(0){$0+$1.allocated},children:children)
        let compact=try ArenaBuilder.compact(rootNode,cancelled:cancelled)
        return ScanResult(root:compact,issues:[],fileCount:count,skippedMounts:0)
    }
}


// The filesystem-reported exclusive data allocation is not a guarantee of
// actual free space after moving to Trash, or of a whole directory's reclaimability.
public enum StorageAccounting {
    public static func exclusiveBytes(for node:Node)->Int64? {
        guard !node.directory else{return nil}
        let bytes=node.id.withCString{ms_private_size($0)}
        return bytes>=0 ? bytes:nil
    }
}
