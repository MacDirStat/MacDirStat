import Foundation
import Darwin
import DirStatCore

enum TrashActionError: LocalizedError {
    case outsideScan, changed, unsupported
    var errorDescription: String? {
        switch self {
        case .outsideScan: return "The scan root itself or an item outside the scanned folder cannot be moved to Trash."
        case .changed: return "This item has been replaced or changed type since confirmation. Refresh the scan and select it again."
        case .unsupported: return "The selected path is no longer a regular file or directory."
        }
    }
}
struct TrashRequest: Sendable {
    let url: URL
    let root: URL
    private let device: dev_t
    private let inode: ino_t
    private let birthSeconds: Int
    private let birthNanoseconds: Int
    private let kind: mode_t
    private static func metadata(_ url: URL) throws -> stat {
        var value = stat()
        guard lstat(url.path, &value) == 0 else {
            let code = errno
            throw NSError(domain:NSPOSIXErrorDomain,code:Int(code),userInfo:[NSFilePathErrorKey:url.path])
        }
        return value
    }
    private static func validatePath(_ url:URL,root:URL) throws {
        let base=root.standardizedFileURL.resolvingSymlinksInPath().path
        let original=url.standardizedFileURL
        let parent=original.deletingLastPathComponent().resolvingSymlinksInPath()
        let path=parent.appendingPathComponent(original.lastPathComponent).path
        let prefix=base=="/" ? "/":base+"/"
        guard path != base,path.hasPrefix(prefix) else {throw TrashActionError.outsideScan}
    }
    init(url:URL,root:URL,directory:Bool)throws{
        try Self.validatePath(url,root:root)
        let s=try Self.metadata(url)
        let actual=s.st_mode & mode_t(S_IFMT)
        guard actual == (directory ? mode_t(S_IFDIR):mode_t(S_IFREG)) else{throw TrashActionError.unsupported}
        self.url=url;self.root=root;self.device=s.st_dev;self.inode=s.st_ino
        self.birthSeconds=s.st_birthtimespec.tv_sec;self.birthNanoseconds=s.st_birthtimespec.tv_nsec;self.kind=actual
    }
    func validate()throws{
        try Self.validatePath(url,root:root)
        let s=try Self.metadata(url)
        guard s.st_dev==device,s.st_ino==inode,s.st_birthtimespec.tv_sec==birthSeconds,
              s.st_birthtimespec.tv_nsec==birthNanoseconds,(s.st_mode & mode_t(S_IFMT))==kind else{throw TrashActionError.changed}
    }
    func moveToTrash()throws {
        try validate()
        try FileManager.default.trashItem(at:url,resultingItemURL:nil)
    }
}

struct TrashBatch: Sendable {
    let root:URL
    let requests:[TrashRequest]
    init(nodes:[Node],root:URL)throws{
        self.root=root
        let sorted=nodes.sorted{$0.id.count<$1.id.count}
        var covered=Set<String>(),selected:[TrashRequest]=[]
        for node in sorted {
            let path=node.id
            var ancestor=node.url.deletingLastPathComponent()
            var skip=covered.contains(path)
            while !skip && ancestor.path != "/" {
                if covered.contains(ancestor.path){skip=true;break}
                let next=ancestor.deletingLastPathComponent()
                if next==ancestor{break};ancestor=next
            }
            if skip{continue}
            selected.append(try TrashRequest(url:node.url,root:root,directory:node.directory))
            covered.insert(path)
        }
        requests=selected
    }
    var confirmationText:String{
        let paths=requests.prefix(6).map{$0.url.path}.joined(separator:"\n")
        let rest=requests.count>6 ? "\n…and \(requests.count-6) more":""
        return "\(requests.count) item(s)\n"+paths+rest+"\n\nSelected descendants of selected folders are included only once. Items move to macOS Trash, not permanent deletion."
    }
    func moveToTrash()->(moved:Int,failures:[String]){
        // Check every target before starting so a stale entry cannot trigger a partial batch.
        for request in requests{
            do{try request.validate()}catch{return (0,[request.url.lastPathComponent+": "+error.localizedDescription])}
        }
        var moved=0,failures:[String]=[]
        for request in requests {
            do{try request.moveToTrash();moved+=1}
            catch{failures.append(request.url.lastPathComponent+": "+error.localizedDescription)}
        }
        return (moved,failures)
    }
}
