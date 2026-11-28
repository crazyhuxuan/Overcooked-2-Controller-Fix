import Foundation

private enum TestFailure: Error {
    case failed(String)
}

@main
struct PatchTests {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else {
            throw TestFailure.failed("Pass the unmodified game assembly as an argument.")
        }
        let original = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        guard case .unpatched(let patched) = try AssemblyPatch.inspect(original) else {
            throw TestFailure.failed("Expected an unpatched game assembly.")
        }
        try require(original.count == patched.count, "The assembly length changed.")
        guard case .patched = try AssemblyPatch.inspect(patched) else {
            throw TestFailure.failed("The patched assembly was not recognized.")
        }

        var allowedChanges: [Range<Int>] = []
        for (oldName, newName) in zip(AssemblyPatch.originalNames, AssemblyPatch.replacementNames) {
            let oldBytes = oldName.data(using: .utf16LittleEndian)!
            let newBytes = newName.data(using: .utf16LittleEndian)!
            guard let oldRange = original.range(of: oldBytes) else {
                throw TestFailure.failed("An original controller name is missing.")
            }
            try require(patched.range(of: newBytes) != nil, "A new controller name is missing.")
            allowedChanges.append((oldRange.lowerBound - 1)..<(oldRange.upperBound + 1))
        }
        for index in original.indices where original[index] != patched[index] {
            try require(allowedChanges.contains { $0.contains(index) }, "Bytes outside the controller names changed.")
        }

        var partiallyModified = original
        let name = AssemblyPatch.originalNames[0].data(using: .utf16LittleEndian)!
        let nameRange = partiallyModified.range(of: name)!
        partiallyModified[nameRange.lowerBound] ^= 1
        try expectFailure("Partially modified input was accepted.") {
            _ = try AssemblyPatch.inspect(partiallyModified)
        }
        try expectFailure("Invalid input was accepted.") {
            _ = try AssemblyPatch.inspect(Data([0, 1, 2, 3]))
        }

        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("oc2-controller-fix-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }

        let target = temporary.appendingPathComponent("Assembly-CSharp.dll")
        let store = PatchStore(root: temporary.appendingPathComponent("store"), ensureGameClosed: {})
        try original.write(to: target)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
        let blockedStore = PatchStore(root: temporary.appendingPathComponent("blocked")) {
            throw ControllerPatchError.unsafeOperation("Game is running.")
        }
        try expectFailure("A running game did not block the patch.") {
            _ = try blockedStore.apply(to: target)
        }
        try require(try Data(contentsOf: target) == original, "A blocked patch changed the file.")
        guard case .applied = try store.apply(to: target) else {
            throw TestFailure.failed("Patch was not applied.")
        }
        try require(try Data(contentsOf: target) == patched, "Patched file differs.")
        let permissions = try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int
        try require(permissions == 0o755, "Original file permissions changed.")
        guard case .patched = try store.state(of: target),
              case .alreadyApplied = try store.apply(to: target) else {
            throw TestFailure.failed("Repeated patch was not recognized.")
        }
        guard case .restored = try store.restore(target) else {
            throw TestFailure.failed("Backup was not restored.")
        }
        try require(try Data(contentsOf: target) == original, "Restored file differs from the original.")
        guard case .alreadyRestored = try store.restore(target) else {
            throw TestFailure.failed("Repeated restore was not recognized.")
        }

        _ = try store.apply(to: target)
        var changed = patched
        changed[changed.count - 1] ^= 1
        try changed.write(to: target)
        try expectFailure("Restore overwrote a file changed after patching.") {
            _ = try store.restore(target)
        }
        try require(try Data(contentsOf: target) == changed, "Changed file was overwritten.")

        let unknownDirectory = temporary.appendingPathComponent("unknown", isDirectory: true)
        try FileManager.default.createDirectory(at: unknownDirectory, withIntermediateDirectories: true)
        let unknown = unknownDirectory.appendingPathComponent("Assembly-CSharp.dll")
        try patched.write(to: unknown)
        try expectFailure("A pre-existing patch without a backup was accepted.") {
            _ = try store.apply(to: unknown)
        }
        try require(try Data(contentsOf: unknown) == patched, "Unknown patch was overwritten.")

        var updatedOriginal = original
        updatedOriginal[updatedOriginal.count - 1] ^= 1
        try updatedOriginal.write(to: target)
        _ = try store.apply(to: target)
        _ = try store.restore(target)
        try require(try Data(contentsOf: target) == updatedOriginal, "Updated game was not restored to its own backup.")

        _ = try store.apply(to: target)
        let backups = try FileManager.default.contentsOfDirectory(
            at: temporary.appendingPathComponent("store/Backups"),
            includingPropertiesForKeys: nil
        )
        for backup in backups {
            try Data([0]).write(to: backup)
        }
        let beforeFailedRestore = try Data(contentsOf: target)
        try expectFailure("A corrupted backup was restored.") {
            _ = try store.restore(target)
        }
        try require(try Data(contentsOf: target) == beforeFailedRestore, "Corrupted backup changed the game.")

        print("All controller patch and backup tests passed.")
    }

    private static func require(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        if try !condition() { throw TestFailure.failed(message) }
    }

    private static func expectFailure(_ message: String, _ operation: () throws -> Void) throws {
        do {
            try operation()
        } catch {
            return
        }
        throw TestFailure.failed(message)
    }
}
