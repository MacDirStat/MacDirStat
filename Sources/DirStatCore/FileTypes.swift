import Foundation
import CMacScan
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

enum FileTypeDetection: Sendable {
    case inaccessible
    case noMatch
    case identified(String)
}

public enum FileType {
    private static let signatureKeys = [
        "", "/empty", "/sqlite", "/pdf", "/png", "/jpeg", "/gif", "/zip",
        "/gzip", "/script", "/plist", "/mach-o", "/fat-or-java", "/elf",
        "/bzip", "/xz", "/tar", "/webp", "/wave", "/media", "/ogg",
        "/flac", "/mp3", "/7z", "/zstd", "/rar", "/gitpack", "/font",
        "/xml", "/text", "/jimage", "/dyld-cache", "/java-class", "/sqlite-wal", "/sqlite-journal",
        "/tiff", "/wasm", "/ar", "/psd", "/parquet", "/numpy", "/hdf5", "/jpeg2000", "/bmp", "/gguf", "/netcdf", "/fits", "/lzip", "/lz4", "/midi", "/blender"
    ]

    // A slash cannot occur in a filename extension, so these keys never collide
    // with literal suffixes. Keep ext: searches tied to actual filename suffixes.
    public static let unknown="/unknown"
    public static let compilerIndex="/compiler-index"
    public static func isInferred(_ key:String)->Bool{key.hasPrefix("/")}
    public static func label(_ key:String)->String{
        if !isInferred(key){return key.isEmpty ? "Unknown type":"."+key}
        switch key{
        case "/unknown":return "Unknown (no suffix)"
        case "/empty":return "Empty files"
        case "/executable":return "Executable permission"
        case "/mach-o":return "Mach-O binaries"
        case "/fat-or-java":return "Universal binary / Java class"
        case "/elf":return "ELF binaries"
        case "/script":return "Scripts"
        case "/config":return "Configuration / dotfiles"
        case "/documentation":return "Documentation / licences"
        case "/build":return "Build / project files"
        case "/lock":return "Lock files"
        case "/git":return "Git object data"
        case "/cache":return "Cache files (by location)"
        case compilerIndex:return "Compiler index data"
        case TypeGrouping.other:return "Other unrecognised types"
        case "/split-archive":return "Split archive parts"
        case "/rotated-log":return "Rotated log files"
        case "/sqlite":return "SQLite database"
        case "/pdf":return "PDF document"
        case "/png":return "PNG image"
        case "/jpeg":return "JPEG image"
        case "/gif":return "GIF image"
        case "/zip":return "ZIP archive"
        case "/gzip":return "Gzip data"
        case "/plist":return "Binary property list"
        case "/bzip":return "Bzip2 data"
        case "/xz":return "XZ data"
        case "/tar":return "Tar archive"
        case "/webp":return "WebP image"
        case "/wave":return "WAV audio"
        case "/media":return "ISO media container"
        case "/ogg":return "Ogg media"
        case "/flac":return "FLAC audio"
        case "/mp3":return "ID3-tagged audio"
        case "/7z":return "7-Zip archive"
        case "/zstd":return "Zstandard data"
        case "/rar":return "RAR archive"
        case "/gitpack":return "Git pack data"
        case "/font":return "Font data"
        case "/xml":return "XML document"
        case "/text":return "Text-like files"
        case "/jimage":return "Java runtime image"
        case "/dyld-cache":return "Dynamic linker cache"
        case "/java-class":return "Java class"
        case "/sleep-image":return "System sleep image"
        case "/uuidtext":return "System log data (by location)"
        case "/sqlite-wal":return "SQLite write-ahead log"
        case "/sqlite-journal":return "SQLite rollback journal"
        case "/tiff":return "TIFF image"
        case "/wasm":return "WebAssembly module"
        case "/ar":return "Unix archive"
        case "/psd":return "Photoshop document"
        case "/parquet":return "Parquet data"
        case "/numpy":return "NumPy array"
        case "/hdf5":return "HDF5 data"
        case "/jpeg2000":return "JPEG 2000 image"
        case "/bmp":return "Bitmap image"
        case "/gguf":return "GGUF model"
        case "/netcdf":return "NetCDF data"
        case "/fits":return "FITS data"
        case "/lzip":return "Lzip archive"
        case "/lz4":return "LZ4 data"
        case "/midi":return "MIDI audio"
        case "/blender":return "Blender project"
        case "/browser-cache":return "Browser cache data (by location)"
        case "/browser-blob":return "Browser blobs (by location)"
        case "/package-cache":return "Package cache data (by location)"
        default:return "Other inferred type"
        }
    }
    public static func description(_ key:String)->String {
        if key == TypeGrouping.other{return "Unregistered, low-volume suffixes; double-click to expand"}
        if key == compilerIndex{return "Compiler indexing records and units (by location)"}
        if isInferred(key){return label(key)}
        #if canImport(UniformTypeIdentifiers)
        if let t=UTType(filenameExtension:key),!t.isDynamic,let name=t.localizedDescription{return name}
        #endif
        return "Filename extension"
    }
    static func needsIdentification(_ key:String)->Bool {
        key == unknown || key == "/executable"
    }
    static func isDetectedType(_ key:String)->Bool {
        signatureKeys.contains(key) && !key.isEmpty
    }

    struct Snapshot {
        let metadata: stat
        let key: String
    }

    static func snapshot(path:String)->Snapshot? {
        var info = stat()
        let status = path.withCString { lstat($0, &info) }
        guard status == 0, (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else { return nil }
        #if canImport(Darwin)
        let modified = "\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec)"
        let changed = "\(info.st_ctimespec.tv_sec):\(info.st_ctimespec.tv_nsec)"
        let created = "\(info.st_birthtimespec.tv_sec):\(info.st_birthtimespec.tv_nsec):\(info.st_gen):\(info.st_flags)"
        #else
        let modified = "\(info.st_mtim.tv_sec):\(info.st_mtim.tv_nsec)"
        let changed = "\(info.st_ctim.tv_sec):\(info.st_ctim.tv_nsec)"
        let created = ""
        #endif
        let key = "v5:\(info.st_dev):\(info.st_ino):\(info.st_size):\(info.st_mode):\(info.st_nlink):\(info.st_uid):\(info.st_gid):\(modified):\(changed):\(created)"
        return Snapshot(metadata:info,key:key)
    }

    static func detect(path:String,expected:Snapshot)->FileTypeDetection {
        #if canImport(Darwin)
        let previousPolicy = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        guard setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES,
                             IOPOL_SCOPE_THREAD,
                             IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0 else {
            return .inaccessible
        }
        defer {
            if previousPolicy >= 0 {
                _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, previousPolicy)
            }
        }
        #endif
        let code = withUnsafePointer(to: expected.metadata) { metadata in
            path.withCString { ms_detect_type_checked($0, metadata) }
        }
        if code < 0 { return .inaccessible }
        if code == 0 { return .noMatch }
        guard Int(code) < signatureKeys.count else { return .noMatch }
        return .identified(signatureKeys[Int(code)])
    }

    /// Context is only used after a successful inspection finds no signature.
    /// These are storage categories, not claims about the underlying format.
    static func contextualUnknown(path:String)->String? {
        let lower=path.lowercased()
        if lower.contains("/cachestorage/") || lower.contains("/webkitcache/") || lower.contains("/networkcache/") {
            return lower.hasSuffix("-blob") || lower.contains("/blobs/") ? "/browser-blob" : "/browser-cache"
        }
        if lower.contains("/blob_storage/") || lower.contains("/indexeddb/") && lower.contains(".blob/"){return "/browser-blob"}
        if lower.contains("/component_crx_cache/") || lower.contains("/code cache/") || lower.contains("/cache/cache_data/"){return "/browser-cache"}
        if lower.contains("/_cacache/content-v2/") || lower.contains("/.cache/pip/http-v2/") || lower.contains("/uv/cache/"){return "/package-cache"}
        return nil
    }

    /// Clang/Swift index stores put per-source records and compilation units in
    /// index/store/vN or Index/DataStore/vN. Their suffixes contain generated
    /// identifiers, not file formats. Match the directory layout, not hash-like
    /// filenames alone, to preserve legitimate uncommon extensions elsewhere.
    static func isCompilerIndexStore(_ parent:String)->Bool {
        guard parent.contains("/records") || parent.contains("/units") else{return false}
        let parts=parent.split(separator:"/")
        guard parts.count>=4 else{return false}
        for i in 0...(parts.count-4) {
            let index=parts[i].lowercased(), store=parts[i+1].lowercased()
            guard index=="index" || index=="index.noindex" else{continue}
            guard store=="store" || store=="datastore" else{continue}
            let version=parts[i+2]
            guard version.first=="v", version.count>1, version.dropFirst().utf8.allSatisfy({$0>=48 && $0<=57}) else{continue}
            let category=parts[i+3]
            if category=="records" || category=="units"{return true}
        }
        return false
    }

    static func classify(name:String,parent:String,mode:UInt32,logical:Int64)->String {
        if isCompilerIndexStore(parent){return compilerIndex}
        let ext=Node.fileExtension(name)
        if !ext.isEmpty {
            // Restrict inference to known storage structures; never classify a
            // legitimate format solely because its suffix resembles a hash.
            let numeric=ext.utf8.allSatisfy{$0>=48 && $0<=57}
            let hex=ext.utf8.count>=8 && ext.utf8.allSatisfy{($0>=48 && $0<=57) || ($0>=97 && $0<=102)}
            let token=ext.utf8.count>=12 && ext.utf8.allSatisfy{($0>=48 && $0<=57) || ($0>=97 && $0<=122) || $0==45 || $0==95} && ext.utf8.contains{$0>=48 && $0<=57}
            if numeric || hex || token {
                let p=parent.lowercased(), lower=name.lowercased()
                if numeric && [".7z.",".zip.",".rar."].contains(where:{lower.contains($0)}){return "/split-archive"}
                if numeric && lower.contains(".log."){return "/rotated-log"}
                if p.contains("/var/db/uuidtext/") || p.hasSuffix("/var/db/uuidtext"){return "/uuidtext"}
                if let key=contextualUnknown(path:p+"/"+lower){return key}
                if p.contains("/library/caches/") || p.hasSuffix("/library/caches") || p.contains("/.cache/") || p.hasSuffix("/.cache"){return "/cache"}
            }
            return ext
        }
        if logical==0{return "/empty"}
        let lower=name.lowercased()
        let p=parent.lowercased()
        if lower=="sleepimage" && (p.hasSuffix("/private/var/vm") || p=="/var/vm"){return "/sleep-image"}
        if p.contains("/var/db/uuidtext/") || p.hasSuffix("/var/db/uuidtext"){return "/uuidtext"}
        if ["readme","license","licence","copying","notice","authors","changelog","changes","history","contributors","copyright","install","news","todo"].contains(lower){return "/documentation"}
        if ["makefile","gnumakefile","dockerfile","containerfile","gemfile","rakefile","procfile","vagrantfile","jenkinsfile","brewfile","podfile","justfile","meson","cmakelists"].contains(lower){return "/build"}
        if ["lock","lockfile","pid"].contains(lower){return "/lock"}
        if [".gitignore",".gitattributes",".gitmodules",".dockerignore",".npmrc",".yarnrc",".zshrc",".zprofile",".bashrc",".bash_profile",".profile",".vimrc",".editorconfig",".env",".ds_store",".netrc",".sshconfig","config","settings","preferences","known_hosts","authorized_keys"].contains(lower){return "/config"}
        if mode&0o111 != 0{return "/executable"}
        if p.contains("/.git/objects/") || p.hasSuffix("/.git/objects"){return "/git"}
        if p.contains("/library/caches/") || p.hasSuffix("/library/caches") || p.contains("/.cache/") || p.hasSuffix("/.cache"){return "/cache"}
        return unknown
    }
}