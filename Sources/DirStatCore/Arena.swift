import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

// Plain fixed-width records; direct children occupy a contiguous range.
struct CompactRecord: Sendable {
    var logical:Int64=0
    var allocated:Int64=0
    var parent:UInt32=0
    var nameOffset:UInt32=0
    var childStart:UInt32=0
    var childCount:UInt32=0
    var extensionID:UInt32=0
    var nameLength:UInt16=0
    var flags:UInt16=0
    var directory:Bool {flags&1 != 0}
}

final class MappedRecords:@unchecked Sendable {
    let ptr:UnsafeMutableRawPointer
    let length:Int
    let recordBytes:Int
    init?(_ records:[CompactRecord],_ names:[UInt8]) {
        let recordBytes=records.count*MemoryLayout<CompactRecord>.stride
        let total=recordBytes+names.count
        guard total>0 else{return nil}
        var path=Array(FileManager.default.temporaryDirectory.appendingPathComponent("MacDirStat-arena-XXXXXX").path.utf8CString)
        let fd=path.withUnsafeMutableBufferPointer{mkstemp($0.baseAddress!)}
        guard fd>=0 else{return nil}
        // Unlinked immediately: no persistent filename list and no orphan cache on crash.
        _=path.withUnsafeBufferPointer{unlink($0.baseAddress!)}
        defer{close(fd)}
        func writeAll(_ bytes:UnsafeRawBufferPointer)->Bool{
            var offset=0
            while offset<bytes.count {
                let n=write(fd,bytes.baseAddress!.advanced(by:offset),bytes.count-offset)
                if n<0 && errno==EINTR {continue}
                guard n>0 else{return false};offset+=n
            }
            return true
        }
        guard records.withUnsafeBytes({writeAll($0)}),names.withUnsafeBytes({writeAll($0)}) else{return nil}
        guard let mapping=mmap(nil,total,PROT_READ,MAP_SHARED,fd,0),mapping != MAP_FAILED else{return nil}
        self.ptr=mapping;self.length=total;self.recordBytes=recordBytes
    }
    deinit{munmap(ptr,length)}
    func record(_ i:Int)->CompactRecord{ptr.load(fromByteOffset:i*MemoryLayout<CompactRecord>.stride,as:CompactRecord.self)}
    func name(_ r:CompactRecord)->String{
        let p=ptr.advanced(by:recordBytes+Int(r.nameOffset)).assumingMemoryBound(to:UInt8.self)
        return String(decoding:UnsafeBufferPointer(start:p,count:Int(r.nameLength)),as:UTF8.self)
    }
}

final class CompactArena: @unchecked Sendable {
    let rootPath:String
    let extensions:[String]
    let entryCount:Int
    let byteCount:Int
    private let records:[CompactRecord]
    private let names:[UInt8]
    private let mapping:MappedRecords?
    var mapped:Bool{mapping != nil}
    init(rootPath:String,records:[CompactRecord],names:[UInt8],extensions:[String],forceMapping:Bool=false) {
        self.rootPath=rootPath;self.extensions=extensions;entryCount=records.count
        byteCount=records.count*MemoryLayout<CompactRecord>.stride+names.count
        let values=try? FileManager.default.temporaryDirectory.resourceValues(forKeys:[.volumeAvailableCapacityKey])
        let available=values?.volumeAvailableCapacity ?? 0
        let budget=min(512*1024*1024,max(0,available/8))
        let shouldMap=forceMapping || (byteCount>=32*1024*1024 && byteCount<=budget && available>512*1024*1024)
        if shouldMap,let m=MappedRecords(records,names){mapping=m;self.records=[];self.names=[]}
        else{mapping=nil;self.records=records;self.names=names}
    }
    func record(_ id:UInt32)->CompactRecord{mapping?.record(Int(id)) ?? records[Int(id)]}
    func name(_ id:UInt32)->String{
        let r=record(id)
        if let mapping{return mapping.name(r)}
        let a=Int(r.nameOffset),b=a+Int(r.nameLength)
        return String(decoding:names[a..<b],as:UTF8.self)
    }
    func path(_ id:UInt32)->String {
        if id==0{return rootPath}
        var i=id,parts:[String]=[]
        while i != 0 {parts.append(name(i));i=record(i).parent}
        return (rootPath=="/" ? "/":rootPath+"/")+parts.reversed().joined(separator:"/")
    }
}

struct LegacyNode:Sendable {
    let path:String
    let name:String
    let directory:Bool
    let logical:Int64
    let allocated:Int64
    let children:[Node]
    let ext:String
}
final class TypeOverrideStore: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [UInt32: String] = [:]
    func value(for index: UInt32) -> String? {
        lock.lock(); defer { lock.unlock() }
        return values[index]
    }
    func set(_ value: String, for index: UInt32) {
        lock.lock(); values[index] = value; lock.unlock()
    }
}

final class NodeStorage:Sendable {
    let arena:CompactArena?
    let legacy:LegacyNode?
    let typeOverrides = TypeOverrideStore()
    init(arena:CompactArena){self.arena=arena;legacy=nil}
    init(legacy:LegacyNode){arena=nil;self.legacy=legacy}
}
public struct NodeIdentity:Hashable,Sendable {
    let storage:ObjectIdentifier
    let index:UInt32
}
public struct Node:Identifiable,Sendable {
    private let storage:NodeStorage
    private let ordinal:UInt32
    init(storage:NodeStorage,ordinal:UInt32){self.storage=storage;self.ordinal=ordinal}
    public var identity:NodeIdentity{NodeIdentity(storage:ObjectIdentifier(storage),index:ordinal)}
    public var id:String{storage.arena?.path(ordinal) ?? storage.legacy!.path}
    public var name:String{storage.arena?.name(ordinal) ?? storage.legacy!.name}
    public var directory:Bool{storage.arena?.record(ordinal).directory ?? storage.legacy!.directory}
    public var logical:Int64{storage.arena?.record(ordinal).logical ?? storage.legacy!.logical}
    public var allocated:Int64{storage.arena?.record(ordinal).allocated ?? storage.legacy!.allocated}
    public var typeKey:String{
        let base: String
        if let a=storage.arena{base=a.extensions[Int(a.record(ordinal).extensionID)]}
        else {base=storage.legacy!.ext}
        if FileType.needsIdentification(base), let override=storage.typeOverrides.value(for:ordinal){return override}
        return base
    }
    func setTypeKeyOverride(_ value:String) {
        storage.typeOverrides.set(value, for: ordinal)
    }
    // Classification keys and literal filename suffixes are distinct for
    // contextual categories; exact ext: searches must still find these files.
    public var ext:String{
        return Node.fileExtension(name)
    }
    public var childCount:Int{storage.arena.map{Int($0.record(ordinal).childCount)} ?? storage.legacy!.children.count}
    public func child(at i:Int)->Node{
        if let a=storage.arena{let r=a.record(ordinal);precondition(i>=0&&i<Int(r.childCount));return Node(storage:storage,ordinal:r.childStart+UInt32(i))}
        return storage.legacy!.children[i]
    }
    public var children:[Node]{(0..<childCount).map{child(at:$0)}}
    public var url:URL{URL(fileURLWithPath:id,isDirectory:directory)}
    public func bytes(_ mode:SizeMode)->Int64{mode == .logical ? logical:allocated}
    public var compactMetadataBytes:Int?{storage.arena?.byteCount}
    public var usesDiskBackedMetadata:Bool{storage.arena?.mapped ?? false}
    public init(parentPath:String,name:String,directory:Bool,logical:Int64,allocated:Int64,children:[Node]=[],typeKey:String?=nil) {
        let path=parentPath.isEmpty ? name:(parentPath=="/" ? "/"+name:parentPath+"/"+name)
        storage=NodeStorage(legacy:LegacyNode(path:path,name:name,directory:directory,logical:logical,allocated:allocated,children:children,ext:directory ? "":(typeKey ?? FileType.classify(name:name,parent:parentPath,mode:0,logical:logical))))
        ordinal=0
    }
    public init(url:URL,directory:Bool,logical:Int64,allocated:Int64,children:[Node]=[]) {
        let path=url.path
        self.init(parentPath:path=="/" ? "":url.deletingLastPathComponent().path,name:path=="/" ? "/":url.lastPathComponent,directory:directory,logical:logical,allocated:allocated,children:children)
    }
    static func fileExtension(_ name:String)->String{
        guard let dot=name.lastIndex(of:"."),dot != name.startIndex else{return ""}
        return String(name[name.index(after:dot)...]).lowercased()
    }
    public func files()->[Node]{
        var result:[Node]=[]
        func walk(_ n:Node){if n.directory{for i in 0..<n.childCount{walk(n.child(at:i))}}else{result.append(n)}}
        walk(self);return result
    }
}

final class ArenaBuilder {
    let rootPath:String
    var records:[CompactRecord]=[]
    var names:[UInt8]=[]
    var extensions:[String]=[""]
    var extensionMap:[String:UInt32]=["":0]
    var failed=false
    init(root:URL){rootPath=root.path;_ = append(parent:0,name:root.path=="/" ? "/":root.lastPathComponent,directory:true,logical:0,allocated:0,ext:"")}
    @discardableResult func append(parent:UInt32,name:String,directory:Bool,logical:Int64,allocated:Int64,ext:String)->UInt32?{
        let length=name.utf8.count
        guard records.count<Int(UInt32.max),names.count<=Int(UInt32.max)-length,length<=Int(UInt16.max) else{failed=true;return nil}
        let extID:UInt32
        if let e=extensionMap[ext]{extID=e}else{extID=UInt32(extensions.count);extensions.append(ext);extensionMap[ext]=extID}
        let id=UInt32(records.count)
        records.append(CompactRecord(logical:logical,allocated:allocated,parent:parent,nameOffset:UInt32(names.count),childStart:0,childCount:0,extensionID:extID,nameLength:UInt16(length),flags:directory ? 1:0))
        names.append(contentsOf:name.utf8)
        return id
    }
    func setChildren(_ parent:UInt32,start:Int,count:Int){records[Int(parent)].childStart=UInt32(start);records[Int(parent)].childCount=UInt32(count)}
    func finalize(cancelled:()->Bool={false},forceMapping:Bool=false)throws->Node{
        if failed{throw CocoaError(.fileReadTooLarge)}
        for i in records.indices.reversed(){
            if i%4096==0 && cancelled(){throw CancellationError()}
            if i>0{let p=Int(records[i].parent);let l=records[i].logical,a=records[i].allocated;records[p].logical+=l;records[p].allocated+=a}
        }
        let arena=CompactArena(rootPath:rootPath,records:records,names:names,extensions:extensions,forceMapping:forceMapping)
        return Node(storage:NodeStorage(arena:arena),ordinal:0)
    }
    static func compact(_ root:Node,cancelled:()->Bool={false})throws->Node{
        let builder=ArenaBuilder(root:root.url)
        func copy(_ n:Node,_ id:UInt32)throws{
            if cancelled(){throw CancellationError()}
            let start=builder.records.count
            for i in 0..<n.childCount{
                let c=n.child(at:i)
                guard builder.append(parent:id,name:c.name,directory:c.directory,logical:c.directory ? 0:c.logical,allocated:c.directory ? 0:c.allocated,ext:c.typeKey) != nil else{throw CocoaError(.fileReadTooLarge)}
            }
            builder.setChildren(id,start:start,count:n.childCount)
            for i in 0..<n.childCount{let c=n.child(at:i);if c.directory{try copy(c,UInt32(start+i))}}
        }
        try copy(root,0);return try builder.finalize(cancelled:cancelled)
    }
}
