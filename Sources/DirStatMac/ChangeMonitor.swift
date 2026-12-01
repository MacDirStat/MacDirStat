import Foundation
import CoreServices
final class ChangeMonitor {
    private var stream:FSEventStreamRef?
    private var callback:(([String],Bool)->Void)?
    @discardableResult func start(_ path:String,handler:@escaping([String],Bool)->Void)->Bool {
        stop();callback=handler
        var ctx=FSEventStreamContext(version:0,info:Unmanaged.passUnretained(self).toOpaque(),retain:nil,release:nil,copyDescription:nil)
        let flags=FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagFileEvents)
        guard let s=FSEventStreamCreate(nil,{_,info,n,raw,flags,_ in
            guard let info else{return}
            let monitor=Unmanaged<ChangeMonitor>.fromOpaque(info).takeUnretainedValue()
            let values=unsafeBitCast(raw,to:CFArray.self) as NSArray
            var paths:[String]=[];var full=false
            for i in 0..<n {
                let f=flags[i]
                let invalid=UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagEventIdsWrapped | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount)
                if f & invalid != 0 {full=true}
                if let p=values[i] as? String {paths.append(p)}
            }
            monitor.callback?(paths,full)
        },&ctx,[path] as CFArray,FSEventStreamEventId(kFSEventStreamEventIdSinceNow),0.5,flags) else{return false}
        stream=s;FSEventStreamSetDispatchQueue(s,DispatchQueue.main)
        if FSEventStreamStart(s){return true}
        stop();return false
    }
    func stop(){if let s=stream{FSEventStreamStop(s);FSEventStreamInvalidate(s);FSEventStreamRelease(s)};stream=nil;callback=nil}
    deinit{stop()}
}
