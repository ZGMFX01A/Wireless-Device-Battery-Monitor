# WB-001 macOS 设备协议

`DeviceDiscovery.inspect` 由后台线程调用。完整扫描使用系统 I/O Registry，手动刷新只访问上一轮记录的 USB／HID 注册表对象和获证路由，并限制罗技与 Omni 配对槽位。蓝牙系统信息只采用已知行。已关注的 BAS 由既有 CoreBluetooth 会话读已识别特征，仍遵守间隔。部署目标为 macOS 13。

## 设备和读数

- **罗技 LIGHTSPEED**。在 USB `046d:c539/c53a/c53d/c53f/c541/c545/c547` 的同一物理主机下要求唯一 MI_02 厂商 HID 句柄，同时支持 `ff00:0001/0002` 和长报文容量。槽 1 使用只读 HID++ 请求，`c545` 仅在接收器配对记录确认后读取槽 2。只读 IRoot、名称、类型与电量，匹配报告 ID、槽位、特性、函数与软件 ID。仅 `c53f` 在本机执行。 [C547 上游实机](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/issues/4) · [C547 集合和槽位](https://github.com/pwr-Solaar/Solaar/issues/2560) · [C545 双槽实物](https://github.com/AprilNEA/OpenLogi/pull/2133)
- **Logitech Unifying / Bolt 多槽**。USB `046d:c52b/c532` 和 `046d:c548`，唯一 MI_02 厂商长报文端点。先读接收器配对槽位，分别按 Unifying 和 Bolt 解释回包。只读取已配对槽位的电量、名称和类别。HID++ 1.0 的档位独立显示，不转换成精确百分比。回放夹具覆盖休眠槽、空槽、HID++ 2.0、ID 与重复主机保护。 [Logitech 公开规范](https://github.com/Logitech/cpg-docs) · [Solaar 接收器规范事实](https://github.com/pwr-Solaar/Solaar/blob/master/lib/logitech_receiver/receiver.py)
- **百分比精度**。优先读取宣告有百分比能力的 `0x1004`。回退到 `0x1000` 时把 0 视为未知，并根据能力回包标注分档或精度未确认。新增 LIGHTSPEED 接收器仅在百分比功能无读数时读取 `0x1001`，按公开上游历史 `c26e5a2:logitech_hid.py` 的测量曲线显示估算。电池异常、非法数据、权限错误及设备无回应会保留无读数原因。
- **雷蛇鼠标**。普通扫描只对 VID `1532` 的下列 15 个 PID 选择物理 USB 设备下唯一的 `MI_00`。要求 I/O Registry 父链指向同一 USB 设备、USB 类为 HID（`03`）且包括鼠标集合（`01:02`）。接口缺失或歧义时显示无读数。已有输入监控授权时采用非独占 IOKit Feature Report，向 Report ID `0` 发送 90 字节协议报文。只调用 `07/80` 电量和受支持设备的 `07/84` 充电状态查询。校验应答的长度、事务、命令、单包状态、参数长度及校验字节。电量按 `round(raw × 100 / 255)` 换算。 [OpenRazer 控制接口及电量命令](https://github.com/openrazer/openrazer/blob/master/driver/razermouse_driver.c) · [OpenMouse 实机](https://github.com/OpenMouse-Project/mouse-protocol/blob/main/docs/razer-testing.md)
- **其他 USB**。被动识别 USB 接收器与本机已验证的 SONiX 键盘。按 USB 端口关联系统 HID 电量属性。单一同实体厂商路由无可用读数时保留系统发布的有效百分比。
- **蓝牙 HID**。按当前 macOS 已枚举的蓝牙 HID 服务读取设备或其子服务发布的 `BatteryPercent`。同一设备报告值冲突时保留无读数状态。系统信息的当前连接行依据地址摘要去重，同名不同地址独立保留。标准 GATT Battery Service 另由 `BluetoothBattery.swift` 处理，只在用户授权并选中已连接设备后发送读取。 [Apple Core Bluetooth 连接要求](https://developer.apple.com/documentation/corebluetooth/cbcentralmanager/retrieveconnectedperipherals%28withservices%3A%29)

### 雷蛇 USB PID 核对

`31cc90cafea2014f29b292cac285996124805b06:razer_hid.py:41–51` 提供 8 个 PID。型号和连接方式按 OpenRazer 公开驱动核对。其 USB 请求接口索引对这 8 个 PID 均为 `0`。部分雷蛇设备没有在 HID 描述符中声明厂商 Feature Report。接口定位以物理 USB 拓扑为准，若系统拒绝 Report ID `0` 请求则保留无读数。 [OpenRazer 设备标识表](https://github.com/openrazer/openrazer/blob/8523c5e37db8b94aa61d65a85731c880428ea6ce/driver/razermouse_driver.h) · [OpenMouse 硬件报告](https://github.com/OpenMouse-Project/mouse-protocol/blob/main/docs/razer-testing.md)

| PID | 公开驱动对应型号 | USB 路径 | 事务 ID | 充电状态读取 |
| --- | --- | --- | --- | --- |
| `007A` | Viper Ultimate | 有线 | `FF` | 有 |
| `0083` | Basilisk X HyperSpeed | 接收器 | `FF` | 无，AA 电池 |
| `0088` | Basilisk Ultimate | 接收器 | `1F` | 有 |
| `0090` | Naga Pro | 接收器 | `1F` | 有 |
| `00A5` | Viper V2 Pro | 有线 | `1F` | 有 |
| `00A6` | Viper V2 Pro | 原厂接收器 | `1F` | 有 |
| `00A7/00A8` | Naga V2 Pro | 有线／原厂接收器 | `1F` | 有 |
| `00AA` | Basilisk V3 Pro | 有线 | `1F` | 有 |
| `00B6` | DeathAdder V3 Pro | 有线 | `1F` | 有 |
| `00B7` | DeathAdder V3 Pro | 原厂接收器 | `1F` | 有 |
| `00B8` | Viper V3 HyperSpeed | 原厂接收器 | `1F` | 无，AA 电池 |
| `00C0/00C1` | Viper V3 Pro | 有线／原厂接收器 | `1F` | 有 |
| `00CD` | Basilisk V3 Pro 35K | 接收器 | `1F` | 有 |

`007A` 采用 OpenRazer 对两种电量命令所列的 `FF`。OpenMouse 的 Viper Ultimate 硬件记录还报告过 `3F`，因此这个 PID 的本机事务兼容性仍需实测。应用每条查询只使用表中的事务 ID。

## 新增只读 USB 路线

每条查询先确认 USB VID/PID 和同一物理 USB 主机记录，再验证 HID 类、厂商用法集合和已知接口号或长度。只有一个合格接口时才打开，使用非独占 IOKit 会话。等待有上限。不请求系统权限，不发配对、固件或设置变更。下面是 macOS 程序已接入的白名单。这里的回放和第三方抓包不能代替目标硬件上的 macOS 收发。

| 设备或路径 | 接口、读数和公开来源 |
| --- | --- |
| Sony INZONE Buds `054c:0ec2` | MI_05 的 FF04:0001，双向 64 字节 Report 02。耳机行显示两只耳机中最低的有效值，充电盒独立一行并注明由耳机转报。0% 有效，FF 及越界无读数，充电状态未知。无新回包时显示暂无读数。 [双耳与单耳抓包](https://github.com/kinako19/inzone-buds-battery-tray/blob/4ebabd26a93acd0901e2806195f7595efe794b03/docs/protocol-notes.md) · [OpenInzone 实机协议](https://github.com/penguinwokrs/openinzone/blob/main/docs/PROTOCOL.md#battery-0x04) |
| Sony INZONE H5 `054c:0ebf`，H9 II `054c:0fa8` | H5 的 FF04:0002 和 H9 II 的 MI_05 / FF04:0001。读取双向 64 字节 Report 02 的双字节百分比／充电应答，输入长度、命令、事务号、校验均验证。H5 还支持 Windows 实测的 MI_05 / FF04:0001，两种集合在同一实体匹配时要求唯一 macOS 句柄。 [H5 Usage 1 实机](https://github.com/ferloom/Wireless-Device-Battery-Monitor/issues/328) [H5](https://github.com/Sapd/HeadsetControl/blob/master/lib/devices/sony_inzone_h5.hpp) · [H9 II](https://github.com/Sapd/HeadsetControl/blob/master/lib/devices/sony_inzone_h9_ii.hpp) · [协议](https://github.com/Sapd/HeadsetControl/blob/master/lib/devices/protocols/sony_inzone_protocol.hpp) |
| Sony INZONE H9 / H7 初代 `054c:0e53` | PC 模式的原生 USB CDC ACM MI_06/07，短时非阻塞读写只发送电量 GET。严格绑定物理 USB 记录、字符设备、事务和校验。保留原始百分比，协议精度未确认。当前无该硬件；独立公开 macOS 抓包为 50%。 [macOS 实机报文](https://github.com/jpcarranza94/inzone-h9-mac/blob/9c9b66696c08fd3320493132cada7bff7533d84d/docs/protocol.md#L84-L88) · [OpenInzone USB 条件](https://github.com/penguinwokrs/openinzone/blob/4dccfdef99755c51b9f7cce109565da622625169/docs/PROTOCOL.md#L44-L75) |
| ATK N9 Ultra `373b:1204`、N9 V2 Ultimate `373b:1262` | Ultra 以 MI_05 控制／关联 MI_06 数据串口读 63 字节状态，确认在线后才读电量，并恢复串口属性。Ultimate 限定 MI_03 的 FF90:0001 和原始双向 Report 55，仅发电量 GET。其他已知 N9 VID/PID 保留被动识别。 [Ultra macOS 实机](https://github.com/ibroxiim/atk-n9-mac/blob/d95a2d36f673456d7cada9aa2db102d2b01064e6/README.md#L41-L105) · [Ultimate 回包](https://github.com/ferloom/Wireless-Device-Battery-Monitor/blob/0709897390d54f4ce5d5e87a317b7f1bbe711345/src/drivers/atk_n9v2.rs#L113-L123) |
| ASUS ROG Falchion RX Low Profile、有线 `0b05:1b04`，Keris II Origin、有线 `0b05:1c0c`，及两者经 Omni `0b05:1ace` | 有线分别是 MI_01 / FF00:0001、MI_00 / FF01:0001，无编号双向 64 字节。另新增有线 Azoth 1A83 和 Azoth X 1C24。Omni MI_02 只读 Report 01 配对清单，核验无线 PID 与公开槽位后才发送 Report 02 或 03 电量 GET。新增 Azoth、Azoth X、Keris II Ace、Harpe Ace 与 Harpe Ace Mini、Strix Morph 96 Wireless。离线、未验证的 0% 和未知型号显示无读数。 [Squire 实机报文与许可](https://github.com/phifogg/squire-gear/tree/04e622e57d1207e8836620360c12b06c5f6c15a9) · [配对格式独立参照](https://github.com/SteveWang92/peripheral-battery-tray/blob/4959f3ea983c4865407f1f1133ece87c98c8efd4/crates/rog-battery/src/lib.rs) |
| Logitech G435 `046d:0adf/0acb` | Holtek 0ADF 匹配 FF00:0001 双向 64，读取链接与路由，只有远程已启用才按原协议读取电压并显示估算。Realtek 0ACB 识别接收器且不触发中断音频的维护桥接。 [Holtek 请求与回包](https://github.com/DsGrilo/G435-Battery-app/blob/3bcb6a96d1bfbeca471c0f07f16be40d3ce0bc0e/dongle.py#L63-L86) · [Realtek 桥接实机证据](https://github.com/HeyOkay/HaloBattery/blob/0a0fb7a2c324c8e8e3e044da44acb9f942bd4317/docs/protocols.md#L32-L44) |
| 标准外设 HID 备用路径 | 系统电量属性为空时，USB 与已连接 Bluetooth HID 按实体读取 `0006:0020`（Battery Strength，按逻辑上下界）或 `0085:0064`（Relative State of Charge，0–100%）。先核对全部电量声明的归属，再读取支持单位与绝对标量的 Input／Feature 元素。充电与电池在位须同范围。通过 `IOHIDDeviceGetValue` 读取指定元素，无键盘输入回调。保护端点遵循现有授权。Power Device Percent Load、设计容量百分比、剩余容量与厂商用法各有独立语义。 [USB-IF HID 用法](https://usb.org/hid) · [HID Power Devices §4.2.5](https://www.usb.org/sites/default/files/pdcv11.pdf#page=37) · [Apple 元素读取](https://developer.apple.com/documentation/iokit/1588657-iohiddevicegetvalue) |
| Bluetooth LE BAS 多实例 | 已连接且已关注的设备分别读取 `180F` 的 `2A19`，用唯一、单位正确的 `2904` SIG 描述码识别部件。可读 `2BED` 的明确不在位只影响所属服务，存在 Identifier 时核对该实例的 `2904`。主电池可填整机行，无明确主电池时独立部件保留。最短轮询间隔 60 秒，样本 180 秒过期，App 的本地 GATT 会话最长 300 秒。迟到回包按对象与动作隔离，超时不清掉其他实例。 [BAS §3](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/BAS_v1.1/out/en/index-en.html) · [GATT 描述格式](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/Core-54/out/en/host/generic-attribute-profile--gatt-.html) · [CoreBluetooth 连接语义](https://developer.apple.com/documentation/corebluetooth/cbcentralmanager/retrieveconnectedperipherals%28withservices%3A%29?changes=__6) |
| Logitech Centurion／G735 | `046D:0AF7` G PRO X 2、`0B18` G522、`0B45` G PRO X 3、`0B35` A20 X 接收器及 `0B2E` A20 X 有线，在各自唯一 `FFA0:0001` 走已确认的 Report `51` 或带地址的 `50 23`。`0AD8` G735 独立走唯一 `FF03:0001` 的 271 字节 `F2`。只查路由、功能索引和电池状态，按当前响应中的百分比直接显示。 [BatteryTray 参考](https://github.com/qu1ncky/BatteryTray) · [G PRO X 2 捕获](https://github.com/PyFlat/Device-Battery-Info/blob/main/AGENTS.md) · [G522](https://github.com/Sapd/HeadsetControl/pull/592) · [G PRO X 3](https://github.com/Sapd/HeadsetControl/pull/618) · [A20 X](https://github.com/Sapd/HeadsetControl/pull/641) · [G735 原始观测](https://github.com/symNistaken/TaskbarVitals/blob/main/src/drivers/logitech_g735.cpp) |
| HyperX Flight／Flight S、Stinger Core、Cloud II Wireless、Pulsefire Haste／Haste 2／Dart | [新增 14 对 USB VID/PID 的接口与模式](HyperXAdditionalBattery.swift) 明确区分 Kingston 和 HP 的接口及报文。有独立实机电压范围的 Flight 显示估算；型号使用公开体系报告百分比时显示直报。具体芯片及新增变体按各自端点验证。 |
| HyperX Haste 2 Core／Mini `03f0:0ab5/0da0` | 仅对同一物理设备的唯一 FF00:0001、已声明 64 字节双向报告号 50–53 的集合发送只读请求。Core 在无线恢复时的 40% 启动读数被暂缓。 [NGENUITY 实机抓包](https://github.com/PMarinov1994/ngenuity-linux-cli/tree/main/captures) · [Windows 读取路径](https://github.com/ferloom/Wireless-Device-Battery-Monitor/blob/main/src/drivers/hyperx_ngenuity.rs) |
| Kingston Dart 有线 `0951:16e2`、Kingston Flight PS `0951:1749` | 前者在 MI_01 FF13:0001 使用公开的 51 心跳查询并拒绝未初始化的零。后者从 MI_03 FF90:0303 的 20 字节接口显示原始电压。型号专属校准及充电状态仍缺。HP Dart `03f0:068e` 和 Flight PS `03f0:0c8c` 保留身份、无读数。 [Dart 读数记录](https://github.com/Kota0674/pulsedart/blob/main/re/vendor_protocol.md) · [Kingston Flight PS 实机](https://github.com/franco314/hyperx-battery/blob/main/PLAN.md) · [HP Flight PS 无应答](https://github.com/ferloom/Wireless-Device-Battery-Monitor/issues/565) |
| HyperX Cloud III Wireless `03f0:05b7/0c9d/0fcc`，Cloud II Core Wireless `03f0:0995/0795` | FF13:0001，62 字节 Report 66 电量与充电查询。0% 有效，充电应答缺失时保留已报百分比。 [HaloBattery 协议](https://github.com/HeyOkay/HaloBattery/blob/0a0fb7a2c324c8e8e3e044da44acb9f942bd4317/docs/protocols.md) · [Cloud II Core 实机](https://github.com/HeyOkay/HaloBattery/issues/155) |
| HyperX Cloud III S Wireless `03F0:06BE/02CC`、Cloud Stinger 3 Wireless `03F0:03C6` | 独立验证过的 `MI_03 / 01C0:0001` 双向 Report `0C`，64 字节，报告有效负载 63 字节。Cloud III S 验证链路后读取设备百分比和充电状态。Stinger 3 同集合只发经实机验证的 `06` 电量查询，充电未知。拒绝请求回显、无效值和 `FF` 无读数。 [Cloud III S 物理端点和电量](https://github.com/Sapd/HeadsetControl/issues/486) · [原厂流量](https://github.com/LennardKittner/HyperHeadset/issues/36) · [Stinger 3 同协议实机](https://github.com/ferloom/Wireless-Device-Battery-Monitor/issues/313) |
| HyperX Cloud Core Wireless `0951:173F`／USB-C `0951:1740` | 173F 只在已知产品字符串及唯一 `MI_03 / FF00:0001` 的 64 字节 Feature Report `FF` 上发送一条状态请求，150 毫秒内查询回包。放电 `3441 mV`、充电 `4188 mV`、关机带残留电压均回放；继续用毫伏，百分比未知。1740 走独立身份和无读数路径。 [公开实机电压及端点](https://github.com/LennardKittner/HyperHeadset/issues/59) |
| HyperX Cloud Stinger Core Wireless `0951:1713`、PlayStation `03F0:0B93` | 1713 的 `MI_03 / FF00:0001` 验证 64 字节 Feature Report `FF`，按只读链路和电池应答显示毫伏。公开记录为 `3702 mV`，测试以该记录构造应答。0B93 的实机只确认 `FF00:0001` 集合，尚缺成功请求与回包，显示身份及暂无读数。 [BatteryTray 型号与观测](https://github.com/qu1ncky/BatteryTray/blob/main/src/providers/devices/hyperx.rs) · [0B93 实机枚举](https://github.com/ferloom/Wireless-Device-Battery-Monitor/issues/94) |
| HyperX Cloud Alpha Wireless `03f0:098d`，Cloud Alpha 2 Wireless `03f0:08be` | Alpha 是 MI_03 / FF43:0202、Report 21，Alpha 2 是 MI_02 / FF13:FF00、64 字节 Report 52/53 与 50/51。只在耳机在线时用设备返回的百分比，充电字段按各型号独立解码。Alpha 2 音频 USB 端点 0ABE 不查询。 [HaloBattery](https://github.com/HeyOkay/HaloBattery/blob/0a0fb7a2c324c8e8e3e044da44acb9f942bd4317/docs/protocols.md) · [Alpha 2 实机充电字段](https://github.com/Sapd/HeadsetControl/blob/master/lib/devices/hyperx_cloud_alpha_2_wireless.hpp) |
| 雷蛇 BlackShark V2 Pro 2020 `1532:0528`，BlackShark V3 X HyperSpeed `1532:057c/057d`，Kraken V4 `1532:056c` | 依次限定 FF00:0001 的 Feature FF、MI_00 / FF82:0001 的 Feature 07，以及 FF14:0001 的双向 Report 02，均 64 字节。V2 Pro 2020 为档位且充电时百分比不可靠，仅显示充电中。V3 X 的 0 占位视为未知。未接入需要切接收器模式的型号。 [HaloBattery](https://github.com/HeyOkay/HaloBattery/blob/0a0fb7a2c324c8e8e3e044da44acb9f942bd4317/docs/protocols.md) · [V3 X 样本](https://github.com/HeyOkay/HaloBattery/issues/280) · [BatteryTray 协议](https://github.com/qu1ncky/BatteryTray/blob/ebf0b2092272e7ddca014a7ed501c0f5958e9672/src/providers/devices/razer_audio.rs) |
| 雷蛇 BlackShark V2 HyperSpeed `0565/056e`、Barracuda X Chroma `0574`、Kraken V4 有线 `056b`，以及 V3／V3 Pro `0576/0577/0579/057a`、Barracuda Pro `053a` | 前四个 PID 只在已确认 FF14 电量集合使用 GET。后五个 PID 只注册非独占输入回调，收不到有效新报告时显示无读数。Barracuda Pro 的公开通知抓包在 Synapse 已进入远程模式时取得，应用本身不切换模式。 [BlackShark V2 HS](https://github.com/openrazer/openrazer/issues/2316) · [Chroma](https://github.com/openrazer/openrazer/issues/2704) · [V3 链路记录](https://github.com/HeyOkay/HaloBattery/issues/519) · [Barracuda Pro 抓包](https://github.com/HeyOkay/HaloBattery/issues/10) |
| Sony DualSense / Edge / DualShock 4 `054c:0ce6/0df2/05c4/09cc` | macOS 系统电量属性优先，USB Report 01（64 字节）和经典蓝牙 31 / 11（78 字节，校验 CRC）被动监听，无 HID 查询、握手和模式切换。档位显示约值。DS4 官方 USB 无线接收器 `054c:0ba0` 用确切连接标志滤除离线回包。短报文和无报告时显示无读数。 [Sony Linux 驱动公开格式](https://github.com/torvalds/linux/blob/3f7938b1aec7f06d5b23adca83e4542fcf027001/drivers/hid/hid-playstation.c) · [DualSense 描述符和抓包](https://github.com/nondebug/dualsense) |
| Nintendo Switch Pro `057e:2009` USB 和蓝牙、Joy-Con 左 `2006`／右 `2007` 蓝牙 | 仅读当前系统已经接收的完整 Report 30，USB 64 字节、蓝牙 49 字节，五档显示约值。无完整报告时保留无读数，零写入。 [Nintendo 实机协议捕获](https://github.com/dekuNukem/Nintendo_Switch_Reverse_Engineering) · [Linux 驱动](https://github.com/torvalds/linux/blob/master/drivers/hid/hid-nintendo.c) |
| 8BitDo SF30/SN30 Pro、Pro 2/3、Ultimate 2 D-Input | 已证实的增强输入报告以 USB／蓝牙模式分别约束。零写入；共享或占位字段以具体版本规则处理。 [精确白名单及来源](EightBitDoControllerBattery.swift) |
| 8BitDo Retro Mechanical、Xbox Retro 87、Retro R8 | 五个有线或接收器 VID/PID 只做 USB 枚举。外部 Windows 实测 202E 有百分比，缺足以复现的公开帧。5205／5206 缺数字电量，接收器不会生成未确认的配对配件。 [上游实机](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/issues/45) · [五种 USB 身份记录](https://github.com/paulocezarvjr/8bitdo-linux/blob/ccc8fa934f594dd155e66fa3ab954b26be5a2419/docs/protocol-findings.md#L5-L73) |
| GameSir Nova `3537:1098/100f`、Cyclone 2 `3537:100b/1053`；Flydigi Vader 5 Pro `37d7:2401`、Apex 5 `37d7:2501` | Nova 只读 USB 的 MI_02 / FF7A 设备状态，电量 FF 只表示充电；Cyclone 仅接受现有完整输入流，在 GameSir 明示的 DS4 USB 模拟中保留无读数；Flydigi 厂商集合只查询已公开的 GetInfo，根据设备档位显示约值。 [精确端点与公开样本](GameSirFlydigiBattery.swift) · [Cyclone 模拟占位](https://github.com/vdemonchy/cyclone2-linux/blob/main/docs/protocol.md#ds4-mode-playstation--no-usable-battery-source) |
| ARDOR GAMING Fury V2 `1d57:fa60` | 2.4 GHz 物理接收器的 MI_02／000A:0000、5 字节输入，无输出与 Feature。两次相符档位才报告，未识别型号显示接收器及无读数。 [50% / 75% 公开采样](https://github.com/fuyue521/Wireless-Device-Battery-Monitor-CN/blob/1f9a39375d6da917443301a2b26d75bae94b55c4/docs/ardor_fury_v2.md) |
| SteelSeries Arctis／Nova／GameBuds USB | 38 个 `1038` PID 由 [白名单与路由](SteelSeriesAudioBattery.swift) 明示。Nova 5X 的公开回包重放为 97%；不同代 Nova 7、Arctis 7+／Pro 和基站分别解读直报与档位。GameBuds 取活动耳塞较低值，充电盒未知。 [Nova 5X 抓包](https://github.com/CachyOS/distribution/issues/628) · [HeadsetControl 型号源码](https://github.com/Sapd/HeadsetControl/tree/beab03c6f762da875bc312ff2e5d1e667d1ed56e/lib/devices) |
| AULA／MCHOSE／VGN BY 键盘 | 仅精确物理接收器的 FF02:0002 和 20 字节编号 Report 13。按公开 ID 与独立身份码命名，未识别但已确认协议的设备显示通用名称。查询后至少间隔五分钟。 `05ac:024f` 两个实体无对应授权查询证据，沿用被动识别。 [白名单与验证](AulaMchoseBattery.swift) · [报告 13 公开源](https://github.com/qu1ncky/BatteryTray/blob/ebf0b2092272e7ddca014a7ed501c0f5958e9672/src/providers/aula_mchose.rs) |
| AULA F87 Pro V2／MINI 60 HE PRO HFD 接收器 | 独立 Swift 实现。两个确切产品名配合 `0C45:FEFE` 和同一实体唯一的 `MI_03 / FF60:0061`。用户确认兼容与主动后发一条 32 字节无编号 `AA 10 18 00` 状态读取，核对帧长、头、命令、负载和两个地址字节。回放 48% 与 76%，区间 1–100，无已验证充电位；每次完成后至少隔五分钟。 [白名单与解析](AulaHFDKeyboardBattery.swift) · [F87 公开回包](https://github.com/wushuai0802/myfinder-device-battery/blob/main/engine/upstream-protocols.md#aula-f87prov2-0c45fefe-24-ghz-receiver) · [MINI 实机](https://github.com/wushuai0802/myfinder-device-battery/pull/901) |
| AULA F87 Pro V2 C HFD 接收器 | `38A6:2712`、`AULA F87ProV2C`、`MI_02 / FF68:0061` 64 字节与 `0C45:FEFC`、`AULA F87ProV2C Dongle`、`MI_02 / FF80:0001` 32 字节。沿用单次无编号 Output 状态读取和五分钟限频。各自核对页头、全帧长度、机内身份和百分比范围。公开实机应答前缀回放分别为 16% 与 100%，未公开的尾部用于回放时补零。充电状态未知。本项目只采用协议事实，使用独立 Swift 实现。 [两款接收器实机](https://github.com/wushuai0802/myfinder-device-battery/pull/1325) · [回包前缀和原厂路由记录](https://github.com/wushuai0802/myfinder-device-battery/pull/1325.patch) |
| 融元／Yichip `3151:5026` | 严格限定设备 USB 名称及同一实体的 MI_02、FFFF:0002、64 字节未编号 Feature。只发送 F7 状态查询，独立解析在线键盘与鼠标槽，忽略休眠的存留值和空鼠标槽的 100% 占位。 [上游实物抓包和唤醒复测](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/issues/4) |
| AJAZZ AJ159 APEX 8K 底座 `3151:5007` | 仅同一 USB 实体的唯一 `MI_02 / FFFF:0002` 且声明同集合 Feature 05。发一次 64 字节未编号 F7 状态查询，再取 Feature 05。回放稳定 100%、重连误报帧、未就绪零和越界。状态报告无已验证的充电字段。本轮采用公开硬件事实并独立实现。 [原版身份确认](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/issues/11) · [独立实机状态与重连回包](https://github.com/Aiacos/ajazz-control-center/commit/1f2be0c) · [实机端点与收发记录](https://github.com/Aiacos/ajazz-control-center/blob/develop/docs/protocols/mouse/aj_series_opcode_table.md#4--battery-model-0xf7-status-poll-then-get_feature-report-0x05) |
| HP Professor 1／KYSONA 共用接收器 `3151:5031`、AJAZZ T520 Max `a8a4/a8a5:2266` | 前者要求 USB 产品名、MI_02／FFFF:0002、Feature 05 及 33 字节，已公开无线实测 90%，充电状态未知，接收器无法区分共用该身份的品牌。T520 Max 仅在 FF01:0010 先读取固件标识并匹配样本，再读电量；回放无线 39%、有线 51% 充电。 [HP 实机](https://github.com/HeyOkay/HaloBattery/issues/615#issuecomment-7297435696) · [T520 Max 实机](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/issues/35) |
| MCHOSE A7 V3 系列 `3837:1014/1018` | 保留精确 USB 型号，只在同一实体的 MI_02／FF01:0001 证明双向 64 字节 Report 4D 后进行一次电量 GET。42% 抓包已回放，未知描述符、短报文、链路断开均无读数；不使用 Windows 的 HidP 例外。 [42% 实机抓包](https://github.com/wushuai0802/myfinder-device-battery/issues/276) · [型号及固件差异](https://github.com/wushuai0802/myfinder-device-battery/issues/535) |
| MCHOSE V9 Pro `291d:385d`、V9 Turbo+ `3837:600a` | 精确 USB 产品名、MI_00／FF90:0001 和双向 64 字节 Report 55，只发一次电量 GET。回放 V9 Pro 的 100% 档位与 Turbo+ 的 80%。V9 Pro 充电或外部供电时隐藏设备可能冻结的电量。 [V9 Pro 实机](https://github.com/evren-oct/vigil-watt/pull/15) · [Turbo+ 实机](https://github.com/wushuai0802/myfinder-device-battery/issues/61) |
| MCHOSE A5 V3 Pro／Ultra、K7 V2 Pro／Ultra+、G87 V3、V9 Pro 2 | A5/K7 要求确切 USB 产品名、MI_02 FF01:0001 和原厂配对码且在线。G87 V3 只在 `3837:1015` 同名的 MI_02 FF80:0001 发 QHW 0904。V9 Pro 2 `3837:6011` 仅走 MI_03 FF07:0222 的 MC 电量请求。G87 和 A5/K7 Pro 为合成回包，V9 Pro 2 和 K7 V2 Ultra+ 有独立 Windows 实机读数。 [原厂 M HUB](https://www.mchose.com.cn/assets/main-BI5STz0u.js) · [G87 实物身份](https://github.com/ferloom/Wireless-Device-Battery-Monitor/issues/888) · [K7 V2 Ultra+ 实测](https://github.com/maoleng/Wireless-Device-Battery-Monitor/blob/22e3e8528f8415e656d4ef7830213a7c4ec0b594/src/drivers/mchose_modern.cpp#L1-L21) · [V9 Pro 2 实测目录](https://github.com/maoleng/Wireless-Device-Battery-Monitor/blob/22e3e8528f8415e656d4ef7830213a7c4ec0b594/README.md#L225-L235) |
| NuPhy WH80、ATK V75X／Z87、VGN N75 Pro | WH80 限定经公开证实的 19F5:A011 USB 和 19F5:8F01 接收器的独立 64 字节 HID 集合，按档位显示。Evision 路径同时约束 VID/PID、USB 产品名及 FF1C:0092 的 Report 04，接收器查询至少间隔十分钟。 [精确端点和资料](NuPhyAtkBattery.swift) · [公开型号实机](https://github.com/HeyOkay/HaloBattery/pull/368) |
| KYSONA M600 `3554:f57c/f57d`、Pulsar `f507/f508/f509`、Attack Shark R11 Ultra `fb43/fb44` | MI_01 的 FF02:0002／Report 08，只读 17 字节链路与电量报文，并校验校验和。F5D5 由多个品牌共用，显示通用鼠标名。 [Linux HID 驱动](https://github.com/torvalds/linux/blob/master/drivers/hid/hid-pulsar.c) · [R11 Ultra 两种连接实机](https://github.com/pixelinterest/AS-R11Ultra-Battery-Tray/blob/HEAD/protocol.md) · [集合定义](https://github.com/ferloom/Wireless-Device-Battery-Monitor/blob/main/src/drivers/compx.rs) |
| Pulsar X2 V3／eS 有线 `3710:3402/3406`，1K／8K USB 接收器 `5402/5403` | MI_03、FFFF:0001、64 字节未编号 Feature。先确认无其他请求处理中，再发一次电量 GET。接收器的同样旧结果须有本次查询的处理中标志；5402 可读 USB 供电和配对身份，5403 按共用接收器显示通用鼠标名。 [5403 实机 24%](https://github.com/HeyOkay/HaloBattery/pull/213) · [5402 厂商通信抓包](https://github.com/packerlschupfer/pulsar-mouse-linux/blob/main/src/pulsar_mouse/drivers/xlite_v4_wireless.py) · [3406 实机路径](https://github.com/darthsoup/PulsarBattery/blob/master/PulsarBattery.Device/Sonix64Backend.cs) |
| Corsair VOID、HS70、HS80、Virtuoso | 22 个确切 `1b1c` USB PID，旧型号读能区分充电与已满；Bragi ID 通过设备或连接槽验证，只取同一报告区的读数。HS80 `0a6a` 是充电专用身份，零查询。 [白名单与只读命令来源](CorsairAudioBattery.swift) |
| Turtle Beach Stealth 700 Gen 3 PC / 700P / 700X | 以确切 USB 身份提供无读数状态，优先系统发布的电量。公开 700X 读路径在设备端启用 CoAP 客户端，目前缺少 per-handle 隔离和 GET-only 兼容证据。 [USB 身份和路径](TurtleBeachBattery.swift) · [700X 实机协议](https://github.com/PaulRichez/halobattery-stealth700/blob/c4fc48a5f44f26cad23e6f393510a74b29b3ff42/docs/protocol.md#L52-L85) |
| HECATE G5 Max `35bb:a00b/a211` 与 JBL Quantum 520／650／950 | HECATE 独立使用 D0 无线／E0 有线。JBL 采用证实的 FF12 输入 86、Feature 88，并检查实体、宽度及精确报告号，950 底座先确认耳机在线。 [白名单与实机证据](HecateJBLBattery.swift) |
| 8BitDo Ultimate 2 X-Input `2dc8:310b` 与 GameSir G7 Pro 8K Aimlabs `3537:10c5/10c6` | 310B 只在 FF7A:0001 读取厂商身份，明确确认 6013 接收器后才读取电量；游戏输入集合不打开。G7 Pro 仅用厂商应用同款只读配置查询，验证实时报告电量字段。 [精确匹配与证据](SecondaryControllerBattery.swift) |
| LAMZU Maya／Maya X／Atlantis Mini／TACHI，Scyrox V6S／V8S／V12 系列 | LAMZU 只在 Aurora 的精确 VID/PID、Feature 0 和端点证据下查询，接收器在读电量前后验证同一关联身份。Scyrox 使用官方 S-Center 的 Report 08/2E，应答内同时验证设备身份和连接。 [精确白名单与官方来源](LamzuScyroxBattery.swift) |
| CompX Report 08 鼠标与接收器 | 统一限定 MI_01 / FF02:0002 双向 17 字节。无线先查是否关联，再读电量。丢弃请求回显、外设备答及校验不符。应答报告使用 USB 供电时额外标注该状态。详见下表。 [BatteryHub 独立公开协议](https://github.com/ferloom/Wireless-Device-Battery-Monitor/blob/0709897390d54f4ce5d5e87a317b7f1bbe711345/src/drivers/compx_extra.rs) · [BrimDeck](https://github.com/MoFeng2223/BrimDeck/blob/d3215210e2f337c93784e862bea9830754030819/src/BrimDeck.Core/DeviceProtocols.cs) · [HaloBattery](https://github.com/HeyOkay/HaloBattery/blob/0a0fb7a2c324c8e8e3e044da44acb9f942bd4317/providers/pulsar.py) |
| AJAZZ AJ139 V2 MC `a8a4:2255` 有线、`a8a5:2255` 接收器 | 匹配精确 USB 产品名以及 FF01:0010 双向 64 字节。只读 30 应答，0 视为未知。其他品牌共用这组 ID，通用产品名和 APEX 不开放该命令。 [macOS 实机驱动](https://github.com/werquess/ajazz-aj139-macos/tree/2972434c7fd96021844541f0e2dd75f358b39435) · [共享芯片 ID 记录](https://github.com/MoFeng2223/BrimDeck/blob/d3215210e2f337c93784e862bea9830754030819/src/BrimDeck.Core/DeviceProtocols.cs#L1004-L1036) |
| Keychron Ultra-Link `3434:d028`、Link-KM `3434:d026`、M5/M6 8K USB `d048/d049`、Nape Pro USB `0440` | 共享接收器先核对配对列表中唯一活动外设，匹配 M5、M6 8K、M6 或 Nape 后才发电量 GET。厂商 FFC1 和 FF60 集合分别按型号和模式约束。 [Ultra-Link macOS 实机](https://github.com/bryanoliveira/mac-battery-monitor/blob/53bfdbd789a1963b2049d5296eed977c905cc02e/docs/PROTOCOLS.md#L7-L23) · [Link-KM 实机](https://github.com/HeyOkay/HaloBattery/issues/270) · [Nape macOS 报文](https://github.com/takizawa122112-boop/NapeBar/blob/5ce291433f504a6c6841754d8766a86452cf3a50/mac/Shared/DeviceStateStore.swift#L140-L175) |
| Keychron 4K Link `3434:d038`、1K Link `d030/d031`、Type-C Link-KM `d029` | 4K Link 按官方 Launcher 确认协议、型号和在线状态后读 FF0A:0001。1K Type-A 通过 MI_01／008C:0001 的 Feature 51 读相符槽位；Type-C 只在确认前后槽位相同后接受被动 Report 54 事件。D029 在 FFC1:0001 仅允许已活动的 M6 D064。 [4K Launcher](https://launcher.keychron.com/) · [D030 实机驱动](https://github.com/maoleng/Wireless-Device-Battery-Monitor/blob/22e3e8528f8415e656d4ef7830213a7c4ec0b594/src/drivers/keychron.cpp) · [D029 实机驱动](https://git.krisgfx.com/krisgfx/Wireless-Device-Battery-Monitor/src/commit/9f29d69579c176cf3e48d1a52a0602bee076919a/src/drivers/keychron.cpp) |
| WEIKAV NUT75 2.4G `0c45:fef9` | 精确产品名 `NUT75 2.4G`，FF60:0061 双向 64 字节无编号报告。只读电量，不推断充电。上游替代实现仍列为待实机，当前为合成回放。 [MyFinder 协议证据](https://github.com/wushuai0802/myfinder-device-battery/blob/14cea9ee9d35e69730b63fbd81a650a83540a975/engine/providers/weikav_nut75.py) |
| SteelSeries Aerox 3、5、9 和 Prime／Prime Mini Wireless | VID `1038`，精确 PID 如下，MI_03 / FFC0:0001 双向 64 字节。接收器 D2、有线 92。低位 1…21 为 5% 档位，0 为空闲或无读数，大于 100 拒绝。 [Aerox 3 实机协议](https://alloy.szymon-wilczek.me/protocol/steelseries-aerox3-wireless.html) · [Aerox 9 实机对照](https://github.com/HeyOkay/HaloBattery/issues/79) · [各型号 USB 路径](https://github.com/MoFeng2223/BrimDeck/blob/d3215210e2f337c93784e862bea9830754030819/src/BrimDeck.Core/DeviceProtocols.cs#L1552-L1585) |
| SteelSeries Aerox 3 Wireless Gen 2 `1880` | 独立 Swift 实现。原厂 GG 的 `BC` 链路状态与 `92` 主电池，只选择同一实体唯一的 `MI_02 / FFC0:0001` 64 字节无编号输入输出。`92` 回包字节 2 是主电池百分比，`FF` 无读数，备用槽不计入。`1882` 只识别身份。 [Rivalcfg 实机及固件](https://github.com/flozz/rivalcfg/pull/294) · [GG 原厂实现](https://gg.steelseries.com/dashboard/assets/index-DM8MWDSX.js) |

| CompX 型号或接收器 | 无线 VID:PID | 有线 VID:PID |
| --- | --- | --- |
| Red Square Kiro 1K | 3554:FB5A | — |
| VGN DragonFly F2 Ultra+ / F2 Pro Max | 3554:FB49 / 3554:FB3E | — |
| VGN Dragonfly 3 Master+ | 391D:1A05 | 391D:1005 |
| VGN Dragonfly 4K | 3554:F505 | — |
| Scyrox V6 / V8 | 3554:F5F7 | 3554:F5F6 |
| LAMZU 共用接收器、Thorn | 3554:F50D、3554:F510 | 3554:F50F（Thorn / Atlantis Pro） |
| Cougar Revenger Pro | 3554:F5DF、3554:F5DC | 3554:F5DE |
| Redragon M991 / K1NG Max | 3554:F5D5 | 3554:F55E |
| GravaStar Mercury X | 3554:F575 | — |
| Force One Phantom PRO | 3554:F5CC | 3554:F5CA |
| ATK 共用 8K、ATK A9 SE / VXE R1 Nearlink | 373B:101B、373B:10C9 | — |
| Hitscan Hyperlight | 3770:0300 | — |
| Corsair Sabre v2 Pro Ultralight | 1B1C:2B2A | — |

| SteelSeries 型号 | 无线 PID | 有线 PID |
| --- | --- | --- |
| Aerox 3 Wireless | 1838、1878 | 183A、187A |
| Aerox 5 Wireless | 1852、185C、1860 | 1854、185E、1862 |
| Aerox 9 Wireless | 1858、1874 | 185A、1876 |
| Prime Wireless / Prime Mini Wireless | 1840、1848 | 1842、184A |
| Aerox 3 Wireless Gen 2 | 1890 | 1892 |
| Rival 3 Wireless / Gen 2 | 1830、1872 | — |
| Rival 650 Wireless | 1726 | 172B |

Aerox Gen 2 单独验证应答的命令字、充电状态和直接百分比。Rival 的 MI_03 或 MI_00 上只请求 FFC0 厂商控制集合，两次应答一致才发布读数。无回显格式需要零填充和非零电量。 [Aerox Gen 2 实机](https://github.com/flozz/rivalcfg/issues/276) · [Rival 650 实机接口](https://github.com/flozz/rivalcfg/pull/202)

Swift 查询和解码依据协议事实实现。GPL、AGPL、Apache-2.0 等实现用于核对设备、报文和行为事实。Squire 公开抓包及 G435 电压曲线的许可和来源在 [第三方声明](../../THIRD-PARTY-NOTICES)，该声明与上游根许可证均随应用包提供。

## 上游来源和许可

| 公开来源 | 本分支使用方式 |
| --- | --- |
| `c26e5a2b706ae28a8b9fd07e9d7d343ff7311f81:logitech_hid.py` | HID++ 报文布局、IRoot 特性查找、先读 `0x1004` 再读 `0x1000`、分段读名称的协议事实。根据公开规范重写 Swift 解码及 macOS IOKit 传输。该树中没有许可证文件，Swift 未逐行复制 Python 实现。 |
| `31cc90cafea2014f29b292cac285996124805b06:razer_hid.py` | 雷蛇 90 字节布局、XOR 校验、两个读取命令、8 个 PID 和 `MI_00`。该树没有许可证文件，后续首个许可证提交是 `45afe970d5515259b0e63e1a9d952dd6ff0404ba:LICENSE`。Swift 根据协议事实重新实现，OpenRazer GPL 源码仅用于交叉核对字段、命令及接口。|
| `178e5c511868add6cf1417f0ad0e6647ddb496b3:devices.py:1294–1307` | 罗技接收器 PID 表，作为被动识别目录。配对外设名称来自 `0x0005` 回包。 |
| `bd40b939ad6486bdcceaaa83981a330b6e81e321:README.md:19,30` 与 `core_bridge.py:31` | Windows 版标准 BLE Battery Service 路径和私有依赖的历史依据。macOS 路径使用系统发布结果。 |
| `6d8a4176aa3b18fe173e74e57ea7ea8bcfadce3c:Cargo.toml:10` 和 `.github/workflows/release.yml:74–81` | 当前 Rust 协议、运行时设备目录和厂商适配位于私有 `mouse-battery-core`，未在公开树中提供。本 macOS 模块的构建和运行无需该私库。 |

保留项目根目录完整 `LICENSE` 与复用代码中的 SPDX 标识。PID 表对应历史提交的 `LICENSE` 与当前上游根许可相同，Git blob 为 `0b13930e030f8c7a9c4150c3823174594777659d`，允许个人学习及非商业本地修改。许可初次加入的公开提交为 `45afe970d5515259b0e63e1a9d952dd6ff0404ba:LICENSE`。

协议字段交叉核对 [Logitech HID++](https://github.com/Logitech/cpg-docs/blob/master/hidpp20/README.rst)、[Logitech 名称与 0x1000 草案](https://lekensteyn.nl/files/logitech/logitech_hidpp_2.0_specification_draft_2012-06-04.pdf)及 [Linux HID++ 0x1004 读解](https://github.com/torvalds/linux/blob/master/drivers/hid/hid-logitech-hidpp.c)。[Bluetooth SIG Battery Service](https://www.bluetooth.com/specifications/specs/battery-service/)记录了标准 Battery Level 的语义。

### 其他公开历史路径

| 路径 | 公开证据与验证范围 |
| --- | --- |
| Logitech HID++ | `c26e5a2:logitech_hid.py` 有协议实现，`178e5c5:devices.py` 有接收器表。当前 `c53f`/G304 已实机，其他表项仍需目标接收器及对应外设。 |
| Razer 鼠标 | `31cc90c:razer_hid.py` 有协议实现，当前验证为完整报文回放。macOS Feature Report 查询、睡眠唤醒、接收器和有线路径均需对应真机。 |
| 标准 BLE | `bd40b93:README.md` 公开 GATT 服务 `180F` 和特性 `2A19`，同提交 `core_bridge.py` 导入私有 Windows 实现。macOS 标准 GATT 路径使用独立实现，需已连接且确实发布 Battery Service 的硬件实测。 |
| 私有设备核心 | `ac4d720:keyboard_hid.py` 已是私有核心兼容层，`178e5c5:core_bridge.py` 的鼠标、键盘调用也在私有包。已接入型号使用上表的公开协议事实。 |
| 雷蛇耳机、HyperX、SteelSeries、Corsair、CompX 等 | `6d8a417:site/js/devices.js` 有展示清单，当前 public Rust 树将实际协议交给私有 `mouse-battery-core`。需控制接口及报文的公开依据和对应设备。 |
| Windows HFP、XInput | 同一展示清单记录 Windows 路径。macOS 需使用提供相同数据的系统接口或单独设备协议，并使用目标耳机、手柄复核。 |

## 独立测试

在仓库根目录运行。第一个执行命令只跑协议样例，第二个命令用于本机已连接 G304 的场景。

```sh
swiftc -swift-version 6 -warnings-as-errors macos/Sources/Models.swift \
  macos/Sources/DeviceDiscovery.swift macos/Sources/Protocols/*.swift \
  macos/Tests/ProtocolTests.swift macos/Tests/*Replay.swift -o /tmp/wb001-protocol-tests
/tmp/wb001-protocol-tests
/tmp/wb001-protocol-tests --live-g304
```

2026-12-02 在 arm64 macOS 27.0.1（26A434）确认 `G304 Lightspeed Wireless Gaming Mouse` 报告 90%，且标注按档位报告。另两条 `05ac:024f` 记录分别显示 2.4G 接收器和 SONiX valkyrie-87 键盘，电量未知。本机当时没有已连接蓝牙设备。其他罗技接收器、实际 `0x1004` 硬件、系统拒绝访问及外设休眠未实测。

本机没有枚举到雷蛇 USB HID 设备。`bash macos/test.sh` 中的雷蛇样例以完整 90 字节请求和响应回放，覆盖忙状态、报文校验、数据长度和状态越界、0/255 换算、AA 跳过充电状态、充电字段越界，以及未知 PID、错误 VID、接口缺失与接口歧义时零发送。结果代表协议和接口筛选逻辑，真机传输仍待验证。

协议样例在 arm64 和 Rosetta x86_64 运行通过，两份优化版均以 macOS 13 为部署目标。基于 `6d8a4176aa3b18fe173e74e57ea7ea8bcfadce3c` 工作树构建的通用 `.app` 通过本地临时签名验证，其 `--snapshot` 入口返回同一组设备和电量。命令输出位于 `/tmp/wb001-rebuild.2a44he/`。
