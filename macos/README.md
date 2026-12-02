# 无线设备电量监控 · macOS

此分支为上游项目增加 AppKit 和 SwiftUI 平台入口。用 Finder 双击 `dist/无线设备电量监控.app`，再点菜单栏中的外设图标。菜单栏显示类别、简短名称和电量，展开后可查看完整名称、连接方式、读数精度和无读数原因。`≈` 表示档位值或估算值，`mV` 表示设备报告的电池电压，`—` 表示暂无有效读数。低电量阈值适用于有效的百分比。面板使用上游图标、三语文案、设备卡片和电量配色。

## 本地构建

需要 macOS 与含 `swiftc`、`python3` 的 Xcode Command Line Tools。输出为 macOS 13+ 的 arm64 / x86_64 应用包，带本地临时签名。

```sh
./macos/test.sh
./macos/build.sh
./macos/test-update.sh
open "dist/无线设备电量监控.app"
```

应用包 Info.plist 中的 `WDBMSourceRevision` 标识构建源码。需要硬件诊断时，先退出运行中的一份应用，再运行 `dist/无线设备电量监控.app/Contents/MacOS/WirelessDeviceBatteryMonitor --snapshot`。有 G304 的环境可用 `./macos/test.sh --live-g304` 复核实机。

从同一包内的可执行文件可运行 `--version`、`--smoke-test`、`--smoke-test compat`、`--preview`、`--demo-tray` 和 `--exercise-tray`。后者从标准输入接收 `settings`、`flyout`、`quit`。预览和演示使用独立的内存数据和演示样本。`--diagnostics` 输出脱敏的设备识别原因。

## 界面与设置

- 菜单栏支持胶囊、竖向、纯数字和圆环样式，可调整鼠标、键盘、蓝牙、耳机或最低电量优先级。支持设备图标与名称，优先排列有效读数，最多显示三个紧凑项，其余在面板可见。
- 设置包括三语及系统语言、浅色与暗色、玻璃透明度、图标排列和底框、电量轮询、提醒阈值及登录时打开。设备编辑可改名称、卡片图标与颜色，并可从菜单栏隐藏某一设备。
- 独立设置窗口记住尺寸。兼容识别模式可显示系统已枚举的候选设备，并复制脱敏诊断。用户可以合并或拆分同一实体的连接，逐件固定，也可在菜单栏右键菜单及设置中批量清除或恢复显示。已确认同一连接的旧读数在面板单独标记；取回的历史电量不会触发低电量提醒。
- 已连接外设没有系统电量属性时，可读取其描述符明确声明的标准 HID Battery Strength 或 Relative State of Charge。Battery Strength 按逻辑区间换算，粗档位使用 `≈`。USB 以物理父设备分组，多个可能属于不同电池的值保留无整机读数。 [USB-IF HID 用法](https://usb.org/hid) · [HID Power Devices](https://www.usb.org/sites/default/files/pdcv11.pdf)
- 兼容识别下可单独确认「主动探测」，默认关闭。当前范围是 AULA F87 Pro V2 和 MINI 60 HE PRO 的两个确切 USB 接收器身份及接口。关闭任一开关后，靠此探测建立的绑定保留身份，并提示重新启用以获取电量。
- 低电量使用原阈值和重复提醒规则。系统允许通知后才发送。蓝牙电量只读取用户已授权、已连接且已关注的外设。单服务沿用整机行，多服务按标准 Battery Service 实例显示。明确的主电池可填入整机行，未确认位置的部件只显示编号。 [Apple Core Bluetooth](https://developer.apple.com/library/archive/documentation/NetworkingInternetWeb/Conceptual/CoreBluetooth_concepts/BestPracticesForInteractingWithARemotePeripheralDevice/BestPracticesForInteractingWithARemotePeripheralDevice.html) · [Bluetooth SIG Battery Service](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/BAS_v1.1/out/en/index-en.html)
- 自动更新默认关闭。手动流程分为检查、查看签名说明、下载与校验、确认安装。实际安装版本的可信更新说明默认提示一次，也可在设置中重新打开。自动更新开启且具备可信发布配置时，自动任务可校验、安装并重启。重复出现同一已尝试安装的包时，保留手动重试。交接进程在当前应用退出后原子替换并确认新版本启动，失败时换回旧包。当前上游未提供正式 macOS 包和信任配置，安装流程用临时本地签名包验证。

## 上游复用与边界

- `assets` 中的图标和应用徽标直接进入构建。`shared-resources.py` 在构建时导出 `src/ui/strings.rs` 的三语文案。`src/model.rs` 和 `src/host.rs` 提供设置默认值、设备选取规则与提醒去重，`src/ui/panels.rs` 和 `src/ui/skin.rs` 提供面板结构及配色规则。Windows 的 GPUI 绘制与窗口宿主依赖 Win32，macOS 入口使用同样的展示逻辑与共享资源接到系统组件。
- [功能和设备验收清单](VALIDATION.md) 记录本机实测、回放和外部条件。[设备协议与来源](Sources/Protocols/README.md) 记录白名单及报文出处。G304 的 HID++ `0x1000` 已由本机验证，返回档位值。通用 `05ac:024f` 接收器和 SONiX 键盘保留独立实体与无读数状态。
- Windows 的当前 `battery-protocol` 和完整设备目录位于私有 `mouse-battery-core`。缺少其识别规则、绑定身份、重连状态机、分设备厂商查询和诊断。未列出的厂商连接模式仍需要对应公开协议证据或私有核心。Windows HFP/XInput、任务栏注入及 EXE 自更新分别依赖 Windows 端的系统接口。macOS 端使用系统发布的 HID 电量、标准 BLE Battery Service 和独立的 `.app` 更新交接。
- 根目录 [LICENSE](../LICENSE) 和 [第三方声明](THIRD-PARTY-NOTICES) 随应用保留。交付用于个人学习和非商业本地使用。

## macOS 更新包约定

启用生产安装校验需在构建时传入受信任的公开配置 `WDBM_UPDATE_PUBLIC_KEY`、`WDBM_UPDATE_SIGNING_TEAM` 和本机证书名称 `WDBM_CODESIGN_IDENTITY`。仓库没有附带这些配置。发布资产使用 `WirelessDeviceBatteryMonitor-macOS-v<版本>.zip`，内含一个无链接的已签名 `.app`，清单目标为 `universal-apple-darwin`，使用原发布清单的 Ed25519 封装，并记录 ZIP 的字节数和 SHA-256。本地测试脚本用临时密钥、临时包和独立进程，默认交付包继续使用本地临时签名。
