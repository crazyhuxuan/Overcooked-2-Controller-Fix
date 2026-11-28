import Foundation

@main
struct PatchCLI {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count >= 3 else {
            throw ControllerPatchError.unsafeOperation("Expected make-copy, apply, or state and an assembly path.")
        }
        let target = URL(fileURLWithPath: args[2])
        switch args[1] {
        case "make-copy":
            guard args.count == 4,
                  case .unpatched(let patched) = try AssemblyPatch.inspect(Data(contentsOf: target)) else {
                throw ControllerPatchError.unsafeOperation("Cannot make the patched test copy.")
            }
            try patched.write(to: URL(fileURLWithPath: args[3]), options: .atomic)
            print("Patched test copy created.")
        case "apply":
            switch try PatchStore(root: PatchStore.defaultRoot).apply(to: target) {
            case .applied: print("Patch applied; original file backed up.")
            case .alreadyApplied: print("Patch and backup already present.")
            }
        case "state":
            switch try PatchStore(root: PatchStore.defaultRoot).state(of: target) {
            case .unpatched: print("Unpatched.")
            case .patched: print("Patched with a verified backup.")
            case .unknownPatch: print("Patched without a verified backup.")
            }
        default:
            throw ControllerPatchError.unsafeOperation("Unknown test command.")
        }
    }
}
