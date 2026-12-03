import Foundation

/// Largest storage categories receive a dedicated, perceptually spaced colour.
/// The remaining types share a separate palette, keeping rendering batchable.
public struct TypeColors: Sendable, Equatable {
    public static let primary:[UInt32] = [
        0x4A90FF,0xD2F56A,0xEFC9F0,0xFF5C5C,0xEDAC49,0x34D1C6,
        0x9E5BD2,0xA45B43,0x5CA449,0xF28BC4,0x7CD957,0x3F71BF,
        0xB886F8,0xC04E91,0x64B5F6,0x97E6AE,0x37A8A1,0xA8C7E8,
        0xF7B6A1,0xFFD64D,0xD77D80,0xFF8A40,0x9C7B50,0xC1A0E5
    ]
    public static let secondary:[UInt32] = [
        0xE6E6A0,0x8A6FBD,0x8C8FFF,0x7B8E3B,0x5CBAA9,0x00B8E5,
        0x5398A8,0xDC84B2,0x6EABD6,0xA4D4F1,0xE0B3C3,0xD4B776,
        0x9EBF72,0x9B93D1,0x6BB6A3,0xD8AE95,0xA9ACC7,0xB2D5CF,
        0xE4D8AA,0xEAB2E1,0x93B2A8,0xDDAA67,0xC1A2A2,0x83A2D1
    ]
    public static let hex = primary+secondary+[0x929292,0x626262]
    private let ranks:[String:Int]
    private let grouping:TypeGrouping?
    public init(stats:[ExtensionStat]=[],grouping:TypeGrouping?=nil) {
        self.grouping=grouping
        let sorted=stats.filter{$0.bytes>0 && !Self.neutral($0.ext)}.sorted {
            $0.bytes == $1.bytes ? $0.ext < $1.ext : $0.bytes > $1.bytes
        }
        ranks=Dictionary(uniqueKeysWithValues:sorted.prefix(Self.primary.count).enumerated().map{($0.element.ext,$0.offset)})
    }
    private static func neutral(_ key:String)->Bool {key.isEmpty || key==FileType.unknown || key=="/empty" || key==TypeGrouping.other}
    public func index(for rawKey:String)->Int {
        let key=grouping?.key(rawKey) ?? rawKey
        if key=="/empty"{return Self.hex.count-1}
        if Self.neutral(key){return Self.hex.count-2}
        if let rank=ranks[key]{return rank}
        let hash=key.utf8.reduce(UInt64(14695981039346656037)){($0 ^ UInt64($1)) &* 1099511628211}
        return Self.primary.count+Int(hash%UInt64(Self.secondary.count))
    }
    public static func darkText(at index:Int)->Bool {
        let h=hex[index]
        func linear(_ c:UInt32)->Double{
            let x=Double(c)/255
            return x<=0.04045 ? x/12.92 : pow((x+0.055)/1.055,2.4)
        }
        let l=0.2126*linear((h>>16)&255)+0.7152*linear((h>>8)&255)+0.0722*linear(h&255)
        return l>0.179
    }
}
