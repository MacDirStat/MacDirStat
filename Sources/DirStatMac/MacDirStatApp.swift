#if os(macOS)
import SwiftUI
import AppKit
import DirStatCore

private func human(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
enum MacDirStatPalette {
    static let colorCount=TypeColors.hex.count
    static func color(at index:Int)->Color {
        let hex=TypeColors.hex[index]
        return Color(.sRGB,red:Double((hex>>16)&255)/255,green:Double((hex>>8)&255)/255,blue:Double(hex&255)/255,opacity:1)
    }
}
private final class PreviousScan: @unchecked Sendable { var value:ScanResult?; init(_ value:ScanResult?){self.value=value} }
private final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock(); private var value = false
    func cancel() { lock.lock(); value = true; lock.unlock() }
    func cancelled() -> Bool { lock.lock(); defer { lock.unlock() }; return value }
}
private final class MacDirStatDelegate: NSObject, NSApplicationDelegate {
    private var onboardingFinished = false
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in IconAppearance.shared.restore() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let args = ProcessInfo.processInfo.arguments
            let automated = args.contains("--audit-output") || args.contains("--scan-path") || args.contains("--benchmark")
            self.onboardingFinished = true
            if !automated && !args.contains("--preview-support") { UpdateCoordinator.shared.start() }
            if args.contains("--preview-support") { SupportCoordinator.shared.show() }
        }
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        guard onboardingFinished else { return }
        SupportCoordinator.shared.inviteIfEligible()
    }
}
@main struct MacDirStatApp: App {
    @NSApplicationDelegateAdaptor(MacDirStatDelegate.self) private var appDelegate
    var body: some Scene {
        WindowGroup(Bundle.main.bundleIdentifier == "local.dirstat.mac.dev" ? "MacDirStat Dev" : "MacDirStat") { ContentView().frame(minWidth: 900, minHeight: 620) }
            .defaultSize(width: 1250, height: 850)
            .windowToolbarStyle(.unified)
            .commands { MacDirStatCommands() }
        Settings { MacDirStatSettings() }
        Window("About MacDirStat",id:"macdirstat-about") { MacDirStatAboutView() }
            .windowResizability(.contentSize)
        Window("MacDirStat Help", id: "macdirstat-help") { MacDirStatHelpView() }
            .defaultSize(width: 760, height: 520)
            .windowToolbarStyle(.unified)
    }
}
struct ContentView: View {
    private static let scanQueue = DispatchQueue(label:"macdirstat.scan.lifecycle",qos:.userInitiated)
    private static let typeQueue = DispatchQueue(label:"macdirstat.type-identification",qos:.utility)
    @State private var result: ScanResult?
    @State private var showScanNotes=false
    @State private var activeScanRoots:[URL]=[]
    @State private var didHandleLaunch=false
    @State private var index: FileIndex?
    @State private var searchRows = RowSnapshot([])
    @State private var page = 0
    @State private var totalMatches = 0
    @State private var monitor = ChangeMonitor()
    @State private var monitoredPath:String?
    @State private var dirtyPaths=Set<String>()
    @State private var dirtyFull=false
    @State private var watching=false
    @State private var autoRefresh=true
    @State private var refreshToken:CancelFlag?
    private let pageSize=500
    private var filtered:Bool {listMode=="Largest" || !query.isEmpty || !selectedTypes.isEmpty}
    private var stale:Bool {dirtyFull || !dirtyPaths.isEmpty}
    @State private var searchToken: CancelFlag?
    @State private var generation = UUID()
    @State private var typeColors=TypeColors()
    @State private var searching = false
    private let mode: SizeMode = .allocated
    @State private var volumeCapacity: VolumeScanCapacity?
    @State private var expanded: Set<String> = []
    @State private var selectedNodes:[Node]=[]
    private var selected:Node? { selectedNodes.count==1 ? selectedNodes.first:nil }
    @State private var selectedTypes:Set<String>=[]
    @State private var identifyingTypes=false
    @State private var typeProcessed=0
    @State private var typeTotal=0
    @State private var typeIdentified=0
    @State private var showTypes=true
    @State private var showTreemap=true
    @State private var showSearchHelp=false
    @State private var query = ""
    @State private var listMode = "Folders"
    @State private var running = false
    @State private var updateViewID = UUID()
    @State private var counter = 0
    @State private var expectedFiles: Int?
    @State private var preparingResults = false
    @State private var estimatedFraction=0.0
    @State private var scanFailure:String?
    @State private var scanPermissionFailure=false
    private static let scanHistoryKey = "MacDirStat.scanHistory"
    private var scanFraction:Double { preparingResults ? 0.96 : min(0.94,estimatedFraction) }
    private var scanProgressText:String {
        let percentage=Int(scanFraction*100)
        if preparingResults{return "Preparing results · 96% · \(counter.formatted()) files"}
        return "~\(percentage)% · \(counter.formatted()) files"
    }
    private func scanProgressBar(width:CGFloat)->some View {
        ProgressView(value:scanFraction).progressViewStyle(.linear)
            .frame(width:width).accessibilityLabel("Estimated scan progress").accessibilityValue(scanProgressText)
    }
    @State private var token: CancelFlag?
    @State private var status = "Choose a folder to start."
    @State private var confirmTrash = false
    @State private var trashTarget:TrashBatch?
    @State private var trashInProgress=false
    @State private var trashNotice:String?
    private var stats: [ExtensionStat] { index?.groupedStats(mode) ?? [] }
    var body: some View {
        VStack(spacing:0) {
            if let root=result?.root {
                scanHeader(root)
                Divider()
                if showTreemap {
                    VSplitView {
                        browserPane(root).frame(minHeight:210)
                        mapPane(root)
                    }
                }else{browserPane(root)}
            }else{startPane()}
            if (running && result != nil) || (!running && result == nil && status != "Choose a folder to start.") || trashInProgress || trashNotice != nil || !selectedNodes.isEmpty || scanFailure != nil {
                Divider()
                footer()
            }
        }
        .navigationTitle(result?.root.name ?? "MacDirStat")
        .toolbar {nativeToolbar()}
        .searchable(text:$query,placement:.toolbar,prompt:"Search files")
        .sheet(isPresented:$showSearchHelp){
            VStack(alignment:.leading,spacing:14){
                Text("Search files").font(.title2.bold())
                Text("Search by filename or path. Combine terms to narrow results.")
                Grid(alignment:.leading,horizontalSpacing:22,verticalSpacing:10){
                    GridRow{Text("extension").foregroundStyle(.secondary);Text("ext:zip").monospaced()}
                    GridRow{Text("larger than").foregroundStyle(.secondary);Text("size:>1GB").monospaced()}
                    GridRow{Text("smaller than").foregroundStyle(.secondary);Text("size:<500MB").monospaced()}
                    GridRow{Text("combined").foregroundStyle(.secondary);Text("backup ext:zip").monospaced()}
                }
                HStack{Spacer();Button("Done"){showSearchHelp=false}.keyboardShortcut(.defaultAction)}
            }.padding(24).frame(minWidth:390)
        }
        .sheet(isPresented:$showScanNotes) {
            if let r=result { ScanNotesView(result:r,onDone:{showScanNotes=false}) }
        }
        .onAppear {
            guard !didHandleLaunch else{return};didHandleLaunch=true
            let args=ProcessInfo.processInfo.arguments
            if let i=args.firstIndex(of:"--scan-path"),i+1<args.count{scan(URL(fileURLWithPath:args[i+1]))}
        }
        .onChange(of:selectedNodes.count) { _ in queueRefresh() }
        .onChange(of: query) { _ in scheduleSearch() }
        .onChange(of: selectedTypes) { _ in scheduleSearch() }
        .onChange(of: listMode) { _ in scheduleSearch() }
        .onChange(of:autoRefresh) { _ in queueRefresh() }
        .onChange(of:confirmTrash) { _ in queueRefresh(); updateBusyState() }
        .onChange(of:running) { _ in updateBusyState() }
        .onChange(of:trashInProgress) { _ in updateBusyState() }
        .onChange(of:identifyingTypes) { _ in updateBusyState() }
        .onDisappear { monitor.stop();refreshToken?.cancel();token?.cancel();searchToken?.cancel();UpdateCoordinator.shared.setBusy(updateViewID,false) }
         .alert("Move selected items to Trash?", isPresented: $confirmTrash, presenting:trashTarget) { request in
            Button("Cancel", role:.cancel) {trashTarget=nil;queueRefresh()}
            Button("Move to Trash",role:.destructive){trash(request)}
        } message: {request in Text(request.confirmationText)}


    }
    private func updateBusyState() { UpdateCoordinator.shared.setBusy(updateViewID, running || trashInProgress || confirmTrash || identifyingTypes) }
    private func directoryPane(_ root: Node) -> some View {
        VStack(spacing:0) {
            HStack {
                Picker("",selection:$listMode){Text("Folders").tag("Folders");Text("Largest Files").tag("Largest")}.pickerStyle(.segmented).frame(width:210)
                Spacer()
                if !selectedTypes.isEmpty {Button("Clear types"){selectedTypes=[]}}
                if searching {ProgressView().controlSize(.small)}
                if filtered && !searching {
                    Text("Largest first").font(.caption).foregroundStyle(.secondary)
                    Button{page=max(0,page-1);scheduleSearch(reset:false)}label:{Image(systemName:"chevron.left")}.disabled(page==0)
                    Text(totalMatches==0 ? "0 matches":"\(page*pageSize+1)–\(min((page+1)*pageSize,totalMatches)) of \(totalMatches)").font(.caption).monospacedDigit()
                    Button{page+=1;scheduleSearch(reset:false)}label:{Image(systemName:"chevron.right")}.disabled((page+1)*pageSize>=totalMatches)
                }
            }.padding(8)
            NativeFileTable(snapshot:filtered ? searchRows:nil,root:root,mode:mode,expanded:expanded,selected:selectedNodes,canTrash:!running && !trashInProgress && !confirmTrash,onSelect:{selectedNodes=$0},onExpansion:{expanded=$0},onOpen:{nodes in NSWorkspace.shared.activateFileViewerSelecting(nodes.map(\.url))},onTrash:{requestTrash($0)})
        }.frame(minWidth:460)
    }
    private func browserPane(_ root:Node)->some View {
        HSplitView{
            directoryPane(root)
            if showTypes{typePane(root)}
        }
    }
    private func typePane(_ root:Node) -> some View {
        VStack(alignment:.leading,spacing:0){
            HStack {
                Label("File Types",systemImage:"doc.on.doc").font(.headline)
                Spacer()
                if identifyingTypes && typeTotal > 0 {
                ProgressView(value:Double(typeProcessed),total:Double(typeTotal))
                    .progressViewStyle(.linear).controlSize(.small).frame(width:72)
                Text("\(typeProcessed.formatted()) / \(typeTotal.formatted())")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    .help("Automatically inspecting unknown local files in the background. \(typeIdentified.formatted()) files identified so far. The scan is complete and remains usable.")
            }
                if !selectedTypes.isEmpty{
                    Button("Clear"){selectedTypes=[]}.controlSize(.small)
                }
            }.padding(.horizontal,12).padding(.vertical,8)
            NativeTypesTable(stats:stats,rareMembers:index?.rareMembers(mode) ?? [],selection:selectedTypes,total:root.bytes(mode),palette:typeColors,onSelect:{selectedTypes=$0})
            HStack{
                Text(selectedTypes.isEmpty ? "\(stats.count.formatted()) types":"\(selectedTypes.count) types selected").foregroundStyle(.secondary)
                Spacer()
                Text(index?.rareMembers(mode).isEmpty == false ? "Double-click Other to expand" : "⌘-click to select multiple").foregroundStyle(.tertiary)
            }.font(.caption).padding(8)
        }.frame(minWidth:300,idealWidth:370)
    }
    private func mapPane(_ root:Node)->some View {
        VStack(alignment:.leading,spacing:0){
            HStack{
                Label("Treemap",systemImage:"chart.treemap").font(.headline)
                Spacer(minLength:4)
            }.padding(8)
            MapView(root:root,mode:mode,selected:selected,selectedTypes:index?.rawKeys(for:selectedTypes,mode:mode) ?? [],generation:generation,palette:typeColors){n in
                selectedNodes=[n];selectedTypes=[];query="";listMode="Folders"
                var u=n.url.deletingLastPathComponent()
                while u.path != "/" && (u.path==root.id || u.path.hasPrefix(root.id+"/")){
                    expanded.insert(u.path);let parent=u.deletingLastPathComponent();if parent==u{break};u=parent
                }
                expanded.insert(root.id)
            }.padding(.horizontal,8).padding(.bottom,8)
        }.frame(minHeight:230)
    }
    private var dataURL:URL{
        let data=URL(fileURLWithPath:"/System/Volumes/Data",isDirectory:true)
        return FileManager.default.fileExists(atPath:data.path) ? data:URL(fileURLWithPath:"/")
    }
    private var startupVolumeName:String{
        (try? URL(fileURLWithPath:"/").resourceValues(forKeys:[.volumeLocalizedNameKey]).volumeLocalizedName) ?? "Startup Disk"
    }
    private var mountedVolumes:[URL]{
        (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys:[.volumeLocalizedNameKey],options:[.skipHiddenVolumes]) ?? []).filter{$0.path != "/" && $0.path != dataURL.path}
    }
    private var scanDestinations:some View{
        Group{
            Button{choose()}label:{Label("Choose Folder…",systemImage:"folder")}.keyboardShortcut("o")
            Divider()
            Button{scan(FileManager.default.homeDirectoryForCurrentUser)}label:{Label("Home Folder",systemImage:"house")}
            Button{chooseKnown(.downloadsDirectory)}label:{Label("Downloads",systemImage:"arrow.down.circle")}
            Button{chooseKnown(.documentDirectory)}label:{Label("Documents",systemImage:"doc")}
            Button{chooseKnown(.applicationDirectory,domain:.localDomainMask)}label:{Label("Applications",systemImage:"square.grid.2x2")}
            Button{chooseKnown(.desktopDirectory)}label:{Label("Desktop",systemImage:"desktopcomputer")}
            Divider()
            Button{scan(dataURL)}label:{Label("\(startupVolumeName) — User Data",systemImage:"internaldrive")}
                .help("Scan the writable startup disk: applications, user files and system data. Excludes the sealed system volume.")
            if !mountedVolumes.isEmpty{
                Menu("Other Volumes"){
                    ForEach(mountedVolumes,id:\.path){url in
                        Button{scan(url)}label:{Label((try? url.resourceValues(forKeys:[.volumeLocalizedNameKey]).volumeLocalizedName) ?? url.lastPathComponent,systemImage:"externaldrive")}
                    }
                }
            }
        }
    }
    private func chooseKnown(_ directory:FileManager.SearchPathDirectory,domain:FileManager.SearchPathDomainMask = .userDomainMask){
        if let url=FileManager.default.urls(for:directory,in:domain).first{scan(url)}
    }
    @ToolbarContentBuilder private func nativeToolbar()->some ToolbarContent{
        ToolbarItem(placement:.navigation){
            Menu{scanDestinations}label:{Label("Scan Folders",systemImage:"folder")}
                .accessibilityLabel("Scan Folder").help("Choose folders, common locations or a disk").disabled(trashInProgress)
        }
        ToolbarItemGroup(placement:.automatic){
            Button{if !activeScanRoots.isEmpty{scan(activeScanRoots,keepWatch:true)}}label:{Label("Refresh",systemImage:"arrow.clockwise")}
                .disabled(result==nil || running || trashInProgress).help("Refresh the current scan").keyboardShortcut("r")
            if running{
                Button{token?.cancel()}label:{Label("Cancel Scan",systemImage:"xmark.circle")}.help("Cancel the current scan")
            }
            Menu{
                Toggle("Show File Types",isOn:$showTypes)
                Toggle("Show Treemap",isOn:$showTreemap)
                Divider()
                Toggle("Live Refresh",isOn:$autoRefresh).disabled(!watching)
                Button("Scan Details…"){showScanNotes=true}.disabled(result==nil || running)
                Button("Search Help"){showSearchHelp=true}
            }label:{Label("View Options",systemImage:"slider.horizontal.3")}.help("Panels and live refresh")
            Button{NSWorkspace.shared.activateFileViewerSelecting(selectedNodes.map(\.url))}label:{Label("Show in Finder",systemImage:"arrow.up.forward.app")}
                .disabled(selectedNodes.isEmpty).help("Show selected items in Finder")
            Button{requestTrash(selectedNodes)}label:{Label("Trash",systemImage:"trash")}
                .disabled(selectedNodes.isEmpty || running || trashInProgress).help("Move selected items to Trash")
        }
    }
    private func startPane()->some View{
        VStack(spacing:20){
            Spacer()
            VStack(spacing:8){
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width:64,height:64)
                    .accessibilityHidden(true)
                if !running {
                    Text("MacDirStat").font(.system(size:25,weight:.semibold))
                    Text("A free, open-source disk usage analyzer for macOS.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            if running{
                Text("Scanning…").font(.title2.weight(.semibold))
                scanProgressBar(width:340)
                Text(scanProgressText).monospacedDigit().foregroundStyle(.secondary)
                Button("Cancel Scan"){token?.cancel()}
            }else{
                VStack(spacing:13){
                    HStack(spacing:10){
                        Button{choose()}label:{Label("Choose Folders…",systemImage:"folder")}
                            .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                        Button{scan(dataURL)}label:{Label("Scan Startup Disk",systemImage:"internaldrive")}
                    }.controlSize(.large)
                    HStack(spacing:16){
                        Button("Home"){scan(FileManager.default.homeDirectoryForCurrentUser)}
                        Button("Applications"){chooseKnown(.applicationDirectory,domain:.localDomainMask)}
                        Button("Documents"){chooseKnown(.documentDirectory)}
                        Button("Downloads"){chooseKnown(.downloadsDirectory)}
                    }.buttonStyle(.link).font(.subheadline)
                }
            }
            Spacer()
        }.frame(maxWidth:.infinity,maxHeight:.infinity).padding(24)
    }
    private func scanHeader(_ root:Node)->some View{
        HStack(spacing:16){
            NativePathBar(url:root.url,onReveal:{NSWorkspace.shared.activateFileViewerSelecting([$0])}).frame(height:24)
            Spacer()
            Text("\(result?.fileCount.formatted() ?? "0") files").foregroundStyle(.secondary)
            Divider().frame(height:18)
            Text(human(root.bytes(mode))).fontWeight(.semibold).monospacedDigit()
            Text("estimated usage").foregroundStyle(.secondary)
                .help((activeScanRoots.count>1 ? "Only the selected folders are included; unselected siblings are not scanned. Hard links shared between separate selected roots can be counted more than once. " : "") + "Shared APFS clones are apportioned. \(result?.permissionExclusions ?? 0) entries were denied during scanning; this is not a Full Disk Access status check. \(result?.skippedMounts ?? 0) other-volume entries skipped. Partial clones and snapshots may affect accuracy.")
            if let capacity=volumeCapacity {
                Divider().frame(height:18)
                Text(human(capacity.available)+" free of "+human(capacity.total)).foregroundStyle(.secondary)
                    .help("Whole-volume capacity reported by macOS. Scanned usage is an estimate and may exclude snapshots, inaccessible files and filesystem overhead.")
            }
            if let r=result,!running {
                Button {showScanNotes=true} label: {
                    Image(systemName:r.unexpectedIssueCount>0 ? "exclamationmark.triangle" : "info.circle")
                        .font(.system(size:14))
                        .foregroundStyle(r.unexpectedIssueCount>0 ? Color.orange : Color.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Scan Details")
                .help(ScanNotesView.summary(r))
            }
        }.font(.caption).padding(.horizontal,14).padding(.vertical,8)
    }
    private func footer() -> some View {
        HStack {
            if running {
                scanProgressBar(width:160)
                Text(scanProgressText).monospacedDigit().foregroundStyle(.secondary)
            } else if let failure=scanFailure {
                Label(failure,systemImage:"exclamationmark.circle").foregroundStyle(.secondary).lineLimit(1)
                if scanPermissionFailure {
                    Text("For access to protected locations, see Settings → Full Disk Access.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            } else if trashInProgress || trashNotice != nil || result == nil {
                Text(trashInProgress ? "Moving to Trash…" : trashNotice ?? status).lineLimit(1).help(trashNotice ?? status)
            }
            Spacer()
            if !selectedNodes.isEmpty {
                if let n=selected {
                    Text(n.id).lineLimit(1).truncationMode(.middle).help(n.id)
                } else {
                    Text("\(selectedNodes.count) selected")
                }

            }
        }.font(.caption).padding(9)
    }
    private func choose() {
        let panel = NSOpenPanel()
        panel.title = "Choose Folders to Scan"
        panel.message = "Select one or more folders. Only the selected folders and their contents will be scanned."
        panel.prompt = "Scan Selected Folders"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        if panel.runModal() == .OK, !panel.urls.isEmpty { scan(panel.urls) }
    }
    private func scheduleSearch(reset:Bool=true) {
        searchToken?.cancel()
        if reset{page=0}
        guard let index,filtered else {searchRows=RowSnapshot([]);searching=false;totalMatches=0;return}
        let flag=CancelFlag();searchToken=flag;searching=true
        let q=query,e=index.rawKeys(for:selectedTypes,mode:mode),m=mode,offset=page*pageSize
        searchRows=RowSnapshot([]);selectedNodes=[]
        let delay = q.isEmpty ? 0.0:(index.count<100000 ? 0.035:0.12)
        DispatchQueue.global(qos:.userInitiated).asyncAfter(deadline:.now()+delay){
            guard !flag.cancelled() else{return}
            let result=index.queryPage(q,ext:nil,mode:m,offset:offset,limit:pageSize,selectedTypeKeys:e,cancelled:{flag.cancelled()})
            let rows=RowSnapshot(result.nodes.map{FileRow(node:$0,depth:0)})
            DispatchQueue.main.async{guard searchToken === flag,!flag.cancelled() else{return};searchRows=rows;totalMatches=result.total;searching=false}
        }
    }
    private func beginWatch(_ url:URL) {
        refreshToken?.cancel();dirtyPaths=[];dirtyFull=false;monitoredPath=url.standardizedFileURL.path
        let broad=monitoredPath=="/System/Volumes/Data" || monitoredPath=="/" || monitoredPath==FileManager.default.homeDirectoryForCurrentUser.path
        autoRefresh = !broad
        watching=monitor.start(monitoredPath!){paths,full in
            if full{dirtyFull=true}
            if !dirtyFull{dirtyPaths.formUnion(paths);if dirtyPaths.count>512{dirtyFull=true;dirtyPaths=[]}}
            queueRefresh()
        }
    }
    private func queueRefresh() {
        refreshToken?.cancel()
        guard autoRefresh,stale,selectedNodes.isEmpty,!running,!confirmTrash,!trashInProgress,result != nil else{return}
        let flag=CancelFlag();refreshToken=flag
        DispatchQueue.main.asyncAfter(deadline:.now()+1.5){
            guard !flag.cancelled(),refreshToken === flag,autoRefresh,stale,selectedNodes.isEmpty,!running,!confirmTrash,!trashInProgress else{return}
            scan(activeScanRoots,keepWatch:true,incremental:true)
        }
    }
    private func auditRecord(_ line:String) {
        let args=ProcessInfo.processInfo.arguments
        guard let i=args.firstIndex(of:"--audit-output"),i+1<args.count else{return}
        let url=URL(fileURLWithPath:args[i+1])
        let data=Data((line+"\n").utf8)
        if let h=try? FileHandle(forWritingTo:url){_ = try? h.seekToEnd();try? h.write(contentsOf:data);try? h.close()}
        else{try? data.write(to:url)}
    }
    private func scan(_ url:URL,keepWatch:Bool=false,incremental:Bool=false) {
        scan([url],keepWatch:keepWatch,incremental:incremental)
    }
    private func scan(_ requestedURLs:[URL],keepWatch:Bool=false,incremental:Bool=false) {
        guard !trashInProgress,!confirmTrash else{return}
        let roots=Scanner.normalizedRoots(requestedURLs)
        guard !roots.isEmpty else{return}
        let displayRoot=Scanner.commonAncestor(of:roots)
        let sameLocation=keepWatch && activeScanRoots.map(\.path)==roots.map(\.path)
        if !sameLocation {
            if roots.count==1 {
                beginWatch(roots[0])
            } else {
                refreshToken?.cancel();monitor.stop();dirtyPaths=[];dirtyFull=false
                monitoredPath=displayRoot.path;autoRefresh=false;watching=false
            }
            trashNotice=nil
        }
        activeScanRoots=roots
        if !sameLocation { volumeCapacity=nil }
        refreshToken?.cancel();token?.cancel();searchToken?.cancel()
        let previous = PreviousScan(roots.count==1 && incremental && !dirtyFull && (result?.fileCount ?? Int.max) <= 500000 ? result:nil)
        let changes=Array(dirtyPaths)
        dirtyPaths=[];dirtyFull=false
        let historyPath=roots.count==1 ? roots[0].path : "multi:"+roots.map(\.path).joined(separator:"|")
        let history=UserDefaults.standard.dictionary(forKey:Self.scanHistoryKey) ?? [:]
        expectedFiles=(roots.count==1 && result?.root.id==historyPath ? result?.fileCount : nil) ?? (history[historyPath] as? Int)
        preparingResults=false;estimatedFraction=0;scanFailure=nil;scanPermissionFailure=false
        identifyingTypes=false;typeProcessed=0;typeTotal=0;typeIdentified=0
        let flag=CancelFlag();token=flag;running=true;counter=0;selectedNodes=[]
        if previous.value==nil {result=nil;index=nil;if !sameLocation{expanded=[];selectedTypes=[];query="";listMode="Folders"}}
        searchRows=RowSnapshot([]);searching=false
        Self.scanQueue.async {
            autoreleasepool {
                do {
                    if flag.cancelled(){throw CancellationError()}
                    let started=ProcessInfo.processInfo.systemUptime
                    let previousCount=expectedFiles
                    let progress:(Int)->Void={n in DispatchQueue.main.async{if token === flag{counter=n
                        if let total=previousCount,total>0 {
                            estimatedFraction=max(estimatedFraction,min(0.94,Double(n)/Double(total)*0.94))
                        }
                    }}}
                    let fractionProgress:(Double)->Void={value in DispatchQueue.main.async{
                        guard token === flag else{return}
                        if value>=1 {estimatedFraction=0.94}
                        else if previousCount==nil || previousCount==0 {estimatedFraction=max(estimatedFraction,min(0.94,value*0.94))}
                    }}
                    var updated:ScanResult?=nil
                    if let old=previous.value {updated=try? Reconciliation.update(old,changed:changes,cancelled:{flag.cancelled()},progress:progress)}
                    let hadPrevious=previous.value != nil
                    previous.value=nil
                    if flag.cancelled(){throw CancellationError()}
                    let r:ScanResult
                    let partial=updated != nil
                    if let updated{r=updated}
                    else{
                        if hadPrevious {DispatchQueue.main.sync{if token === flag {result=nil;index=nil}}}
                        r=try Scanner.scan(roots,cancelled:{flag.cancelled()},progress:progress,fractionProgress:fractionProgress)
                    }
                    if flag.cancelled(){throw CancellationError()}
                    DispatchQueue.main.async{if token === flag {counter=r.fileCount;preparingResults=true}}
                    let newIndex=FileIndex(root:r.root)
                    let initialColors=TypeColors(stats:newIndex.groupedStats(mode),grouping:newIndex.grouping)
                    let capacity = VolumeScanCapacity.read(for: roots)
                    if flag.cancelled(){throw CancellationError()}
                    DispatchQueue.main.async{
                        guard token === flag else{return}
                        var history=UserDefaults.standard.dictionary(forKey:Self.scanHistoryKey) ?? [:]
                        if r.fileCount>0 {
                            if history.count>=32 && history[historyPath]==nil {history.removeAll()}
                            history[historyPath]=r.fileCount
                            UserDefaults.standard.set(history,forKey:Self.scanHistoryKey)
                        }
                        preparingResults=false;running=false;result=r;index=newIndex;typeColors=initialColors;volumeCapacity=capacity;generation=UUID();expanded.insert(r.root.id);scheduleSearch()
                        status="\(r.fileCount.formatted()) files · \(human(r.root.allocated)) estimated usage · \(r.skippedMounts) other-volume entries skipped"+(partial ? " · incremental":"")
                        auditRecord("completed files=\(r.fileCount) allocated=\(r.root.allocated) incremental=\(partial) watch=\(watching) protected=\(r.permissionExclusions) unexpected=\(r.unexpectedIssueCount) duration_ms=\(Int((ProcessInfo.processInfo.systemUptime-started)*1000))")
                        auditRecord("scan reasons="+r.issueCounts.sorted{$0.key<$1.key}.map{$0.key+": "+String($0.value)}.joined(separator:"; "))
                        queueRefresh()
                        if !incremental { SupportCoordinator.shared.completedScan(fileCount:r.fileCount) }
                    }
                    Self.typeQueue.async {
                        _ = newIndex.identifyUnknownTypes(in:roots,workers:2,cancelled:{flag.cancelled()}) { processed,total,identified in
                            DispatchQueue.main.async {
                                guard token === flag else { return }
                                typeProcessed = max(typeProcessed,processed)
                                typeTotal = total
                                typeIdentified = max(typeIdentified,identified)
                                identifyingTypes = total > 0 && typeProcessed < total
                                if total > 0 && processed >= total && identified > 0 {
                                    typeColors=TypeColors(stats:newIndex.groupedStats(mode),grouping:newIndex.grouping)
                                    generation = UUID()
                                    scheduleSearch()
                                    auditRecord("type-identification completed candidates=\(total) identified=\(identified)")
                                }
                            }
                        }
                        DispatchQueue.main.async {
                            guard token === flag else { return }
                            identifyingTypes = false
                        }
                    }
                }catch{DispatchQueue.main.async{guard token === flag else{return};preparingResults=false;running=false;dirtyFull=true
                        let e=error as NSError
                        scanPermissionFailure=e.domain==NSPOSIXErrorDomain && ScanIssuePolicy.permission(Int32(e.code))
                        status=error is CancellationError ? "Scan cancelled" : scanPermissionFailure ? "Cannot read this folder" : "Scan failed: "+error.localizedDescription
                        scanFailure=error is CancellationError ? nil : status}}
            }
        }
    }
    private func trashFailure(_ error:Error) {
        let message=(error as NSError).localizedDescription
        trashNotice="Trash failed: "+message
        let alert=NSAlert()
        alert.alertStyle = .warning
        alert.messageText="Could not move item to Trash"
        alert.informativeText=message
        alert.addButton(withTitle:"OK")
        alert.runModal()
    }
    private func requestTrash(_ nodes:[Node]) {
        guard let root=result?.root,!running,!trashInProgress,!nodes.isEmpty else{return}
        refreshToken?.cancel()
        do{
            trashTarget=try TrashBatch(nodes:nodes,root:root.url)
            confirmTrash=true
        }catch{trashFailure(error)}
    }
    private func trash(_ batch:TrashBatch) {
        refreshToken?.cancel();trashInProgress=true;trashNotice=nil;trashTarget=nil
        DispatchQueue.global(qos:.userInitiated).async {
            let outcome=batch.moveToTrash()
            DispatchQueue.main.async {
                trashInProgress=false;confirmTrash=false
                selectedNodes=[]
                trashNotice="Moved \(outcome.moved) of \(batch.requests.count) items to Trash"
                if !outcome.failures.isEmpty {
                    let message=outcome.failures.prefix(8).joined(separator:"\n")
                    trashFailure(NSError(domain:"MacDirStat.Trash",code:1,userInfo:[NSLocalizedDescriptionKey:trashNotice!+"\n"+message]))
                }
                if outcome.moved>0{scan(activeScanRoots,keepWatch:true)}
                else{queueRefresh()}
            }
        }
    }
}
private struct TreemapHitIndex {
    private static let columns = 64
    private static let rows = 64
    private var cells = Array(repeating: [Int](), count: columns * rows)
    private var largeTiles: [Int] = []

    mutating func rebuild(_ tiles: [Tile], worldSize: CGSize) {
        cells = Array(repeating: [], count: Self.columns * Self.rows)
        largeTiles.removeAll(keepingCapacity: true)
        guard worldSize.width > 0, worldSize.height > 0 else { return }
        for (index, tile) in tiles.enumerated() {
            let rect = tile.rect
            let minX = max(0, min(Self.columns - 1, Int(floor(rect.minX / worldSize.width * CGFloat(Self.columns)))))
            let maxX = max(0, min(Self.columns - 1, Int(floor(rect.maxX / worldSize.width * CGFloat(Self.columns)))))
            let minY = max(0, min(Self.rows - 1, Int(floor(rect.minY / worldSize.height * CGFloat(Self.rows)))))
            let maxY = max(0, min(Self.rows - 1, Int(floor(rect.maxY / worldSize.height * CGFloat(Self.rows)))))
            let covered = (maxX - minX + 1) * (maxY - minY + 1)
            if covered > 128 {
                largeTiles.append(index)
            } else {
                for y in minY...maxY {
                    for x in minX...maxX { cells[y * Self.columns + x].append(index) }
                }
            }
        }
    }

    func tileIndex(at screenPoint: CGPoint, origin: CGPoint, zoom: CGFloat, worldSize: CGSize, tiles: [Tile]) -> Int? {
        guard worldSize.width > 0, worldSize.height > 0 else { return nil }
        let point = CGPoint(x: origin.x + screenPoint.x / zoom, y: origin.y + screenPoint.y / zoom)
        guard point.x >= 0, point.y >= 0, point.x < worldSize.width, point.y < worldSize.height else { return nil }
        let x = max(0, min(Self.columns - 1, Int(point.x / worldSize.width * CGFloat(Self.columns))))
        let y = max(0, min(Self.rows - 1, Int(point.y / worldSize.height * CGFloat(Self.rows))))
        for index in cells[y * Self.columns + x].reversed() where tiles[index].rect.contains(point) { return index }
        for index in largeTiles.reversed() where tiles[index].rect.contains(point) { return index }
        return nil
    }
}

private struct TreemapInputOverlay: NSViewRepresentable {
    let onMove: (CGPoint) -> Void
    let onExit: () -> Void
    let onZoom: (CGFloat, CGPoint) -> Void
    let onPan: (CGPoint) -> Void
    let onTap: (CGPoint) -> Void
    let onReset: () -> Void
    let onSize: (CGSize) -> Void

    func makeNSView(context: Context) -> TreemapInputNSView {
        let view = TreemapInputNSView()
        configure(view)
        return view
    }

    func updateNSView(_ view: TreemapInputNSView, context: Context) {
        configure(view)
    }

    private func configure(_ view: TreemapInputNSView) {
        view.onMove = onMove
        view.onExit = onExit
        view.onZoom = onZoom
        view.onPan = onPan
        view.onTap = onTap
        view.onReset = onReset
        view.onSize = onSize
        view.reportViewport()
    }
}

private final class TreemapInputNSView: NSView {
    var onMove: ((CGPoint) -> Void)?
    var onExit: (() -> Void)?
    var onZoom: ((CGFloat, CGPoint) -> Void)?
    var onPan: ((CGPoint) -> Void)?
    var onTap: ((CGPoint) -> Void)?
    var onReset: (() -> Void)?
    var onSize: ((CGSize) -> Void)?
    private var reportedSize: CGSize = .zero
    private var reporting = false

    func reportViewport() {
        guard !reporting else{return}
        reporting=true
        DispatchQueue.main.async { [weak self] in
            guard let self else{return}
            self.reporting=false
            let size=self.bounds.size
            guard self.window != nil,size.width>1,size.height>1,size != self.reportedSize else{return}
            self.reportedSize=size
            self.onSize?(size)
        }
    }
    override func setFrameSize(_ newSize:NSSize) { super.setFrameSize(newSize);reportViewport() }
    override func layout() { super.layout();reportViewport() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow();reportViewport() }

    private var lastPoint = CGPoint.zero
    private var downPoint = CGPoint.zero
    private var dragged = false

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
    }

    private func point(_ event: NSEvent) -> CGPoint {
        let local = convert(event.locationInWindow, from: nil)
        return CGPoint(x: local.x, y: bounds.height - local.y)
    }

    override func mouseMoved(with event: NSEvent) {
        onMove?(point(event))
    }

    override func mouseExited(with event: NSEvent) {
        onExit?()
    }

    override func scrollWheel(with event: NSEvent) {
        let sensitivity: CGFloat = event.hasPreciseScrollingDeltas ? 0.022 : 0.12
        let delta = CGFloat(event.scrollingDeltaY) * sensitivity
        if abs(delta) > 0.0005 { onZoom?(delta, point(event)) }
    }

    override func magnify(with event: NSEvent) {
        let amount = max(-0.8, min(2.0, CGFloat(event.magnification)))
        if abs(amount) > 0.0005 { onZoom?(log(1 + amount), point(event)) }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        downPoint = point(event)
        lastPoint = downPoint
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        let current = point(event)
        let total = hypot(current.x - downPoint.x, current.y - downPoint.y)
        if total > 3 { dragged = true }
        if dragged {
            onPan?(CGPoint(x: current.x - lastPoint.x, y: current.y - lastPoint.y))
        }
        lastPoint = current
    }

    override func mouseUp(with event: NSEvent) {
        let current = point(event)
        if event.clickCount > 1 {
            onReset?()
        } else if !dragged {
            onTap?(current)
        }
        onMove?(current)
        dragged = false
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: dragged ? .closedHand : .openHand)
    }
}

// World-space drawing paths are immutable between layout or selection changes.
// Camera movement only transforms the cached paths, rather than visiting every tile.
private final class MapPaintCache: @unchecked Sendable {
    struct Snapshot {
        let paths:[CGPath]
        let selection:CGPath
        let labels:[Tile]
    }
    private struct Key:Equatable {
        let revision:UUID
        let types:Set<String>
        let selection:NodeIdentity?
    }
    private let lock=NSLock()
    private var key:Key?
    private var snapshot:Snapshot?
    func prepare(revision:UUID,tiles:[Tile],indices:[Int],detail:CGFloat,types:Set<String>,selected:Node?)->Snapshot {
        lock.lock();defer{lock.unlock()}
        let next=Key(revision:revision,types:types,selection:selected?.identity)
        if key==next,let snapshot{return snapshot}
        let count=MacDirStatPalette.colorCount
        let paths=(0..<(count*2)).map{_ in CGMutablePath()}
        let outline=CGMutablePath()
        let gap=0.4/max(1,detail)
        let prefix=selected.flatMap{$0.directory ? $0.id+"/":nil}
        var labels:[Tile]=[]
        for (i,tile) in tiles.enumerated() {
            guard indices.indices.contains(i) else{continue}
            let rect=tile.rect
            let inset=rect.insetBy(dx:gap,dy:gap)
            guard inset.width>0,inset.height>0 else{continue}
            let dim = !types.isEmpty && !(tile.aggregate.map{a in a.types.contains{types.contains($0.typeKey)}} ?? types.contains(tile.node.typeKey))
            paths[indices[i]+(dim ? count:0)].addRect(inset)
            if let selected,tile.node.identity==selected.identity || (prefix.map{tile.node.id.hasPrefix($0)} ?? false){outline.addRect(inset)}
            // At the next zoom step some currently small tiles may become readable.
            // Exclude dimmed tiles so labels never fight the active type filter.
            if !dim && rect.width*max(1,detail)*1.5 >= 56 && rect.height*max(1,detail)*1.5 >= 19 {
                labels.append(tile)
            }
        }
        // Limit text drawing and layout work even for very dense maps.
        labels.sort {
            let a = $0.rect.width * $0.rect.height, b = $1.rect.width * $1.rect.height
            if a != b { return a > b }
            if $0.rect.minY != $1.rect.minY { return $0.rect.minY < $1.rect.minY }
            return $0.rect.minX < $1.rect.minX
        }
        // Keep all candidates in the prepared frame. Offscreen tiles must not
        // exhaust a global cap before the visible viewport is considered.
        let value=Snapshot(paths:paths.map{$0.copy()!},selection:outline.copy()!,labels:labels)
        key=next;snapshot=value;return value
    }
}

// A prepared frame owns its geometry, hit index and colour paths.
private struct PreparedMapFrame {
    let tiles:[Tile]
    let indices:[Int]
    let hitIndex:TreemapHitIndex
    let revision:UUID
    let paintCache:MapPaintCache
    let size:CGSize
    let coverage:CGRect
    let detail:CGFloat
    let generation:UUID
}

struct MapView: View {
    let root: Node
    let mode: SizeMode
    let selected: Node?
    let selectedTypes: Set<String>
    let generation: UUID
    let palette:TypeColors
    let onPick: (Node) -> Void

    @State private var tiles: [Tile] = []
    @State private var warmFrame:PreparedMapFrame?
    @State private var warmedGeneration:UUID?
    @State private var warmedSize:CGSize = .zero
    @State private var cachedRootIdentity:NodeIdentity?
    @State private var paintIndices:[Int]=[]
    @State private var paintRevision=UUID()
    @State private var paintCache=MapPaintCache()
    @State private var renderedCoverage:CGRect = .null
    @State private var renderedDetail:CGFloat=0
    @State private var renderedSize: CGSize = .zero
    @State private var nativeSize: CGSize = .zero

    private func viewportMatches(_ size:CGSize)->Bool {
        abs(renderedSize.width-size.width)<1 && abs(renderedSize.height-size.height)<1
    }
    private struct HoverTarget: Identifiable {
        let id = UUID()
        let tile: Tile
        let point: CGPoint
    }
    @State private var hoverTarget: HoverTarget?
    @State private var hoveredTile: Tile?
    @State private var hoverLocation: CGPoint = .zero
    @State private var zoomScale: CGFloat = 1
    @State private var cameraOrigin: CGPoint = .zero
    @State private var layoutToken: CancelFlag?
    @State private var layoutScheduled = false
    @State private var layoutInFlight = false
    @State private var layoutNeedsUpdate = false
    @State private var isActive = false
    @State private var pendingLayoutSize: CGSize = .zero
    @State private var layoutCache = TreemapLayoutCache()
    @State private var cachedSource: String?
    @State private var cachedGeneration: UUID?
    @State private var hitIndex = TreemapHitIndex()

    private struct LayoutKey: Equatable {
        let root: String
        let mode: SizeMode
        let generation: UUID
        let width: CGFloat
        let height: CGFloat
        let zoom: Double
        let originX: Double
        let originY: Double
    }

    private func clampCamera(_ origin: CGPoint, size: CGSize, zoom: CGFloat) -> CGPoint {
        let maxX = max(0, size.width - size.width / zoom)
        let maxY = max(0, size.height - size.height / zoom)
        return CGPoint(x: min(max(0, origin.x), maxX), y: min(max(0, origin.y), maxY))
    }

    private func resetCamera() {
        zoomScale = 1
        cameraOrigin = .zero
        clearHover()
    }

    private func zoom(by delta: CGFloat, at point: CGPoint, size: CGSize) {
        let next = min(64, max(1, zoomScale * exp(delta)))
        guard abs(next - zoomScale) > 0.0001 else { return }
        let worldPoint = CGPoint(x: cameraOrigin.x + point.x / zoomScale, y: cameraOrigin.y + point.y / zoomScale)
        let proposed = CGPoint(x: worldPoint.x - point.x / next, y: worldPoint.y - point.y / next)
        zoomScale = next
        cameraOrigin = clampCamera(proposed, size: size, zoom: next)
        clearHover()
    }

    private func pan(by delta: CGPoint, size: CGSize) {
        guard zoomScale > 1 else { return }
        let proposed = CGPoint(x: cameraOrigin.x - delta.x / zoomScale, y: cameraOrigin.y - delta.y / zoomScale)
        let next = clampCamera(proposed, size: size, zoom: zoomScale)
        guard next != cameraOrigin else { return }
        cameraOrigin = next
        clearHover()
    }

    private func publish(_ frame:PreparedMapFrame) {
        tiles=frame.tiles;paintIndices=frame.indices;paintRevision=frame.revision;paintCache=frame.paintCache
        renderedSize=frame.size;renderedCoverage=frame.coverage;renderedDetail=frame.detail
        clearHover();hitIndex=frame.hitIndex
    }

    // The overview and its first zoom level can share a full-world frame.
    private func sufficientDetail(_ rendered:CGFloat,_ requested:CGFloat)->Bool {
        rendered==requested || (rendered==2 && requested>=sqrt(2.0)-0.00001 && requested<=2)
    }

    private func layout(_ size: CGSize) {
        guard isActive, size.width > 1, size.height > 1 else { return }
        let source = "\(root.id)|\(mode.rawValue)"
        if cachedSource != source || cachedRootIdentity != root.identity {
            layoutToken?.cancel()
            cachedRootIdentity=root.identity
            warmFrame=nil;warmedGeneration=nil
            cachedSource = source
            cachedGeneration = generation
            layoutCache = TreemapLayoutCache()
            tiles = [];paintIndices=[];paintRevision=UUID();renderedCoverage = .null;renderedDetail=0
            hitIndex.rebuild([], worldSize: size)
            resetCamera()
        } else if cachedGeneration != generation {
            layoutToken?.cancel()
            cachedGeneration = generation
            warmFrame=nil;warmedGeneration=nil
            layoutCache = TreemapLayoutCache()
            // Keep the last frame visible while reclassifying the same tree.
            // Do not reuse its detail as a current-generation result.
            renderedDetail=0
            // Keep the current zoom and pan; only the type colours and aggregates changed.
        }
        if pendingLayoutSize.width > 1, pendingLayoutSize.height > 1, pendingLayoutSize != size {
            cameraOrigin = CGPoint(x: cameraOrigin.x * size.width / pendingLayoutSize.width,
                                   y: cameraOrigin.y * size.height / pendingLayoutSize.height)
        }
        cameraOrigin = clampCamera(cameraOrigin, size: size, zoom: zoomScale)
        pendingLayoutSize = size
        let visible=CGRect(x:cameraOrigin.x,y:cameraOrigin.y,width:size.width/zoomScale,height:size.height/zoomScale)
        let detail=pow(2,floor(log2(zoomScale)*2)/2)
        if let warm=warmFrame,warm.generation==generation,warm.size==size,
           sufficientDetail(warm.detail,detail),warm.coverage.contains(visible),!warm.tiles.isEmpty,
           !sufficientDetail(renderedDetail,detail) || !renderedCoverage.contains(visible) {
            publish(warm)
        }
        if viewportMatches(size), sufficientDetail(renderedDetail,detail), renderedCoverage.contains(visible), !tiles.isEmpty {
            layoutNeedsUpdate=false
            return
        }
        layoutNeedsUpdate = true
        guard !layoutScheduled && !layoutInFlight else { return }

        // Throttle rather than debounce: continuous panning still refreshes the
        // visible tiles periodically, while only one expensive layout runs at once.
        layoutScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + (tiles.isEmpty ? 0 : 0.035)) {
            layoutScheduled = false
            guard isActive, layoutNeedsUpdate, !layoutInFlight else { return }
            layoutNeedsUpdate = false
            layoutInFlight = true

            let currentSize = pendingLayoutSize
            let node = root
            let selectedMode = mode
            let selectedGeneration = generation
            let scale = zoomScale
            let origin = cameraOrigin
            let visible=CGRect(x:origin.x,y:origin.y,width:currentSize.width/scale,height:currentSize.height/scale)
            let bounds=CGRect(origin:.zero,size:currentSize)
            let viewport=visible.insetBy(dx:-visible.width*0.30,dy:-visible.height*0.30).intersection(bounds)
            let detail=pow(2,floor(log2(scale)*2)/2)
            let cache = layoutCache
            let paintTypes=selectedTypes
            let paintSelection=selected
            let shouldWarm=detail==1 && (warmedGeneration != selectedGeneration || warmedSize != currentSize)
            if shouldWarm {warmedGeneration=selectedGeneration;warmedSize=currentSize}
            let flag = CancelFlag()
            layoutToken = flag

            DispatchQueue.global(qos: .userInitiated).async {
                func prepareFrame(detail:CGFloat,coverage:CGRect)->PreparedMapFrame {
                    let computed=treemap(node,mode:selectedMode,bounds:bounds,visibleBounds:coverage,detailScale:detail,cache:cache,cancelled:{flag.cancelled()})
                    var newHitIndex=TreemapHitIndex()
                    newHitIndex.rebuild(computed,worldSize:currentSize)
                    let indices=computed.map{palette.index(for:$0.aggregate?.dominantTypeKey ?? $0.node.typeKey)}
                    let revision=UUID()
                    let painter=MapPaintCache()
                    if !flag.cancelled() {
                        _=painter.prepare(revision:revision,tiles:computed,indices:indices,detail:detail,types:paintTypes,selected:paintSelection)
                    }
                    return PreparedMapFrame(tiles:computed,indices:indices,hitIndex:newHitIndex,revision:revision,paintCache:painter,size:currentSize,coverage:coverage,detail:detail,generation:selectedGeneration)
                }
                let frame=prepareFrame(detail:detail,coverage:viewport)
                DispatchQueue.main.async {
                    let stillCurrent = isActive && layoutToken === flag && !flag.cancelled()
                        && cachedRootIdentity == node.identity && cachedGeneration == selectedGeneration && pendingLayoutSize == currentSize
                    let nowVisible=CGRect(x:cameraOrigin.x,y:cameraOrigin.y,width:currentSize.width/zoomScale,height:currentSize.height/zoomScale)
                    let nowDetail=pow(2,floor(log2(zoomScale)*2)/2)
                    // Show an available frame immediately rather than waiting for a perfect detail match.
                    if stillCurrent && (tiles.isEmpty || renderedDetail==0 || (frame.coverage.contains(nowVisible) && sufficientDetail(frame.detail,nowDetail))) {
                        publish(frame)
                    }
                    if !shouldWarm {
                        layoutInFlight=false
                        if isActive && layoutNeedsUpdate {layout(pendingLayoutSize)}
                    }
                }
                if shouldWarm {
                    // Only one extra full-world level. Later zooms remain viewport-limited.
                    let prepared=flag.cancelled() ? nil : prepareFrame(detail:2,coverage:bounds)
                    DispatchQueue.main.async {
                        layoutInFlight=false
                        if let prepared,isActive,layoutToken === flag,!flag.cancelled(),
                           cachedRootIdentity==node.identity,cachedGeneration==selectedGeneration,pendingLayoutSize==currentSize {
                            warmFrame=prepared
                            let nowDetail=pow(2,floor(log2(zoomScale)*2)/2)
                            if sufficientDetail(prepared.detail,nowDetail) {publish(prepared)}
                        }
                        if isActive && layoutNeedsUpdate {layout(pendingLayoutSize)}
                    }
                }
            }
        }
    }

    private func hit(at point: CGPoint, size: CGSize) -> Int? {
        guard cachedRootIdentity==root.identity,size.width > 0, size.height > 0, renderedSize.width > 0, renderedSize.height > 0, viewportMatches(size) else { return nil }
        let sx = renderedSize.width / size.width, sy = renderedSize.height / size.height
        return hitIndex.tileIndex(at: CGPoint(x: point.x * sx, y: point.y * sy),
                                  origin: CGPoint(x: cameraOrigin.x * sx, y: cameraOrigin.y * sy),
                                  zoom: zoomScale, worldSize: renderedSize, tiles: tiles)
    }

    private func clearHover() {
        if hoverTarget != nil { hoverTarget = nil }
        if hoveredTile != nil { hoveredTile = nil }
    }

    private func hover(at point: CGPoint, size: CGSize) {
        guard let index = hit(at: point, size: size), tiles.indices.contains(index) else {
            clearHover()
            return
        }
        let tile = tiles[index]
        if hoverTarget?.tile.node.identity == tile.node.identity &&
            hoverTarget?.tile.rect == tile.rect { return }
        hoveredTile = nil
        hoverTarget = HoverTarget(tile: tile, point: point)
    }

    // Text is resolved in screen points, independent of the camera scale.
    // Use actual glyph measurements; retain the extension on long filenames.
    private func drawLabel(_ tile: Tile, rect: CGRect, context: GraphicsContext) -> Bool {
        let padded = rect.insetBy(dx: 5, dy: 3)
        guard rect.width >= 56, rect.height >= 19 else { return false }
        let type = tile.aggregate?.dominantTypeKey ?? tile.node.typeKey
        let color: Color = TypeColors.darkText(at: palette.index(for: type)) ? .black : .white
        let nameFont = Font.system(size: 11, weight: .semibold)
        let detailFont = Font.system(size: 10, weight: .regular)
        func resolved(_ value: String, _ font: Font) -> GraphicsContext.ResolvedText {
            context.resolve(Text(value).font(font).foregroundColor(color))
        }
        let constraint = CGSize(width: 100_000, height: 100)
        func fit(_ value: String, font: Font) -> GraphicsContext.ResolvedText? {
            let full = resolved(value, font)
            if full.measure(in: constraint).width <= padded.width { return full }
            guard let shortened = TreemapLabelPolicy.middleTruncated(value, preserveExtension: !tile.node.directory, fits: {
                resolved($0, font).measure(in: constraint).width <= padded.width
            }) else { return nil }
            return resolved(shortened, font)
        }
        let name = tile.node.name.isEmpty ? "Unnamed" : tile.node.name
        guard let title = fit(name, font: nameFont) else { return false }
        let height = title.measure(in: constraint).height
        guard height <= padded.height else { return false }
        var clipped = context
        clipped.clip(to: Path(rect))
        clipped.draw(title, at: padded.origin, anchor: .topLeading)
        let bytes = human(tile.aggregate?.bytes ?? tile.node.bytes(mode))
        let detail = tile.aggregate.map {
            "\($0.fileCount.formatted()) \($0.fileCount == 1 ? "file" : "files") · " + bytes
        } ?? bytes
        // A group may only represent a subset of its parent folder: use the
        // aggregate's own count and bytes, never the entire parent totals.
        let detailText = resolved(detail, detailFont)
        let shortDetail = resolved(tile.aggregate.map {
            "\($0.fileCount.formatted()) \($0.fileCount == 1 ? "file" : "files")"
        } ?? bytes, detailFont)
        let detailSize = detailText.measure(in: constraint)
        let shortSize = shortDetail.measure(in: constraint)
        let remaining = padded.height - height - 2
        let origin = CGPoint(x: padded.minX, y: padded.minY + height + 2)
        if detailSize.width <= padded.width && detailSize.height <= remaining {
            clipped.draw(detailText, at: origin, anchor: .topLeading)
        } else if shortSize.width <= padded.width && shortSize.height <= remaining {
            clipped.draw(shortDetail, at: origin, anchor: .topLeading)
        }
        return true
    }

    private func pick(at point: CGPoint, size: CGSize) {
        guard let index = hit(at: point, size: size),
              tiles.indices.contains(index) else { return }
        onPick(tiles[index].node)
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let key = LayoutKey(
                root: root.id, mode: mode, generation: generation,
                width: nativeSize.width, height: nativeSize.height,
                zoom: Double(zoomScale), originX: Double(cameraOrigin.x), originY: Double(cameraOrigin.y)
            )

            ZStack(alignment: .topLeading) {
                Canvas { context, canvasSize in
                    guard renderedSize.width > 0, renderedSize.height > 0, viewportMatches(canvasSize) else { return }
                    let count=MacDirStatPalette.colorCount
                    guard paintIndices.count==tiles.count else{return}
                    let painted=paintCache.prepare(revision:paintRevision,tiles:tiles,indices:paintIndices,detail:renderedDetail,types:selectedTypes,selected:selected)
                    var worldContext=context
                    worldContext.translateBy(x:-cameraOrigin.x*zoomScale,y:-cameraOrigin.y*zoomScale)
                    worldContext.scaleBy(x:zoomScale,y:zoomScale)
                    for i in painted.paths.indices where !painted.paths[i].isEmpty {
                        worldContext.fill(Path(painted.paths[i]),with:.color(MacDirStatPalette.color(at:i%count).opacity(i>=count ? 0.14:1)))
                    }
                    if !painted.selection.isEmpty{worldContext.stroke(Path(painted.selection),with:.color(.accentColor),lineWidth:2/zoomScale)}
                    let visible=CGRect(origin:.zero,size:canvasSize)
                    var labelCount = 0
                    // Cached candidates are largest-first. Check visible size
                    // and actual text fit, not world-space dimensions alone.
                    for tile in painted.labels {
                        let world = tile.rect
                        let rect = CGRect(x: (world.minX-cameraOrigin.x)*zoomScale,
                                          y: (world.minY-cameraOrigin.y)*zoomScale,
                                          width: world.width*zoomScale, height: world.height*zoomScale)
                        let clippedRect = rect.intersection(visible)
                        guard !clippedRect.isNull, clippedRect.width >= 56, clippedRect.height >= 19 else { continue }
                        if drawLabel(tile, rect: clippedRect, context: context) { labelCount += 1 }
                        // Bound glyph work, not the number of offscreen candidates.
                        if labelCount >= 100 { break }
                    }
                }
                .frame(width:size.width,height:size.height)
                .background(Color(nsColor: .windowBackgroundColor))
                .allowsHitTesting(false)

                TreemapInputOverlay(
                    onMove: { point in hover(at: point, size: size) },
                    onExit: { clearHover() },
                    onZoom: { delta, point in zoom(by: delta, at: point, size: size) },
                    onPan: { delta in pan(by: delta, size: size) },
                    onTap: { point in pick(at: point, size: size) },
                    onReset: { resetCamera() },
                    onSize: { measured in nativeSize=measured }
                )
                .frame(width:size.width,height:size.height)

                if let tile = hoveredTile {
                    let aggregate = tile.aggregate
                    let width = min(320.0, max(0, size.width - 16))
                    let rowLimit = max(0, min(5, Int((size.height - 145) / 18)))
                    let rows = aggregate.map { Array($0.types.prefix(rowLimit)) } ?? []
                    let tooltipHeight = min(size.height - 8, CGFloat(132 + rows.count * 18))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(tile.node.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2).truncationMode(.middle)
                        Text(tile.node.id)
                            .font(.caption2).foregroundStyle(.secondary)
                            .lineLimit(2).truncationMode(.middle)
                        if let aggregate {
                            Text("\(aggregate.fileCount.formatted()) \(aggregate.fileCount == 1 ? "file" : "files") · \(human(aggregate.bytes))")
                                .font(.caption).monospacedDigit()
                            Text(aggregate.reason == .smallEntries ? "Grouped files in this folder" : "Folder contents")
                                .font(.caption2).foregroundStyle(.secondary)
                            ForEach(rows, id: \.typeKey) { item in
                                HStack(spacing: 7) {
                                    Circle().fill(MacDirStatPalette.color(at:palette.index(for:item.typeKey))).frame(width: 8,height: 8)
                                    Text(FileType.label(item.typeKey)).lineLimit(1)
                                    Spacer(minLength: 6)
                                    Text(human(item.bytes)).monospacedDigit()
                                    Text("· \(item.fileCount.formatted())").foregroundStyle(.secondary).monospacedDigit()
                                }.font(.caption)
                            }
                            if aggregate.types.count > rows.count {
                                Text("+ \(aggregate.types.count - rows.count) more types")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        } else {
                            Text(human(tile.node.bytes(mode)) + " · " + (tile.node.directory ? "Folder" : FileType.label(tile.node.typeKey)))
                                .font(.caption).monospacedDigit()
                        }
                    }
                    .padding(10)
                    .frame(width: width, alignment: .leading)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.primary.opacity(0.10), lineWidth: 1))
                    .shadow(color: .black.opacity(0.16), radius: 7, y: 3)
                    .offset(x: min(max(hoverLocation.x + 14, 8), max(8, size.width - width - 8)),
                            y: min(max(hoverLocation.y + 14, 8), max(8, size.height - tooltipHeight)))
                    .allowsHitTesting(false)
                }

                if tiles.isEmpty || !viewportMatches(size) {
                    Text(root.bytes(mode) > 0 ? "Preparing treemap…" : "No nonzero-size files to display")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                }
            }
            .frame(width:size.width,height:size.height)
            .clipped()
            .task(id: hoverTarget?.id) {
                guard let target = hoverTarget else { return }
                try? await Task.sleep(nanoseconds: 280_000_000)
                guard !Task.isCancelled, hoverTarget?.id == target.id else { return }
                hoverLocation = target.point
                hoveredTile = target.tile
            }
            .onAppear { isActive = true; layout(nativeSize) }
            .onChange(of: key) { newKey in layout(CGSize(width:newKey.width,height:newKey.height)) }
            .onDisappear {
                clearHover()
                isActive = false
                layoutNeedsUpdate = false
                layoutToken?.cancel()
            }
        }
    }
}
#else
@main struct UnsupportedPlatform { static func main() { print("MacDirStat requires macOS 13 or later.") } }
#endif
