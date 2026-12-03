import Foundation
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

// Extension membership derived from mime-db v1.54.0 (MIT); see NOTICE.md.
// MIME types are not assumed to be interchangeable file formats.
enum FormatCatalog {
    private static let mimeExtensions = Set("""
123 1km 210 3dml 3ds 3g2 3gp 3gpp 3mf 7z aab aac aam aas abw ac acc ace acu acutc adp adts aep afm afp age
ahead ai aif aifc aiff air ait ami aml amlx amr apk apng appcache appinstaller application appx appxbundle apr
arc arj asc asf asm aso asx atc atom atomcat atomdeleted atomsvc atx au avci avcs avi avif aw azf azs azv azw
b16 bary bat bcpio bdf bdm bdo bdoc bed bh2 bin blb blend blorb bmi bmml bmp book box boz bpk brush brushset
bsp btf btif buffer bz bz2 c c11amc c11amz c4d c4f c4g c4p c4u cab caf cap car cat cb7 cba cbr cbt cbz cc cco
cct ccxml cdbcmsg cdf cdfx cdkey cdmia cdmic cdmid cdmio cdmiq cdx cdxml cdy cer cfs cgm chat chm chrt cif cii
cil cjs cla class cld clkk clkp clkt clkw clkx clp cmc cmdf cml cmp cmx cod coffee com conf cpio cpl cpp cpt
crd crl crt crx cryptonote csh csl csml csp css cst csv cu curl cwl cww cxt cxx dae daf dart dataless davmount
dbf dbk dcm dcmp dcr dcurl dd2 ddd ddf dds deb def deploy der dfac dgc dib dic dir dis disposition-
notification dist distz djv djvu dll dmg dmp dms dna dng doc docm docx dot dotm dotx dp dpg dpx dra drle drm
dsc dssc dtb dtd dts dtshd dump dvb dvi dwd dwf dwg dxf dxp dxr ear ecelp4800 ecelp7470 ecelp9600 ecma edm edx
efif ei6 elc emf eml emma emotionml emz eol eot eps epub es3 esa esf et3 etx eva evy exe exi exp exr ext ez
ez2 ez3 f f4v f77 f90 fbs fbx fcdt fcs fdf fdt fe_launch fg5 fgd fh fh4 fh5 fh7 fhc fig fits flac fli flo flv
flw flx fly fm fnc fo for fpx frame fsc fst ftc fti fvt fxp fxpl fzs g2w g3 g3w gac gam gbr gca gdl gdoc gdraw
ged geo geojson gex gform ggb ggs ggt ghf gif gim gjam glb gltf gmap gml gmx gnumeric gph gpx gqf gqs gram
gramps gre grv grxml gscript gsf gsheet gsite gslides gtar gtm gtw gv gxf gxt gz h h261 h263 h264 hal hbci hbs
hdd hdf heic heics heif heifs hej2 held hh hjson hlp hpgl hpid hps hqx htc htke htm html hvd hvp hvs i2g icc
ice icm ico ics ief ifb ifm iges igl igm igs igx iif img imp ims in ini ink inkml install iota ipfix ipk ipynb
irm irp iso itp its ivp ivu jad jade jaii jais jam jar jardiff java jfif jhc jisp jls jlt jng jnlp joda jp2
jpe jpeg jpf jpg jpg2 jpgm jpgv jph jpm jpx js json json5 jsonld jsonml jsx jt jxl jxr jxra jxrs jxs jxsc jxsi
jxss kar karbon kdbx key kfo kia kml kmz kne knp kon kpr kpt kpxx ksp ktr ktx ktx2 ktz kwd kwt lasxml latex
lbd lbe les less lgr lha link66 list list3820 listafp litcoffee lnk log lostxml lottie lrf lrm ltf lua luac
lvp lwp lzh m13 m14 m1v m21 m2a m2t m2ts m2v m3a m3u m3u8 m4a m4b m4p m4s m4u m4v ma mads maei mag maker man
manifest map mar markdown mathml mb mbk mbox mc1 mcd mcurl md mdb mdi mdx me mesh meta4 metalink mets mfm mft
mgp mgz mht mhtml mid midi mie mif mime mj2 mjp2 mjs mk3d mka mkd mks mkv mlp mmd mmf mml mmr mng mny mobi
mods mov movie mp2 mp21 mp2a mp3 mp4 mp4a mp4s mp4v mpc mpd mpe mpeg mpf mpg mpg4 mpga mpkg mpm mpn mpp mpt
mpy mqy mrc mrcx ms mscml mseed mseq msf msg msh msi msix msixbundle msl msm msp msty mtl mts mus musd
musicxml mvb mvt mwf mxf mxl mxmf mxml mxs mxu n-gage n3 nb nbp nc ncx nfo ngdat nitf nlu nml nnd nns nnw npx
nq nsc nsf nt ntf numbers nzb oa2 oa3 oas obd obgx obj oda odb odc odf odft odg odi odm odp ods odt oga ogex
ogg ogv ogx omdoc one onea onepkg onetmp onetoc onetoc2 opf opml oprc opus org osf osfpvg osm otc otf otg oth
oti otp ots ott ova ovf owl oxps oxt p p10 p12 p21 p7b p7c p7m p7r p7s p8 pac pages pas paw pbd pbm pcap pcf
pcl pclxl pct pcurl pcx pdb pde pdf pem pfa pfb pfm pfr pfx pgm pgn pgp php pic pkg pki pkipath pkpass pl plb
plc plf pls pm pml png pnm portpkg pot potm potx ppam ppd ppm pps ppsm ppsx ppt pptm pptx pqa prc pre prf
provx ps psb psd psf pskcxml pti ptid pub pvb pwn pya pyo pyox pyv qam qbo qfx qps qt qwd qwt qxb qxd qxl qxt
ra ram raml rapd rar ras rcprofile rdf rdz relo rep res rgb rif rip ris rl rlc rld rm rmi rmp rms rmvb rnc rng
roa roff rp9 rpm rpss rpst rq rs rsat rsd rsheet rss rtf rtx run rusd s s3m saf sass sbml sc scd scm scq scs
scss scurl sda sdc sdd sdkd sdkm sdp sdw sea see seed sema semd semf senmlx sensmlx ser setpay setreg sfd-
hdstx sfs sfv sgi sgl sgm sgml sh shar shex shf shtml sid sieve sig sil silo sis sisx sit sitx siv skd skm skp
skt sldm sldx slim slm sls slt sm smf smi smil smv smzip snd snf so spc spdx spf spl spot spp spq spx sql src
srt sru srx ssdl sse ssf ssml st stc std step stf sti stk stl stp stpnc stpx stpxz stpz str stw styl stylus
sub sus susp sv4cpio sv4crc svc svd svg svgz swa swf swi swidtag sxc sxd sxg sxi sxm sxw t t3 t38 taglet tao
tap tar tcap tcl td teacher tei teicorpus tex texi texinfo text tfi tfm tfx tga thmx tif tiff tk tmo toml
torrent tpl tpt tr tra trig trm ts tsd tsv ttc ttf ttl ttml twd twds txd txf txt u32 u3d u8dsn u8hdr u8mdn
u8msg ubj udeb ufd ufdl ulx umj unityweb uo uoml uri uris urls usda usdz ustar utz uu uva uvd uvf uvg uvh uvi
uvm uvp uvs uvt uvu uvv uvva uvvd uvvf uvvg uvvh uvvi uvvm uvvp uvvs uvvt uvvu uvvv uvvx uvvz uvx uvz vbox
vbox-extpack vcard vcd vcf vcg vcs vcx vdi vds vdx vhd vis viv vmdk vob vor vox vrml vsd vsdx vsf vss vst vsw
vtf vtt vtu vtx vxml w3d wad wadl war wasm wav wax wbmp wbs wbxml wcm wdb wdp weba webapp webm webmanifest
webp wg wgsl wgt wif wks wm wma wmd wmf wml wmlc wmls wmlsc wmv wmx wmz woff woff2 wpd wpl wps wqd wri wrl wsc
wsdl wspolicy wtb wvx x32 x3d x3db x3dbz x3dv x3dvz x3dz x_b x_t xaml xap xar xav xbap xbd xbm xca xcs xdcf
xdf xdm xdp xdssc xdw xel xenc xer xfdf xfdl xht xhtm xhtml xhvml xif xla xlam xlc xlf xlm xls xlsb xlsm xlsx
xlt xltm xltx xlw xm xml xns xo xop xpi xpl xpm xpr xps xpw xpx xsd xsf xsl xslt xsm xspf xul xvm xvml xwd xyz
xz yaml yang yin yml ymp z1 z2 z3 z4 z5 z6 z7 z8 zaz zip zir zirz zmm
""".split(whereSeparator: { $0.isWhitespace }).map(String.init))
    // Formats often absent from macOS's UTI registry.
    private static let supplemental = Set("""
step stp iges igs stl obj gltf glb fbx dae blend brep fcstd sldprt sldasm dwg dxf
kicad_mod kicad_sym kicad_pcb kicad_sch kicad_pro sch brd ger gbr dsn pcb
pyi pyx pxd pyd toml yaml yml jsonl ndjson avro arrow parquet feather npy npz
safetensors gguf onnx h5 hdf5 fits fit fts mat nc netcdf grib grib2 vtu vtk
strings stringsdict tbd swift swiftdoc swiftmodule swiftinterface rs tsx cts mts cjs mjs
cmake make mk ninja pch pcm o a so dylib wasm elc el tex sty cls bib dtx tfm afm
po mo resjson woff woff2 map cfg ini db sqlite sqlite3 sql journal tracev3 asar vscdb pak
zst xz bz2 lz4 lzma rar 7z tar gz mrpack unitypackage mca
""".split(whereSeparator: { $0.isWhitespace }).map(String.init))
    private static let aliases = [
        "jpg":"jpeg","jpe":"jpeg","tif":"tiff","htm":"html","yml":"yaml",
        "stp":"step","igs":"iges","sqlite3":"sqlite","tgz":"tar.gz",
        "tbz2":"tar.bz2","txz":"tar.xz"
    ]
    private static let detected = [
        "/jpeg":"jpeg","/png":"png","/gif":"gif","/pdf":"pdf","/sqlite":"sqlite",
        "/zip":"zip","/gzip":"gz","/bzip":"bz2","/xz":"xz","/tar":"tar",
        "/webp":"webp","/wave":"wav","/flac":"flac","/mp3":"mp3","/7z":"7z",
        "/zstd":"zst","/rar":"rar","/tiff":"tiff","/wasm":"wasm","/psd":"psd",
        "/parquet":"parquet","/numpy":"npy","/hdf5":"hdf5","/bmp":"bmp","/jpeg2000":"jp2","/gguf":"gguf","/netcdf":"nc","/fits":"fits","/lzip":"lz","/lz4":"lz4","/midi":"mid","/blender":"blend"
    ]
    static func resolve(_ key:String)->(key:String,known:Bool) {
        if let canonical=detected[key] { return (canonical,true) }
        if FileType.isInferred(key) { return (key,true) }
        if let alias=aliases[key] { return (alias,true) }
        #if canImport(UniformTypeIdentifiers)
        if let t=UTType(filenameExtension:key), !t.isDynamic {
            // Avoid generic UTIs collapsing distinct formats into a single category.
            if !["public.data","public.item","public.content","public.text","public.plain-text","public.source-code","public.archive","public.image","public.audio","public.movie","public.audiovisual-content","public.executable","public.database","public.composite-content"].contains(t.identifier),
               let preferred=t.preferredFilenameExtension?.lowercased(), !preferred.isEmpty,
               UTType(filenameExtension:preferred)?.identifier == t.identifier {
                return (aliases[preferred] ?? preferred,true)
            }
            return (key,true)
        }
        #endif
        return (key,mimeExtensions.contains(key) || supplemental.contains(key))
    }
    static func displayKey(_ key:String)->String { detected[key] ?? aliases[key] ?? key }
}

/// A scan-local presentation mapping. No original file names or classification
/// keys are mutated. Expanding the group exposes its exact member suffixes.
public struct TypeGrouping: Sendable, Equatable {
    public static let other = "/other-unregistered"
    public let mapping:[String:String]
    public init(logical:[ExtensionStat],allocated:[ExtensionStat]) {
        let allocation=Dictionary(uniqueKeysWithValues:allocated.map{($0.ext,$0.bytes)})
        var map:[String:String]=[:]
        let total=max(logical.reduce(Int64(0)){$0+$1.bytes},allocated.reduce(Int64(0)){$0+$1.bytes})
        // Keep any unregistered type with substantial storage or frequency.
        // On small scans the threshold scales down; never exceed 50 MB.
        let threshold=max(Int64(64_000),min(Int64(50_000_000),total/4_000))
        for row in logical {
            let f=FormatCatalog.resolve(row.ext)
            let bytes=max(row.bytes,allocation[row.ext] ?? 0)
            if !f.known && row.count<1000 && bytes<threshold { map[row.ext]=Self.other }
            else if f.key != row.ext { map[row.ext]=f.key }
        }
        self.mapping=map
    }
    public func key(_ raw:String)->String { mapping[raw] ?? FormatCatalog.displayKey(raw) }
    public func grouped(_ raw:[ExtensionStat])->[ExtensionStat] {
        var sums:[String:(Int64,Int)]=[:]
        for r in raw { let k=key(r.ext); let old=sums[k] ?? (0,0); sums[k]=(old.0+r.bytes,old.1+r.count) }
        return sums.map{ExtensionStat(ext:$0.key,bytes:$0.value.0,count:$0.value.1)}
            .sorted{$0.bytes == $1.bytes ? $0.ext < $1.ext : $0.bytes > $1.bytes}
    }
    public func rawKeys(_ selected:Set<String>,in raw:[ExtensionStat])->Set<String> {
        Set(raw.lazy.filter{selected.contains($0.ext) || selected.contains(key($0.ext))}.map(\.ext))
    }
    public func members(_ raw:[ExtensionStat])->[ExtensionStat] {
        raw.filter{key($0.ext)==Self.other}
    }
}
