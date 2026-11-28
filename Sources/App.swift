import AppKit
import Combine
import GameController
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class ControllerFixModel: ObservableObject {
    @Published var gameURL: URL?
    @Published var gameStatus = "正在检查游戏…"
    @Published var canPatch = false
    @Published var canRestore = false
    @Published var controllers: [String] = []
    @Published var latestInput = "操作手柄后，这里会显示输入。"
    @Published var message = ""

    private let store = PatchStore(root: PatchStore.defaultRoot)
    private var observers: [NSObjectProtocol] = []

    init() {
        let defaultGame = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Steam/steamapps/common/Overcooked! 2/Overcooked2.app")
        if let saved = UserDefaults.standard.string(forKey: "gamePath"),
           FileManager.default.fileExists(atPath: saved) {
            gameURL = URL(fileURLWithPath: saved)
        } else if FileManager.default.fileExists(atPath: defaultGame.path) {
            gameURL = defaultGame
        }
        let center = NotificationCenter.default
        for name in [NSNotification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshControllers()
                }
            })
        }
        refreshGame()
        refreshControllers()
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func refreshControllers() {
        let devices = GCController.controllers().filter { $0.extendedGamepad != nil }
        controllers = devices.enumerated().map { index, controller in
            let name = controller.vendorName ?? controller.productCategory
            return "\(index + 1). \(name)（\(controller.productCategory)）"
        }
        if devices.isEmpty {
            latestInput = "尚未检测到手柄；请连接并打开手柄。"
        }
        for controller in devices {
            let name = controller.vendorName ?? controller.productCategory
            controller.extendedGamepad?.valueChangedHandler = { [weak self] gamepad, _ in
                let buttons: [(String, GCControllerButtonInput)] = [
                    ("A", gamepad.buttonA), ("B", gamepad.buttonB),
                    ("X", gamepad.buttonX), ("Y", gamepad.buttonY),
                    ("LB", gamepad.leftShoulder), ("RB", gamepad.rightShoulder),
                    ("上", gamepad.dpad.up), ("下", gamepad.dpad.down),
                    ("左", gamepad.dpad.left), ("右", gamepad.dpad.right),
                ]
                let pressed = buttons.filter { $0.1.isPressed }.map(\.0).joined(separator: "、")
                let stick = String(
                    format: "左摇杆 %.2f / %.2f",
                    gamepad.leftThumbstick.xAxis.value,
                    gamepad.leftThumbstick.yAxis.value
                )
                let summary = "\(name)：\(stick)" + (pressed.isEmpty ? "" : "；按下 \(pressed)")
                DispatchQueue.main.async {
                    self?.latestInput = summary
                }
            }
        }
    }

    func chooseGame() {
        let panel = NSOpenPanel()
        panel.title = "选择 Steam 安装的 Overcooked! 2.app"
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let selected = panel.url else { return }
        guard Bundle(url: selected)?.bundleIdentifier == "unity.Team17.Overcooked2" else {
            message = "所选应用不是 Steam 版 Overcooked! 2。"
            return
        }
        gameURL = selected
        UserDefaults.standard.set(selected.path, forKey: "gamePath")
        message = ""
        refreshGame()
    }

    func refreshGame() {
        canPatch = false
        canRestore = false
        guard let gameURL else {
            gameStatus = "未找到游戏，请选择 Overcooked! 2.app。"
            return
        }
        guard Bundle(url: gameURL)?.bundleIdentifier == "unity.Team17.Overcooked2" else {
            gameStatus = "所选应用不是 Steam 版 Overcooked! 2。"
            return
        }
        do {
            switch try store.state(of: assemblyURL(gameURL)) {
            case .unpatched:
                gameStatus = "尚未修复"
                canPatch = true
            case .patched:
                gameStatus = "已修复，原始文件已备份"
                canRestore = true
            case .unknownPatch:
                gameStatus = "已检测到其他补丁，无法确认原始备份。"
            }
        } catch {
            gameStatus = error.localizedDescription
        }
    }

    func patchGame() {
        guard let gameURL else { return }
        do {
            switch try store.apply(to: assemblyURL(gameURL)) {
            case .applied:
                message = "修复完成。请在 Steam 中启用 Steam Input，然后启动游戏。"
            case .alreadyApplied:
                message = "游戏已经修复，备份完整。"
            }
        } catch {
            message = "修复失败：\(error.localizedDescription)"
        }
        refreshGame()
    }

    func restoreGame() {
        guard let gameURL else { return }
        do {
            switch try store.restore(assemblyURL(gameURL)) {
            case .restored:
                message = "已还原原始游戏文件。"
            case .alreadyRestored:
                message = "游戏文件已经是原始版本。"
            }
        } catch {
            message = "还原失败：\(error.localizedDescription)"
        }
        refreshGame()
    }

    func launchGame() {
        guard let url = URL(string: "steam://run/728880"),
              NSWorkspace.shared.open(url) else {
            message = "无法打开 Steam，请从 Steam 游戏库启动 Overcooked! 2。"
            return
        }
    }

    private func assemblyURL(_ game: URL) -> URL {
        game.appendingPathComponent("Contents/Resources/Data/Managed/Assembly-CSharp.dll")
    }
}

struct ControllerFixView: View {
    @StateObject private var model = ControllerFixModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Overcooked! 2 手柄修复").font(.title2.bold())
                Text("通过 Steam Input 修复 macOS 手柄识别，最多支持 4 个手柄。")
                    .foregroundStyle(.secondary)
            }

            GroupBox("游戏") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(model.gameURL?.path ?? "未找到游戏")
                            .lineLimit(2)
                            .textSelection(.enabled)
                        Spacer()
                        Button("选择游戏…") { model.chooseGame() }
                    }
                    Text("状态：\(model.gameStatus)")
                    HStack {
                        Button("备份并修复") { model.patchGame() }.disabled(!model.canPatch)
                        Button("还原原始文件") { model.restoreGame() }.disabled(!model.canRestore)
                        Button("重新检测") {
                            model.refreshGame()
                            model.refreshControllers()
                        }
                    }
                    Text("修复前会备份游戏文件，不会修改存档。游戏更新后可能需要重新修复。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }

            GroupBox("连接的手柄") {
                VStack(alignment: .leading, spacing: 5) {
                    if model.controllers.isEmpty {
                        Text("尚未检测到手柄，请通过蓝牙或 USB 连接并打开手柄。")
                    } else {
                        ForEach(model.controllers, id: \.self) { Text($0) }
                    }
                    Text(model.latestInput).font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }

            GroupBox("使用方法") {
                VStack(alignment: .leading, spacing: 5) {
                    Text("1. 退出游戏，点击“备份并修复”。")
                    Text("2. 在 Steam 游戏库中右键游戏 → 属性 → 控制器 → 启用 Steam Input。")
                    Text("3. 从 Steam 启动游戏，在加入界面按手柄 A 键。")
                    Text("如果之前为其他手柄工具设置了 Steam 启动命令，请移除该工具添加的命令。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }

            if !model.message.isEmpty {
                Text(model.message).textSelection(.enabled)
            }
            HStack {
                Button("通过 Steam 启动游戏") { model.launchGame() }
                Spacer()
                Text("免费、本地运行，不需要付费工具。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(minWidth: 700, minHeight: 520, alignment: .topLeading)
    }
}

#if !CONTROLLER_FIX_TESTS
@main
struct ControllerFixApp: App {
    var body: some Scene {
        WindowGroup {
            ControllerFixView()
        }
    }
}
#endif
