import Foundation

enum ControllerPatchError: LocalizedError {
    case invalidAssembly(String)
    case unsafeOperation(String)

    var errorDescription: String? {
        switch self {
        case .invalidAssembly(let detail):
            return "游戏文件不受支持：\(detail)"
        case .unsafeOperation(let detail):
            return detail
        }
    }
}

enum AssemblyInspection {
    case unpatched(Data)
    case patched
}

enum AssemblyPatch {
    static let originalNames = [
        "Microsoft Wireless 360 Controller",
        "Mad Catz, Inc. Mad Catz FPS Pro GamePad",
        "Mad Catz, Inc. MadCatz Call of Duty GamePad",
        "\u{00a9}Microsoft Corporation Controller",
    ]
    static let replacementNames = (1...4).map { "Microsoft GamePad-\($0)" }

    private struct Entry {
        let offset: Int
        let prefixLength: Int
        let payloadLength: Int
    }

    static func inspect(_ data: Data) throws -> AssemblyInspection {
        let bytes = [UInt8](data)
        let entries = try findControllerStrings(in: bytes)
        let originals = originalNames.map { entries[$0] ?? [] }
        let replacements = replacementNames.map { entries[$0] ?? [] }

        if originals.allSatisfy({ $0.count == 1 }) && replacements.allSatisfy({ $0.isEmpty }) {
            var patched = bytes
            for index in originalNames.indices {
                let entry = originals[index][0]
                guard entry.prefixLength == 1,
                      let encoded = replacementNames[index].data(using: .utf16LittleEndian),
                      encoded.count + 1 <= entry.payloadLength,
                      encoded.count + 1 < 128 else {
                    throw ControllerPatchError.invalidAssembly("手柄名称的位置或长度与预期不符。")
                }

                var replacement = [UInt8](repeating: 0, count: entry.prefixLength + entry.payloadLength)
                replacement[0] = UInt8(encoded.count + 1)
                replacement.replaceSubrange(1..<(1 + encoded.count), with: encoded)
                replacement[1 + encoded.count] = 1
                patched.replaceSubrange(entry.offset..<(entry.offset + replacement.count), with: replacement)
            }
            return .unpatched(Data(patched))
        }

        if originals.allSatisfy({ $0.isEmpty }) && replacements.allSatisfy({ $0.count == 1 }) {
            return .patched
        }

        throw ControllerPatchError.invalidAssembly("手柄配置不完整或已被其他工具修改；请先在 Steam 中验证游戏文件。")
    }

    private static func findControllerStrings(in bytes: [UInt8]) throws -> [String: [Entry]] {
        func check(_ offset: Int, _ length: Int, within end: Int? = nil) throws {
            let limit = end ?? bytes.count
            guard offset >= 0, length >= 0, limit >= 0, limit <= bytes.count,
                  offset <= limit, length <= limit - offset else {
                throw ControllerPatchError.invalidAssembly("程序集结构不完整。")
            }
        }

        func u16(_ offset: Int) throws -> Int {
            try check(offset, 2)
            return Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
        }

        func u32(_ offset: Int) throws -> Int {
            try check(offset, 4)
            return Int(bytes[offset])
                | (Int(bytes[offset + 1]) << 8)
                | (Int(bytes[offset + 2]) << 16)
                | (Int(bytes[offset + 3]) << 24)
        }

        try check(0, 64)
        guard bytes[0] == 0x4d, bytes[1] == 0x5a else {
            throw ControllerPatchError.invalidAssembly("不是 .NET 程序集。")
        }
        let pe = try u32(0x3c)
        try check(pe, 24)
        guard Array(bytes[pe..<(pe + 4)]) == [0x50, 0x45, 0, 0] else {
            throw ControllerPatchError.invalidAssembly("程序集的 PE 标头无效。")
        }
        let sectionCount = try u16(pe + 6)
        let optionalSize = try u16(pe + 20)
        let optional = pe + 24
        guard sectionCount > 0, sectionCount <= 96 else {
            throw ControllerPatchError.invalidAssembly("程序集的区段数量无效。")
        }
        try check(optional, optionalSize)
        let magic = try u16(optional)
        let directoryBase: Int
        let countOffset: Int
        switch magic {
        case 0x10b:
            directoryBase = 96
            countOffset = 92
        case 0x20b:
            directoryBase = 112
            countOffset = 108
        default:
            throw ControllerPatchError.invalidAssembly("程序集格式未知。")
        }
        guard optionalSize >= directoryBase + 15 * 8,
              try u32(optional + countOffset) >= 15 else {
            throw ControllerPatchError.invalidAssembly("找不到 .NET 运行时标头。")
        }

        let sections = optional + optionalSize
        try check(sections, sectionCount * 40)
        func fileOffset(for rva: Int, length: Int) throws -> Int {
            for index in 0..<sectionCount {
                let section = sections + index * 40
                let virtualAddress = try u32(section + 12)
                let rawSize = try u32(section + 16)
                let rawOffset = try u32(section + 20)
                guard rva >= virtualAddress else { continue }
                let delta = rva - virtualAddress
                guard delta <= rawSize, length <= rawSize - delta else { continue }
                let result = rawOffset + delta
                try check(result, length)
                return result
            }
            throw ControllerPatchError.invalidAssembly("程序集的元数据位置无效。")
        }

        let cliRVA = try u32(optional + directoryBase + 14 * 8)
        let cli = try fileOffset(for: cliRVA, length: 16)
        let metadataRVA = try u32(cli + 8)
        let metadataSize = try u32(cli + 12)
        let metadata = try fileOffset(for: metadataRVA, length: metadataSize)
        let metadataEnd = metadata + metadataSize
        try check(metadata, 16, within: metadataEnd)
        guard Array(bytes[metadata..<(metadata + 4)]) == [0x42, 0x53, 0x4a, 0x42] else {
            throw ControllerPatchError.invalidAssembly(".NET 元数据标头无效。")
        }
        let versionLength = try u32(metadata + 12)
        guard versionLength <= metadataSize - 16 else {
            throw ControllerPatchError.invalidAssembly(".NET 版本信息无效。")
        }
        var cursor = metadata + ((16 + versionLength + 3) & ~3)
        try check(cursor, 4, within: metadataEnd)
        let streamCount = try u16(cursor + 2)
        cursor += 4
        guard streamCount > 0, streamCount <= 64 else {
            throw ControllerPatchError.invalidAssembly(".NET 元数据流数量无效。")
        }

        var userStrings: Range<Int>?
        for _ in 0..<streamCount {
            try check(cursor, 8, within: metadataEnd)
            let offset = try u32(cursor)
            let length = try u32(cursor + 4)
            let nameStart = cursor + 8
            var nameEnd = nameStart
            while nameEnd < metadataEnd, nameEnd - nameStart < 32, bytes[nameEnd] != 0 {
                nameEnd += 1
            }
            guard nameEnd < metadataEnd, nameEnd - nameStart < 32, bytes[nameEnd] == 0 else {
                throw ControllerPatchError.invalidAssembly(".NET 元数据流名称无效。")
            }
            guard offset <= metadataSize, length <= metadataSize - offset else {
                throw ControllerPatchError.invalidAssembly(".NET 元数据流超出文件范围。")
            }
            if String(bytes: bytes[nameStart..<nameEnd], encoding: .ascii) == "#US" {
                guard userStrings == nil, length > 0 else {
                    throw ControllerPatchError.invalidAssembly("手柄名称数据无效。")
                }
                userStrings = (metadata + offset)..<(metadata + offset + length)
            }
            cursor += (8 + (nameEnd - nameStart) + 1 + 3) & ~3
            try check(cursor, 0, within: metadataEnd)
        }
        guard let heap = userStrings, bytes[heap.lowerBound] == 0 else {
            throw ControllerPatchError.invalidAssembly("找不到手柄名称数据。")
        }

        let wanted = Set(originalNames + replacementNames)
        let wantedLengths = Set(wanted.map { $0.utf16.count * 2 })
        var found: [String: [Entry]] = [:]
        cursor = heap.lowerBound + 1
        while cursor < heap.upperBound {
            let first = bytes[cursor]
            let prefixLength: Int
            let payloadLength: Int
            if first & 0x80 == 0 {
                prefixLength = 1
                payloadLength = Int(first)
            } else if first & 0xc0 == 0x80 {
                prefixLength = 2
                try check(cursor, prefixLength, within: heap.upperBound)
                payloadLength = (Int(first & 0x3f) << 8) | Int(bytes[cursor + 1])
            } else if first & 0xe0 == 0xc0 {
                prefixLength = 4
                try check(cursor, prefixLength, within: heap.upperBound)
                payloadLength = (Int(first & 0x1f) << 24)
                    | (Int(bytes[cursor + 1]) << 16)
                    | (Int(bytes[cursor + 2]) << 8)
                    | Int(bytes[cursor + 3])
            } else {
                throw ControllerPatchError.invalidAssembly("手柄名称数据格式无效。")
            }
            try check(cursor, prefixLength + payloadLength, within: heap.upperBound)
            if payloadLength == 0 {
                cursor += prefixLength
                continue
            }
            guard payloadLength % 2 == 1 else {
                throw ControllerPatchError.invalidAssembly("手柄名称数据长度无效。")
            }
            let textLength = payloadLength - 1
            if wantedLengths.contains(textLength) {
                let start = cursor + prefixLength
                let stringData = Data(bytes[start..<(start + textLength)])
                if let string = String(data: stringData, encoding: .utf16LittleEndian), wanted.contains(string) {
                    found[string, default: []].append(
                        Entry(offset: cursor, prefixLength: prefixLength, payloadLength: payloadLength)
                    )
                }
            }
            cursor += prefixLength + payloadLength
        }
        return found
    }
}
