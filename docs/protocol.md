# CM400 UVC 协议与实测范围

本项目来自对一台创维 CM400 的 Windows USB/UVC 接口测试。实物动作于 2026-10-10 现场确认，未使用厂商私有 SDK。其他硬件或固件不能仅凭相同 GUID 假定兼容。

## 升降与电动俯仰接口

| 字段 | 实测值 |
| --- | --- |
| USB VID / PID | `0603 / 8612` |
| 视频控制接口 | Interface 0 |
| Extension Unit ID | 5 |
| 扩展 GUID | `c987a729-59d3-4569-8467-ff0849fc19e8` |
| 电机 selector / KS property ID | 4 |
| 数据长度 | 1 字节 |
| 升起 | `01`（升起并默认停在最低头俯角 `0x14`） |
| 下降 | `02`（可从任意俯仰档位直接顺畅收回） |
| 电动俯仰（11 档绝对位置） | `0x0A`–`0x14`（十进制 `10`–`20`，`10` 最抬头 → `20` 最低头） |

程序枚举 DirectShow 中的 CM400，核对 USB 硬件 ID，动态查找 `KSNODETYPE_DEV_SPECIFIC` 扩展节点，再用 `IKsControl::KsProperty` 发送 `KSP_NODE`。节点在测试设备上为 4，程序没有固定该节点编号。

按 UVC 与 Windows 映射推导的 USB SET_CUR 请求为：`bmRequestType=21`、`bRequest=01`、`wValue=0400`、`wIndex=0500`、`wLength=0001`，数据为 `01`（升起）、`02`（收回）或 `0A`–`14`（11 档俯仰）。这是接口映射推导，尚未用 USB 抓包直接验证。

两条升降指令均通过 SET / GET，并由用户确认实际升降；11 档俯仰指令 `0x0A`–`0x14` 已于 2026-12-19 现场逐界确认（`0x03`–`0x09` 与 `0x15+` 无反应，连续发送相同档位不重复动作）。注意：
- GET 字节反映最近一次升降命令（`01` / `02`），**不会**回报当前俯仰档位，也不是物理高度、到位或障碍反馈。
- 在收回状态（`02`）直接写入 `0x0A`–`0x14` 会物理弹出摄像头，但回读仍停留在 `02`；因此 `SetMotorTilt` 与控制窗口强制要求先处于升起状态（回读为 `01`）才允许调节俯仰。
- 早期试验写回 `00` 后出现读取错误，且中途写 `00` 未能停止收回，不能证明它是停止指令；发布程序不提供停止或任意升降高度控制。完整俯仰逆向过程见 [俯仰调查记录](tilt-research.md)。

## 画面参数

| 参数 | 范围 | 验证 |
| --- | --- | --- |
| Zoom | 0–40 | 写入、回读、还原及实际画面放大 |
| Brightness | 0–200 | 写入、回读、还原 |
| Contrast | 0–200 | 写入、回读、还原 |
| Hue | 0–360 | 写入、回读、还原 |
| Saturation | 0–200 | 写入、回读、还原 |
| Sharpness | 0–200 | 写入、回读、还原 |
| BacklightCompensation | 0–32 | 写入、回读、还原；值 16 实际恢复正常亮度 |
| PowerlineFrequency | 1 / 2 | 50Hz / 60Hz 写入、回读、还原 |

变焦参数尚不能换算成倍率。背光在设备重新枚举后曾回读 `232`，超出宣告范围；程序显示异常并避免把该数值当成合法输入。抗闪烁宣告支持 0–2，但写入 `0` 后未回读到 `0`，因此 App 只开放已验证的 1 / 2。[Microsoft 抗闪烁参数定义](https://learn.microsoft.com/en-us/windows-hardware/drivers/stream/ksproperty-videoprocamp-powerline-frequency)

## 扩展项 5

该项宣告一字节读写、范围 1–2。分别写入 `01`、`02` 后，旧连接返回 `0x800701B1`，摄像头暂时无法枚举，之后同一设备重新出现。原视频流需要在预览软件里重新打开；控制接口可用不代表视频帧已经恢复。

用户没有观察到俯仰或其他机械动作。后续已确认电动俯仰走扩展项 4（`0x0A`–`0x14`），与扩展项 5 无关。扩展项 5 两个值的确切含义与区别仍未知，不能将其命名为已验证的重启、隐私或俯仰功能。

App 将两个值放在独立的“扩展实验”页，每次只发送一条命令，随后最多轮询 60 秒恢复控制连接，并尝试还原发送前的有效画面参数。研究脚本默认只读取信息，只有显式指定 `-Execute` 才写入。未通过 DFU 接口进行固件操作。

## 视频与其他接口

USB 配置描述符和 `IAMStreamConfig::GetStreamCaps` 一致宣告 H.264、MJPEG，分辨率为 1920×1080、1280×720、640×480、640×360，帧间隔约对应 30fps。这是宣告能力，不是逐档采集的性能测量。

标准 Pan / Tilt / Roll / Focus / Exposure 及相对俯仰接口未开放。当前 USB 配置没有 Audio 类接口；`FE/01/01` 的第二个独立接口属于 DFU 固件升级，缺少其驱动不会阻止现有 UVC 升降控制。

## 本地诊断与隐私

探测脚本会在本地生成 JSON、JSONL、二进制描述符和运行日志，部分包含设备路径、USB 序列号或系统设备实例信息。它们默认被 `.gitignore` 排除，不随代码或发布包上传。分享诊断信息前请按需删除设备唯一标识。历史原始观察保留在开发机器，公开仓库只包含归纳后的协议和验证范围。

参考：[Microsoft UVC 扩展单元](https://learn.microsoft.com/en-us/windows-hardware/drivers/stream/device-requirements-for-usb-video-class-extension-units)、[Windows SDK ksmedia.h](https://github.com/microsoft/win32metadata/blob/main/generation/WinSDK/RecompiledIdlHeaders/shared/ksmedia.h)、[USB-IF 类代码](https://www.usb.org/defined-class-codes)。
