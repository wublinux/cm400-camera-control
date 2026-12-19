# CM400 Camera Control

创维 / SKYWORTH CM400 的 Windows 摄像头控制工具：升降、11 档电动俯仰、变焦、画面调节和系统托盘常驻。基于设备实测的 UVC / DirectShow 接口，使用 Windows 自带驱动，无需厂商 SDK 或 .NET SDK。

![CM400 控制窗口](docs/images/control.png)

## 下载和运行

1. 从 [Releases](https://github.com/wublinux/cm400-camera-control/releases/latest) 下载便携 ZIP，解压到固定文件夹。
2. 连接摄像头，双击 `Open-CM400-Control.cmd`。
3. 可选：运行下面的命令，在桌面和开始菜单创建快捷方式：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Create-CM400Shortcuts.ps1
```

保留解压后的文件夹及内部文件；快捷方式会指向这个位置。也可以克隆本仓库后直接运行启动文件。

运行环境：Windows 10 / 11、Windows PowerShell 5.1、Microsoft `usbvideo` 驱动。已验证的设备名为 `CM400`，USB VID/PID 为 `0603:8612`。其他型号或固件的兼容性尚未确认。

## 功能

| 功能 | 状态 |
| --- | --- |
| 电动升起 / 收回 | 指令读写及实际动作已验证 |
| 电动俯仰，11 档（`10`–`20` / `0x0A`–`0x14`） | 绝对位置控制、上下界与收回保护已验证（`10` 最抬头、`20` 最低头，升起默认 `20`） |
| 画面变焦，参数 0–40 | 读写、还原及实际画面变化已验证 |
| 亮度、对比度、色调、饱和度、锐度 | 接口读写及还原已验证，尚未逐项确认视觉效果 |
| 背光补偿，参数 0–32 | 接口读写及视觉效果已验证；默认值 16 曾恢复正常亮度 |
| 50Hz / 60Hz 抗闪烁 | 接口切换与还原已验证 |
| 系统托盘、单实例唤回 | 关闭 / 最小化隐藏，双击打开，右键升降、读取或退出 |
| 扩展项 5 | 实验入口；会中断原视频流，具体功能仍未知 |

画面滑块和数值输入会自动应用，并核对设备回读。“读取当前值”只读取信息；“恢复默认画面”会主动写入设备默认参数。

## 托盘与预览

- 点 × 或最小化后，App 继续在右下角托盘运行，蓝色摄像头图标可能在箭头展开的隐藏区域。
- 双击图标或再次运行启动文件，会唤回已有窗口。
- 右键菜单提供打开窗口、升起、收回、读取当前值和退出；选择“退出”才会结束程序。
- App 提供摄像头控制，不内嵌视频流。“打开画面预览”会在浏览器打开第三方测试页面，也可使用自己的摄像头预览软件。

## 已知限制

- 升降仅使用已验证的两个方向命令；没有已验证的停止、任意升降高度或到位反馈。等摄像头停止后再操作。
- 电动俯仰使用扩展项 4 的 `0x0A`–`0x14`（10–20）11 档绝对位置；固件不会通过 GET 回报当前俯仰档位，且为避免收回状态误弹出，App 与命令行仅在已升起状态（回读 `01`）允许调节俯仰。
- 回读字节不能作为实际高度，变焦参数也尚不能换算为倍率。
- 扩展项 5 的两种值都曾中断视频连接，随后控制接口恢复；它与电动俯仰无关。实验页会尝试恢复连接及原有画面参数，视频需要刷新预览后另行确认。
- 设备重新枚举时，背光曾回读超范围的 232，App 会标注异常。画面偏暗时可尝试背光默认值 16。
- 设备虽宣告抗闪烁值 0，但没有通过回读验证，App 只开放已验证的 50Hz / 60Hz。
- 当前配置未提供 USB 音频接口；标准俯仰、手动曝光和对焦控制没有开放。

更详细的实测范围、命令格式和推导边界见 [协议记录](docs/protocol.md)。

## 命令行与研究工具

以下检查只读取设备，并将诊断信息保存在本地：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\CM400-Control.ps1 -CheckOnly
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Probe-CM400.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Inspect-CM400.ps1
```

发送实际升降与俯仰指令：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Move-CM400.ps1 -Direction Up
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Move-CM400.ps1 -Direction Down
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Set-CM400Tilt.ps1 -Level 14
```

`Test-CM400Feature.ps1`、`Test-CM400Picture.ps1`、`Test-CM400Zoom.ps1` 默认仅预检，显式传入 `-Execute` 才写入。请在新的 PowerShell 进程中使用，避免 `Add-Type` 已加载类型与源码不一致。

本地诊断日志可能包含设备路径、序列号和系统实例信息，已从 Git 和发布包中排除。

## 开发与验证

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-Offline.ps1
```

这个检查解析 PowerShell、检查 UTF-8 BOM 并编译 C#，无需摄像头，也不发送设备指令。GitHub Actions 在 Windows 上执行同一检查。实际电机和画面效果依靠硬件现场验证，离线检查不能替代它们。

主要实现：

- `CameraProbe.cs`：设备识别、只读拓扑与扩展项查询。
- `CameraMotor.cs`：限定的升降方向指令与 11 档电动俯仰控制（`0x0A`–`0x14`）。
- `CameraCapabilities.cs` / `CameraSettings.cs`：能力读取、标准画面参数和回读验证。
- `CameraFeatureExperiment.cs` / `CameraZoom.cs`：受限实验入口。
- `CM400-App.ps1` / `CameraTray.cs`：Obsidian Studio 风格 WPF 控制窗口（Windows 11 原生圆角边框、实时机械姿态视图）、系统托盘及单实例唤回。

![扩展实验页](docs/images/experiments.png)