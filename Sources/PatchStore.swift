import CryptoKit
import Darwin
import Foundation

enum StoredPatchState {
    case unpatched
    case patched
    case unknownPatch
}

enum ApplyResult {
    case applied
    case alreadyApplied
}

enum RestoreResult {
    case restored
    case alreadyRestored
}

private struct BackupManifest: Codable {
    let version: Int
    let assemblyPath: String
    let originalHash: String
    let patchedHash: String
}

struct PatchStore {
    let root: URL
    private let files = FileManager.default
    private let ensureGameClosed: () throws -> Void

    init(root: URL, ensureGameClosed: @escaping () throws -> Void = PatchStore.checkGameClosed) {
        self.root = root
        self.ensureGameClosed = ensureGameClosed
    }

    static var defaultRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/OC2ControllerFix", isDirectory: true)
    }

    func state(of assembly: URL) throws -> StoredPatchState {
        let target = try canonicalAssembly(assembly)
        let current = try Data(contentsOf: target)
        switch try AssemblyPatch.inspect(current) {
        case .unpatched:
            return .unpatched
        case .patched:
            guard let manifest = try readManifest(for: target),
                  digest(current) == manifest.patchedHash else {
                return .unknownPatch
            }
            try verifyBackup(for: manifest)
            return .patched
        }
    }

    func apply(to assembly: URL) throws -> ApplyResult {
        try ensureGameClosed()
        let target = try canonicalAssembly(assembly)
        let original = try Data(contentsOf: target)
        let patched: Data
        switch try AssemblyPatch.inspect(original) {
        case .patched:
            guard let manifest = try readManifest(for: target),
                  digest(original) == manifest.patchedHash else {
                throw ControllerPatchError.unsafeOperation(
                    "游戏已被其他工具修改，但找不到本工具的对应备份。请先在 Steam 中验证游戏文件，再重新修复。"
                )
            }
            try verifyBackup(for: manifest)
            return .alreadyApplied
        case .unpatched(let result):
            patched = result
        }

        try prepareDirectories()
        let originalHash = digest(original)
        let patchedHash = digest(patched)
        let backup = backupURL(for: originalHash)
        if files.fileExists(atPath: backup.path) {
            guard digest(try Data(contentsOf: backup)) == originalHash else {
                throw ControllerPatchError.unsafeOperation("原始文件的现有备份已损坏，未修改游戏。")
            }
        } else {
            let temporaryBackup = backup.deletingLastPathComponent()
                .appendingPathComponent(".backup-\(UUID().uuidString).tmp")
            defer { temporaryBackup.path.withCString { _ = unlink($0) } }
            try original.write(to: temporaryBackup, options: .atomic)
            guard digest(try Data(contentsOf: temporaryBackup)) == originalHash else {
                throw ControllerPatchError.unsafeOperation("无法验证原始文件的备份，未修改游戏。")
            }
            let result = temporaryBackup.path.withCString { source in
                backup.path.withCString { destination in
                    link(source, destination)
                }
            }
            if result != 0 && errno != EEXIST {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            guard digest(try Data(contentsOf: backup)) == originalHash else {
                throw ControllerPatchError.unsafeOperation("无法验证原始文件的备份，未修改游戏。")
            }
        }

        let manifest = BackupManifest(
            version: 1,
            assemblyPath: target.path,
            originalHash: originalHash,
            patchedHash: patchedHash
        )
        let manifestData = try JSONEncoder().encode(manifest)
        try manifestData.write(to: manifestURL(for: target), options: .atomic)
        try replace(target, with: patched, expectedCurrentHash: originalHash)
        return .applied
    }

    func restore(_ assembly: URL) throws -> RestoreResult {
        try ensureGameClosed()
        let target = try canonicalAssembly(assembly)
        guard let manifest = try readManifest(for: target) else {
            throw ControllerPatchError.unsafeOperation("没有找到此游戏的备份，无法安全还原。")
        }
        let currentHash = digest(try Data(contentsOf: target))
        if currentHash == manifest.originalHash {
            return .alreadyRestored
        }
        guard currentHash == manifest.patchedHash else {
            throw ControllerPatchError.unsafeOperation(
                "游戏文件在修复后发生了变化，可能是游戏更新或其他工具修改；为避免覆盖这些变化，未执行还原。"
            )
        }
        let backup = try verifyBackup(for: manifest)
        try replace(target, with: backup, expectedCurrentHash: currentHash)
        return .restored
    }

    private func canonicalAssembly(_ url: URL) throws -> URL {
        let target = url.standardizedFileURL.resolvingSymlinksInPath()
        let attributes = try files.attributesOfItem(atPath: target.path)
        guard target.lastPathComponent == "Assembly-CSharp.dll",
              attributes[.type] as? FileAttributeType == .typeRegular else {
            throw ControllerPatchError.unsafeOperation("选择的游戏程序集无效。")
        }
        return target
    }

    private static func checkGameClosed() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-x", "Overcooked2"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus == 0 {
            throw ControllerPatchError.unsafeOperation("请先退出 Overcooked! 2，再修复或还原。")
        }
        guard process.terminationStatus == 1 else {
            throw ControllerPatchError.unsafeOperation("无法确认游戏是否已退出，未修改游戏。")
        }
    }

    private func prepareDirectories() throws {
        for directory in [root, root.appendingPathComponent("Backups"), root.appendingPathComponent("Manifests")] {
            try files.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
    }

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func backupURL(for hash: String) -> URL {
        root.appendingPathComponent("Backups", isDirectory: true).appendingPathComponent("\(hash).dll")
    }

    private func manifestURL(for assembly: URL) -> URL {
        let pathHash = digest(Data(assembly.path.utf8))
        return root.appendingPathComponent("Manifests", isDirectory: true).appendingPathComponent("\(pathHash).json")
    }

    private func readManifest(for assembly: URL) throws -> BackupManifest? {
        let location = manifestURL(for: assembly)
        guard files.fileExists(atPath: location.path) else { return nil }
        let manifest: BackupManifest
        do {
            manifest = try JSONDecoder().decode(BackupManifest.self, from: Data(contentsOf: location))
        } catch {
            throw ControllerPatchError.unsafeOperation("备份记录无法读取，未修改游戏：\(error.localizedDescription)")
        }
        let validHash: (String) -> Bool = { value in
            value.count == 64 && value.utf8.allSatisfy {
                (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0)
                    || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains($0)
            }
        }
        guard manifest.version == 1, manifest.assemblyPath == assembly.path,
              validHash(manifest.originalHash), validHash(manifest.patchedHash) else {
            throw ControllerPatchError.unsafeOperation("备份记录与游戏文件不匹配，未修改游戏。")
        }
        return manifest
    }

    @discardableResult
    private func verifyBackup(for manifest: BackupManifest) throws -> Data {
        let backup = backupURL(for: manifest.originalHash)
        guard files.fileExists(atPath: backup.path) else {
            throw ControllerPatchError.unsafeOperation("原始游戏文件的备份不存在，无法安全还原。")
        }
        let data = try Data(contentsOf: backup)
        guard digest(data) == manifest.originalHash else {
            throw ControllerPatchError.unsafeOperation("原始游戏文件的备份已损坏，无法安全还原。")
        }
        return data
    }

    private func replace(_ target: URL, with data: Data, expectedCurrentHash: String) throws {
        let temporary = target.deletingLastPathComponent()
            .appendingPathComponent(".Assembly-CSharp.\(UUID().uuidString).tmp")
        try files.copyItem(at: target, to: temporary)
        defer { temporary.path.withCString { _ = unlink($0) } }

        let handle = try FileHandle(forWritingTo: temporary)
        do {
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
        } catch {
            try? handle.close()
            throw error
        }
        guard digest(try Data(contentsOf: temporary)) == digest(data) else {
            throw ControllerPatchError.unsafeOperation("写入的临时文件校验失败，未修改游戏。")
        }
        guard digest(try Data(contentsOf: target)) == expectedCurrentHash else {
            throw ControllerPatchError.unsafeOperation("游戏文件正在发生变化，未覆盖该文件；请关闭游戏并等待更新完成。")
        }
        let result = temporary.path.withCString { source in
            target.path.withCString { destination in
                rename(source, destination)
            }
        }
        guard result == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        guard digest(try Data(contentsOf: target)) == digest(data) else {
            throw ControllerPatchError.unsafeOperation("游戏文件写入后校验失败；请使用备份或 Steam 验证游戏文件。")
        }
    }
}
