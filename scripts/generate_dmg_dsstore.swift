import Darwin
import Foundation

// Генератор бинарного `.DS_Store` (Bud1) для оформления DMG-установщика без AppleScript/Finder.
private struct DataWriter {
    var data = Data()
    mutating func u8(_ v: UInt8) { data.append(v) }
    mutating func u16(_ v: UInt16) { var be = v.bigEndian; data.append(Data(bytes: &be, count: 2)) }
    mutating func i16(_ v: Int16) { var be = v.bigEndian; data.append(Data(bytes: &be, count: 2)) }
    mutating func u32(_ v: UInt32) { var be = v.bigEndian; data.append(Data(bytes: &be, count: 4)) }
    mutating func ascii(_ s: String, fixedLength: Int? = nil) {
        let raw = Array(s.utf8)
        if let fixed = fixedLength {
            data.append(contentsOf: raw.prefix(fixed))
            if raw.count < fixed { data.append(Data(count: fixed - raw.count)) }
        } else {
            data.append(contentsOf: raw)
        }
    }
    mutating func pascal(_ s: String, totalBytes: Int) {
        let bytes = Array(s.utf8).prefix(totalBytes - 1)
        u8(UInt8(bytes.count))
        data.append(contentsOf: bytes)
        let pad = totalBytes - 1 - bytes.count
        if pad > 0 { data.append(Data(count: pad)) }
    }
    mutating func utf16BE(_ s: String) {
        for unit in s.utf16 { u16(unit) }
    }
}

private func hfsSeconds(from ts: timespec) -> UInt32 {
    let hfsOffset: Int64 = 2_082_844_800 // Секунды между 1904-01-01 и 1970-01-01.
    let total = Int64(ts.tv_sec) + hfsOffset
    return UInt32(clamping: max(0, total))
}

private func fileStat(_ path: String) -> Darwin.stat {
    var st = Darwin.stat()
    Darwin.lstat(path, &st)
    return st
}

private func buildCarbonAlias(mountPoint: String, backgroundPath: String) -> Data {
    let bgURL = URL(fileURLWithPath: backgroundPath)
    let parentURL = bgURL.deletingLastPathComponent()
    let volStat = fileStat(mountPoint)
    let parentStat = fileStat(parentURL.path)
    let fileStatInfo = fileStat(bgURL.path)
    let volName = URL(fileURLWithPath: mountPoint).lastPathComponent
    let parentName = parentURL.lastPathComponent
    let targetName = bgURL.lastPathComponent

    var w = DataWriter()
    w.u32(0) // appInfo
    let sizeOffset = w.data.count
    w.u16(0) // placeholder для recordSize
    w.u16(2) // version 2
    w.u16(0) // kind = file
    w.pascal(volName, totalBytes: 28)
    w.u32(hfsSeconds(from: volStat.st_birthtimespec))
    w.ascii("H+", fixedLength: 2)
    w.u16(5) // diskType = other/ejectable
    w.u32(UInt32(truncatingIfNeeded: parentStat.st_ino))
    w.pascal(targetName, totalBytes: 64)
    w.u32(UInt32(truncatingIfNeeded: fileStatInfo.st_ino))
    w.u32(hfsSeconds(from: fileStatInfo.st_birthtimespec))
    w.u32(0) // creator
    w.u32(0) // type
    w.i16(-1) // nlvlFrom
    w.i16(-1) // nlvlTo
    w.u32(0x0000_0D02) // volumeAttributes
    w.u16(0) // fsID
    w.data.append(Data(count: 10))

    func appendTag(_ tag: UInt16, payload: Data) {
        w.u16(tag)
        w.u16(UInt16(payload.count))
        w.data.append(payload)
        if payload.count % 2 != 0 { w.u8(0) }
    }
    func utf16Tagged(_ s: String) -> Data {
        var tw = DataWriter()
        tw.u16(UInt16(s.utf16.count))
        tw.utf16BE(s)
        return tw.data
    }

    appendTag(0, payload: Data(parentName.utf8))
    appendTag(2, payload: Data("\(volName):\(parentName):\(targetName)".utf8))
    appendTag(14, payload: utf16Tagged(targetName))
    appendTag(15, payload: utf16Tagged(volName))
    appendTag(18, payload: Data("/\(parentName)/\(targetName)".utf8))
    appendTag(19, payload: Data(mountPoint.utf8))
    w.u16(0xFFFF)
    w.u16(0)

    var totalSizeBE = UInt16(w.data.count).bigEndian
    withUnsafeBytes(of: &totalSizeBE) { ptr in
        w.data.replaceSubrange(sizeOffset..<(sizeOffset + 2), with: ptr)
    }
    return w.data
}

private enum DSRecordValue {
    case blob(Data)
    case fourCharType(String)
}

private struct DSRecord {
    let filename: String
    let structureID: String
    let value: DSRecordValue
}

private func buildDSStoreData(mountPoint: String, backgroundPath: String) throws -> (data: Data, bookmarkSize: Int, aliasSize: Int) {
    let bwspDict: [String: Any] = [
        "ContainerShowSidebar": false,
        "ShowPathbar": false,
        "ShowSidebar": false,
        "ShowStatusBar": false,
        "ShowTabView": false,
        "ShowToolbar": false,
        "SidebarWidth": 0,
        "WindowBounds": "{{140, 120}, {800, 528}}"
    ]
    let bwspPlist = try PropertyListSerialization.data(fromPropertyList: bwspDict, format: .binary, options: 0)
    let bgBookmark = try URL(fileURLWithPath: backgroundPath).bookmarkData(
        options: [],
        includingResourceValuesForKeys: nil,
        relativeTo: nil
    )
    let bgAlias = buildCarbonAlias(mountPoint: mountPoint, backgroundPath: backgroundPath)
    let icvpDict: [String: Any] = [
        "arrangeBy": "none",
        "backgroundColorBlue": 1.0,
        "backgroundColorGreen": 1.0,
        "backgroundColorRed": 1.0,
        "backgroundImageAlias": bgAlias,
        "backgroundImageBookmark": bgBookmark,
        "backgroundType": 2,
        "gridOffsetX": 0.0,
        "gridOffsetY": 0.0,
        "gridSpacing": 100.0,
        "iconSize": 104.0,
        "labelOnBottom": true,
        "showIconPreview": true,
        "showItemInfo": false,
        "textSize": 13.0,
        "viewOptionsVersion": 1
    ]
    let icvpPlist = try PropertyListSerialization.data(fromPropertyList: icvpDict, format: .binary, options: 0)

    func ilocData(x: UInt32, y: UInt32) -> Data {
        var lw = DataWriter()
        lw.u32(x); lw.u32(y); lw.u32(0xFFFF_FFFF); lw.u32(0xFFFF_0000)
        return lw.data
    }

    let records = [
        DSRecord(filename: ".", structureID: "bwsp", value: .blob(bwspPlist)),
        DSRecord(filename: ".", structureID: "icvp", value: .blob(icvpPlist)),
        DSRecord(filename: ".", structureID: "vstl", value: .fourCharType("icnv")),
        DSRecord(filename: "Applications", structureID: "Iloc", value: .blob(ilocData(x: 660, y: 345))),
        DSRecord(filename: "MacComander.app", structureID: "Iloc", value: .blob(ilocData(x: 140, y: 345)))
    ].sorted {
        let lhs = $0.filename.lowercased(), rhs = $1.filename.lowercased()
        return lhs == rhs ? $0.structureID < $1.structureID : lhs < rhs
    }

    var leaf = DataWriter()
    leaf.u32(0) // P = 0 (leaf node)
    leaf.u32(UInt32(records.count))
    for rec in records {
        leaf.u32(UInt32(rec.filename.utf16.count))
        leaf.utf16BE(rec.filename)
        leaf.ascii(rec.structureID, fixedLength: 4)
        switch rec.value {
        case .blob(let payload):
            leaf.ascii("blob", fixedLength: 4)
            leaf.u32(UInt32(payload.count))
            leaf.data.append(payload)
        case .fourCharType(let code):
            leaf.ascii("type", fixedLength: 4)
            leaf.ascii(code, fixedLength: 4)
        }
    }
    guard leaf.data.count <= 8192 else {
        throw NSError(domain: "DSStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "Block 2 overflow: \(leaf.data.count)"])
    }

    var buf = Data(count: 0x4000)
    var bud = DataWriter()
    bud.ascii("Bud1", fixedLength: 4)
    bud.u32(0x0800); bud.u32(2048); bud.u32(0x0800)
    buf.replaceSubrange(0..<bud.data.count, with: bud.data)

    var rootBlock = DataWriter()
    rootBlock.u32(3); rootBlock.u32(0)
    let addrs: [UInt32] = [0x080B, 0x1005, 0x200D]
    for i in 0..<256 { rootBlock.u32(i < addrs.count ? addrs[i] : 0) }
    rootBlock.u32(1)
    rootBlock.u8(4); rootBlock.ascii("DSDB", fixedLength: 4); rootBlock.u32(1)
    let freeLists: [Int: [UInt32]] = [
        5: [0x0020, 0x1020], 6: [0x0040, 0x1040], 7: [0x0080, 0x1080],
        8: [0x0100, 0x1100], 9: [0x0200, 0x1200], 10: [0x0400, 0x1400], 11: [0x1800]
    ]
    for k in 0..<32 {
        let items = freeLists[k] ?? []
        rootBlock.u32(UInt32(items.count))
        for addr in items { rootBlock.u32(addr) }
    }
    buf.replaceSubrange(0x0800..<(0x0800 + rootBlock.data.count), with: rootBlock.data)

    var superBlock = DataWriter()
    superBlock.u32(2); superBlock.u32(0); superBlock.u32(UInt32(records.count)); superBlock.u32(1); superBlock.u32(8192)
    buf.replaceSubrange(0x1000..<(0x1000 + superBlock.data.count), with: superBlock.data)
    buf.replaceSubrange(0x2000..<(0x2000 + leaf.data.count), with: leaf.data)

    var file = DataWriter()
    file.u32(1)
    file.data.append(buf)
    return (file.data, bgBookmark.count, bgAlias.count)
}

guard CommandLine.arguments.count == 3 else {
    fputs("Использование: swift generate_dmg_dsstore.swift <mountPoint> <backgroundPath>\n", stderr)
    exit(1)
}
let mountPoint = CommandLine.arguments[1]
let backgroundPath = CommandLine.arguments[2]
let result = try buildDSStoreData(mountPoint: mountPoint, backgroundPath: backgroundPath)
let outURL = URL(fileURLWithPath: mountPoint).appendingPathComponent(".DS_Store")
try result.data.write(to: outURL, options: .atomic)
print("Создан \(outURL.path): \(result.data.count) байт (bookmark=\(result.bookmarkSize), alias=\(result.aliasSize))")
