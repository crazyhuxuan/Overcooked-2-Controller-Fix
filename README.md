# Overcooked! 2 手柄修复

这是一个独立的免费 macOS 应用，不依赖或包含其他收费手柄工具。它为 Steam 版 Overcooked! 2 的 InControl 配置添加 Steam Input 虚拟手柄名称，支持最多 4 个手柄。

1. 连接手柄并退出游戏。
2. 打开应用，点击“备份并修复”。
3. 在 Steam 游戏库中右键 Overcooked! 2 → 属性 → 控制器 → 启用 Steam Input。
4. 从 Steam 启动游戏，在加入界面按手柄 A 键。

备份保存在 `~/Library/Application Support/OC2ControllerFix/Backups/`。应用可还原自己修改的文件；如果游戏文件后来被更新或其他工具修改，它会拒绝覆盖该文件。游戏更新后可能需要再次修复。也可以通过 Steam 的“验证游戏文件完整性”恢复游戏文件。

如果此前为其他手柄工具配置过 Steam 启动命令，请移除该工具添加的命令。修复不处理未被 macOS 或 Steam 识别的手柄，也不会修改游戏存档。

使用 macOS Command Line Tools 编译适用于 Apple 芯片 Mac 的版本：在此目录运行 `bash build.sh`。构建结果位于 `build/Overcooked 2 Controller Fix.app`。
图标源文件位于 `Resources/AppIcon.png`，构建时会打包为 macOS 图标。