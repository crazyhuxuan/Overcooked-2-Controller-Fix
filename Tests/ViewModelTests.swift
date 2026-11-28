import AppKit
import Foundation

@main
struct ViewModelTests {
    @MainActor
    static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let model = ControllerFixModel()
        RunLoop.current.run(until: Date().addingTimeInterval(6))
        guard model.gameURL != nil else {
            throw ControllerPatchError.unsafeOperation("The application did not locate the game.")
        }
        guard !model.controllers.isEmpty else {
            throw ControllerPatchError.unsafeOperation("The application did not detect the connected controller.")
        }
        if CommandLine.arguments.dropFirst().first == "patched" {
            guard model.canRestore && !model.canPatch else {
                throw ControllerPatchError.unsafeOperation("The application did not recognize its patch and backup.")
            }
        } else {
            guard model.canPatch && !model.canRestore else {
                throw ControllerPatchError.unsafeOperation("The application did not recognize the original game.")
            }
        }
        print("Game status: \(model.gameStatus)")
        print("Controllers: \(model.controllers.joined(separator: ", "))")
    }
}
