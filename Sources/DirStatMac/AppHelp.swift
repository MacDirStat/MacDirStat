import SwiftUI
import AppKit
import DirStatCore

struct MacDirStatCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @AppStorage(UpdateCoordinator.enabledKey) private var automaticUpdates = true
    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About MacDirStat") { openWindow(id:"macdirstat-about") }
            Divider()
            Button("Check for Updates…") { UpdateCoordinator.shared.check(manual: true) }
            Toggle("Automatically Check for Updates", isOn: $automaticUpdates)
                .onChange(of: automaticUpdates) { _ in UpdateCoordinator.shared.preferenceChanged() }
        }
        CommandGroup(replacing: .help) {
            Button("MacDirStat Help") { openWindow(id:"macdirstat-help") }
                .keyboardShortcut("?", modifiers:.command)
            Button("Help on macdirstat.com") { NSWorkspace.shared.open(URL(string:"https://macdirstat.com/help")!) }
            Button("Report an Issue…") { NSWorkspace.shared.open(URL(string:"https://github.com/MacDirStat/MacDirStat/issues")!) }
            Button("Support MacDirStat…") { SupportCoordinator.shared.openPayment() }
        }
    }
}

struct MacDirStatAboutView: View {
    private var version: String { Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "" }
    private var build: String { Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "" }
    var body: some View {
        VStack(spacing: 7) {
            Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high)
                .frame(width: 76, height: 76).accessibilityHidden(true)
            Text("MacDirStat").font(.system(size: 25, weight: .semibold))
            Text("Version \(version) (\(build))")
                .font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
            Text("Free, open-source disk usage analyzer for macOS.")
                .font(.body).multilineTextAlignment(.center).padding(.top, 5)
            Text("Inspired by WinDirStat. Built for Mac.")
                .font(.subheadline).foregroundStyle(.secondary)
            Link("macdirstat.com", destination: URL(string:"https://macdirstat.com")!)
                .padding(.top, 4)
            Divider().padding(.vertical, 8)
            HStack(spacing: 18) {
                Link("Release Notes", destination: URL(string:"https://macdirstat.com/changelog")!)
                Link("License", destination: URL(string:"https://github.com/MacDirStat/MacDirStat/blob/main/LICENSE.md")!)
                Link("Acknowledgements", destination: URL(string:"https://github.com/MacDirStat/MacDirStat/blob/main/NOTICE.md")!)
            }
            Button("Support MacDirStat") { SupportCoordinator.shared.openPayment() }.buttonStyle(.link)
                .padding(.top, 7)
            Text("Copyright © 2026 MacDirStat contributors")
                .font(.caption).foregroundStyle(.secondary).padding(.top, 6)
            Text("Treemap adapted from WinDirStat · GPL-3.0-or-later")
                .font(.caption2).foregroundStyle(.secondary)
        }.padding(24).frame(width: 440)
    }
}

struct ScanNotesView: View {
    let result:ScanResult
    let onDone:()->Void
    @State private var category="All"
    @State private var query=""
    static func summary(_ r:ScanResult)->String {
        var lines=[r.unexpectedIssueCount == 0 ? "Scan completed — no unexpected issues" : "\(r.unexpectedIssueCount) unexpected scan issues"]
        lines += r.issueCounts.sorted{$0.value>$1.value}.map{"\($0.value.formatted()) — \($0.key)"}
        if r.skippedMounts>0 {lines.append("\(r.skippedMounts) — Other volumes not scanned")}
        lines.append("Click for scan details.")
        return lines.joined(separator:"\n")
    }
    private var entries:[(key:String,value:Int)] {
        result.issueCounts.sorted{$0.value==$1.value ? $0.key<$1.key : $0.value>$1.value}
    }
    private var paths:[String] {
        let source=category=="Unexpected issues" ? result.unexpectedIssues : result.issues
        return source.filter { line in
            (category=="All" || category=="Unexpected issues" || line.hasSuffix(" — "+category)) &&
            (query.isEmpty || line.localizedCaseInsensitiveContains(query))
        }
    }
    private func reasonName(_ key:String)->String {
        switch key {
        case "Permission denied":return "Access restricted"
        case "Cloud-only data not downloaded":return "Cloud-only data"
        default:return key
        }
    }
    private func reasonIcon(_ key:String)->String {
        switch key {
        case "Permission denied":return "lock"
        case "Cloud-only data not downloaded":return "icloud"
        case "Item moved or removed":return "folder"
        default:return "doc"
        }
    }
    private func split(_ line:String)->(String,String) {
        guard let i=line.range(of:" — ",options:.backwards) else{return(line,"")}
        return(String(line[..<i.lowerBound]),String(line[i.upperBound...]))
    }
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(alignment:.center,spacing:12) {
                Image(systemName:result.unexpectedIssueCount==0 ? "checkmark.circle" : "exclamationmark.triangle")
                    .font(.system(size:30,weight:.light))
                    .foregroundStyle(result.unexpectedIssueCount==0 ? Color.secondary : Color.orange)
                VStack(alignment:.leading,spacing:4) {
                    Text("Scan Details").font(.title2.weight(.semibold))
                    Text(result.unexpectedIssueCount==0 ? "Completed without unexpected issues" : "\(result.unexpectedIssueCount.formatted()) unexpected issues")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment:.trailing,spacing:4) {
                    Text(result.fileCount.formatted()).font(.title2.weight(.medium)).monospacedDigit()
                    Text("Files scanned").font(.caption).foregroundStyle(.secondary)
                }
            }
            Divider()
            VStack(alignment:.leading,spacing:10) {
                Text("Scan coverage").font(.headline)
                ForEach(entries,id:\.key){item in
                    HStack(spacing:10) {
                        Image(systemName:reasonIcon(item.key)).foregroundStyle(.secondary).frame(width:20)
                        Text(reasonName(item.key))
                        Spacer()
                        Text(item.value.formatted()).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                if result.skippedMounts>0 {
                    HStack(spacing:10) {
                        Image(systemName:"externaldrive").foregroundStyle(.secondary).frame(width:20)
                        Text("Other volumes excluded")
                        Spacer()
                        Text(result.skippedMounts.formatted()).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                if entries.isEmpty && result.skippedMounts==0 {
                    Text("No exclusions were recorded.").foregroundStyle(.secondary)
                }
                if result.permissionExclusions>0 {
                    Text("Some macOS locations may remain inaccessible even with Full Disk Access. Excluded locations may affect the storage estimate.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
            }
            Divider()
            HStack {
                Text("Recorded locations").font(.headline)
                Spacer()
                Picker("Reason",selection:$category) {
                    Text("All reasons").tag("All")
                    if result.unexpectedIssueCount>0 {Text("Unexpected issues").tag("Unexpected issues")}
                    ForEach(entries,id:\.key){item in Text(reasonName(item.key)).tag(item.key)}
                }.labelsHidden().frame(width:180)
                TextField("Filter paths",text:$query).textFieldStyle(.roundedBorder).frame(width:160)
            }
            VStack(spacing:0) {
                HStack {
                    Text("Location").frame(maxWidth:.infinity,alignment:.leading)
                    Text("Reason").frame(width:155,alignment:.leading)
                }.font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(8)
                Divider()
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:0) {
                        ForEach(Array(paths.enumerated()),id:\.offset){i,line in
                            let parts=split(line)
                            HStack(alignment:.top,spacing:8) {
                                Text(parts.0).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                                Text(reasonName(parts.1)).foregroundStyle(.secondary).frame(width:155,alignment:.leading)
                            }.font(.caption).padding(.horizontal,8).padding(.vertical,6)
                                .background(i.isMultiple(of:2) ? Color.clear : Color.primary.opacity(0.035))
                        }
                        if paths.isEmpty {
                            Text(query.isEmpty ? "No recorded locations" : "No matching locations")
                                .foregroundStyle(.secondary).frame(maxWidth:.infinity).padding(18)
                        }
                    }
                }.frame(height:190)
            }.background(Color(nsColor:.textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius:6))
                .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(Color(nsColor:.separatorColor)))
            HStack {
                Button("Copy Report") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Self.summary(result)+"\n\n"+result.issues.joined(separator:"\n"),forType:.string)
                }
                Text("\(paths.count.formatted()) recorded locations").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if result.permissionExclusions>0 {
                    Button("Privacy Settings…"){FullDiskAccess.openSettings()}
                }
                Button("Done",action:onDone).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:680).background(Color(nsColor:.windowBackgroundColor))
    }
}

struct MacDirStatHelpView: View {
    @State private var query = ""
    @State private var selection: String? = "using"
    private let topics = HelpContent.topics

    private var filtered: [HelpTopic] {
        let terms = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return terms.isEmpty ? topics : topics.filter { topic in
            let content = ([topic.title, topic.intro] + topic.sections.map { $0.0 + " " + $0.1 }).joined(separator: " ")
            return terms.allSatisfy { content.localizedCaseInsensitiveContains($0) }
        }
    }
    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Search Help", text: $query)
                    .textFieldStyle(.roundedBorder).padding(.horizontal, 12).padding(.top, 12)
                List(selection: $selection) {
                    ForEach(filtered) { topic in
                        Label(topic.title, systemImage: topic.icon).tag(topic.id)
                    }
                }.listStyle(.sidebar)
                Link("Help on macdirstat.com", destination: URL(string:"https://macdirstat.com/help")!)
                    .font(.caption).padding(12)
            }.frame(minWidth: 220, idealWidth: 245, maxWidth: 290)
            if let topic = filtered.first(where: { $0.id == selection }) ?? filtered.first {
                ScrollView {
                    VStack(alignment: .leading, spacing: 17) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(topic.title).font(.title2.weight(.semibold))
                            Text(topic.intro).foregroundStyle(.secondary)
                        }
                        ForEach(Array(topic.sections.enumerated()), id: \.offset) { _, section in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(section.0).font(.headline)
                                Text(section.1).textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        ForEach(Array(topic.links.enumerated()), id: \.offset) { _, item in
                            if let url = URL(string: item.1) {
                                Link(item.0, destination: url)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
                }.id(topic.id)
            } else {
                Text("No matching topics").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.frame(minWidth: 760, minHeight: 480)
            .onChange(of: query) { _ in
                if !filtered.contains(where: { $0.id == selection }) { selection = filtered.first?.id }
            }
    }
}
