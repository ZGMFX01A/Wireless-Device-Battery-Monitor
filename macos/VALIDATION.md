# WB-001 macOS 移植清单

Windows 对照固定为 `upstream/main@6d8a4176aa3b18fe173e74e57ea7ea8bcfadce3c`（v3.4.0）。长任务从本地 `44bce33333e4c489dea103f4f230403060d5c286` 继续。

状态使用「本机实测」「回放／自动化」「部分实现」「待实现」「需外部条件」。独立记录设备、连接与平台测试。Windows 的完整运行时目录由私有 `battery-protocol` 生成。下表覆盖公开运行入口和官网明示的设备组，精确 VID/PID 以协议文档和对应代码为准。硬件写操作保持在任务授权范围内。

## 功能

| 项目 | Windows 公开位置 | macOS 入口与验收 |
| --- | --- | --- |
| 菜单栏多设备、类别、名称、电量与样式 | `src/host.rs`、`src/taskbar.rs` | NSStatusItem。三种布局相关选项、四个样式与真实 G304 在旧候选已有交互证据。Windows 全任务栏停靠只有菜单栏内的系统原生位置。 |
| 设备列表、未知／离线、手动刷新 | `src/ui/panels.rs`、`src/view.rs`、`src/service.rs::Slot` | 卡片显示同一连接的历史读数和原时间，菜单栏与提醒以实时样本为准。手动刷新只重读已知 USB、系统 Bluetooth／Game Controller 行和已关注 BAS 会话。重新扫描独立发现设备。面板和菜单栏区分完成、失败、部分失败、限频与空列表。串行合并重复操作，识别权限变化后丢弃旧结果。真正的睡眠、拔插、蓝牙联机和恢复仍需目标硬件验收。 |
| 主题、语言、透明度、优先级、低电量阈值、轮询 | `src/model.rs::Prefs`、`src/ui/panels.rs` | 正常设置入口和即时生效已有旧候选记录，在 `44bce33` 经真实桌面修改主题、语言和图标，退出重启后从原设置入口读回，恢复原偏好。 |
| 识别模式与兼容设备诊断 | `src/model.rs::Prefs`、`src/ui/panels.rs` | 普通、兼容和被动发现未知设备。两次无新增人工发现提示兼容模式。脱敏诊断包含断链、超时、访问、端点、回包和供电状态。四条精确 AULA 接收器路径的主动只读探测要求兼容模式和单独启用。两个命令行快照均使用被动探测策略。 |
| 标准 HID 电量 | Windows 公开设备表所列系统电量设备 | macOS 按 USB 物理父设备、地址唯一的蓝牙 HID 分组。系统属性为空时从标准 Battery Strength／Relative State of Charge 元素只读获取，回放覆盖区间、单位、精度、无值及多个来源。本机两个 `05AC:024F` 都没有声明这些字段，仍分别暂无读数。 |
| 已关注的蓝牙多电池 | Windows 系统蓝牙电量 | CoreBluetooth 返回的多个 BAS 实例分别读取。唯一 SIG `2904` 描述码形成可跨重连的行 ID，重复或未知描述使用当前连接的独立行 ID。主电池明确时用于整机，部件读取失败只影响该实例。单服务、多服务乱序、描述符错误、过期和断开均有模拟。 |
| 固定、隐藏、名称与图标外观 | `src/model.rs::Prefs`、`src/device_display.rs` | 默认显示在线设备。卡片逐件切换，菜单栏右键和设置都能批量清除与恢复。用户合并连接时迁移隐藏与外观，忘记时清理主卡设置。旧偏好兼容和新设备默认状态已回放。 |
| 键盘／蓝牙选取、绑定／解绑 | `src/keyboard.rs`、`src/ui/dialogs.rs` | 键盘选取保存一个主绑定。已绑定键盘和蓝牙设备可从主面板卡片直接移除，经确认后清除应用绑定和显示偏好。系统蓝牙配对由系统设置管理。应用内可主动关联已确认同一实体的多连接。 |
| 多连接合并 | `src/model.rs::merge_endpoint_settings`、`src/service.rs` | 用户确认同一外设后可合并或拆分，有效电量优先，其次有线、接收器、蓝牙。重复 USB 序列号只存摘要，重启后仍按物理位置区分，电量属性要求同端口与同 VID/PID。蓝牙存在地址冲突时不嫁接系统电量。跨连接自动合并仍需稳定协议身份。 |
| 低电量通知 | `src/host.rs::notify_level` | 阈值、确认投递后记录、合并身份去重、按读数精度显示及前台横幅入口。历史值与未关联读数不触发提醒。系统投递仍需用户授权及低电量时的现场验证。 |
| 登录启动与设置窗口尺寸 | `src/autostart.rs`、`src/model.rs` | Login Item 区分启用与等批准，并提供系统登录项入口。通知权限、登录项状态在返回应用、打开设置和唤醒时刷新。尺寸可保存并有边界回放；真实拖拽、系统批准和通知投递仍需可交互桌面。 |
| 更新、更新说明、手动／自动检查 | `src/update.rs`、`src/update/network.rs`、`src/update/schedule.rs` | 手动检查、查看签名说明、下载验证、确认安装和重启分步。实际安装版本的可信说明可按版本提示一次或在设置重开。允许自动任务在可信签名配置下下载和安装，支持失败退避、同摘要自动防循环及手动重试。签名校验、HTTPS 镜像、进度、断点续传、本地替换和回滚已覆盖。正式 macOS 资产、验证公钥与签名团队仍是外部条件。 |

### Windows 偏好对应

| `src/model.rs::Prefs` 字段 | 用户入口、持久化与平台差异 |
| --- | --- |
| `priority`、`style` | 设置的菜单栏优先级和样式，保存后即时重绘。优先级、四种样式和展示规则有自动化覆盖。 |
| `theme`、`lang`、`glass` | 设置的主题、三语／系统语言和透明度。早期候选有正常 GUI 跨进程复测，当前主题和语言等纳入打包品隔离读回。 |
| `engine_mode`、`probe_unknown_devices` | 兼容模式和主动探测分别有确认，默认普通且主动探测关闭。两个选项必须同时满足才能查询已证实的精确路径。撤销任一选项会撤销在途探测的发布许可。 |
| `auto_update`、`update_mirrors` | 设置的自动更新及 HTTPS 镜像，默认关闭自动安装。安装取决于可信的 macOS 发行配置；本地签名测试覆盖替换、重新启动与回滚。 |
| `low`、`poll_interval_secs` | 设置的低电量阈值和轮询间隔。提醒去重、恢复及启用状态有回放，系统投递待现场确认。 |
| `keyboard`、`keyboard_connection` | 设置选取主键盘，连接使用用户确认后的逻辑身份和端点；可解除绑定或逐件记住。不同实体共用 VID/PID 时依赖各自连接身份。Windows 私有自动重连规则仍缺证据。 |
| `bluetooth` | 记住用户选中的系统已连接设备。断开后显示身份与无有效读数，标准 BAS 读取依系统授权。 |
| `aliases`、`device_appearances` | 卡片编辑名称、类别与图标颜色。关联同一实体时迁移应用内设置。 |
| `bound_names`、`bound_identity` | 已确认的绑定身份供弱读数和离线状态复用。主动探测专属绑定在探测关闭时降级为提示行，无活动读数；同一确认连接的常规读数可恢复绑定。 |
| `taskbar_devices`、`taskbar_hidden_devices` | 上游旧白名单仅供兼容解码，现行语义为默认显示在线设备。macOS 按设备保存隐藏也支持清除和恢复。 |
| `taskbar_position` | Windows 任务栏停靠坐标属于 Win32 宿主。macOS 使用系统管理 NSStatusItem 的屏幕位置。 |
| `taskbar_layout`、`taskbar_backdrop` | 设置的菜单栏布局和底框，直接影响同一个状态项。 |
| `last_star_prompt_at` | 主面板／设置打开时检查 15 天间隔。提示实际进入视图才保存时间，用户可主动打开项目链接。 |
| `last_seen_release_notes_version`、`show_release_notes_on_update` | 当前安装版本的可信说明关闭时记为已看，默认开启提示，设置可关闭提示或重新查看。不同版本或未通过校验的说明无法触发弹出。 |
| `settings_window_size` | 设置窗口保存内容尺寸并适配当前屏幕，隔离进程读回与边界回放。尺寸、真实窗口交互和跨进程读取分别记录。 |

### 启动入口与私有探测

| `src/main.rs` 入口 | macOS 用户或测试入口 |
| --- | --- |
| 无参数、`--version` | Finder／LaunchServices 菜单栏启动。`--version` 只输出应用版本并退出。 |
| `--preview`、`--demo-tray` | 预览独立设备面板，或使用演示样本启动真实菜单栏表面。两者用进程内偏好和显式演示标记。 |
| `--smoke-test [compat]` | 普通和兼容两种离线识别检查。两者均跳过实机探测。 |
| `--exercise-tray` | 演示菜单栏，接收 `settings`、`flyout`、`quit`；按真实 AppKit 窗口显示状态回执。 |
| `--gui-child`、`--gpui-update-worker`、`--gpui-health-start` | Windows 宿主内部入口。AppKit 同进程开窗，macOS 有独立签名更新交接和启动确认入口。 |
| macOS `--snapshot`、`--diagnostics`、`--preferences-fixture` | 实机快照、脱敏诊断和隔离偏好验证。夹具按随机 UUID 选取独立偏好域，避开日常应用偏好。 |

| Windows 私有探测变体 | 公开证据与 macOS 行为 |
| --- | --- |
| `AulaHfdWireless56` | OpenAula 确认 56 字节逻辑页跨传输帧。macOS 已用独立状态页支持四条确切接收器路径，覆盖 F87 Pro V2 D、MINI 60 HE PRO 和 F87 Pro V2 C 两款接收器。兼容与主动开关均开启才查询。原版私有 56 字节变体仍缺全页实机交换、目标 SKU 路由及充电字段样本。 [OpenAula](https://github.com/cvanelteren/OpenAula/blob/main/tools/aula.py#L161-L199) · [F87 Pro V2 C 两路实机](https://github.com/wushuai0802/myfinder-device-battery/pull/1325) |
| `SparkLinkV2Wireless` | 上游测试含合成 VID/PID。PlayJoy 原厂网页驱动有普通状态读取。仍需把原版实际 SKU、接收器身份、描述符与同模式成功回包对应起来。HERO 68 Air 的厂商多帧路径属于 Bytech 8K。 [PlayJoy 驱动](https://sparklinkplayjoy.com/assets/index-DwbZ9fGF.js) · [HERO 68 Air](https://github.com/ferloom/Wireless-Device-Battery-Monitor/blob/main/src/drivers/aula_hero.rs) |
| `RongYuanBle77` | 原版实机线程已经给出 AJAZZ AJ159 APEX `3151:402C`、BLE Report 6 和心跳编号 `0x77`。仍缺可访问的服务／特征和 Report Reference、读取授权、完整回包及电量字段。现有 USB F7 走各自确切路径。 [上游实机线程](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/issues/11) · [GearHub 协议记录](https://github.com/scholzri/rainy75-zmk/blob/main/docs/evision-platform.md) |

## 设备与连接

| Windows 公开设备组 | macOS 连接与当前证据 | 下一项／外部条件 |
| --- | --- | --- |
| Logitech LIGHTSPEED、Unifying、Bolt | C53F 已在本机实测 G304 槽 1。C539/C53A/C53D/C541/C547 槽 1、C545 已确认配对后读槽 2、C52B/C532 Unifying 和 C548 Bolt 六槽路径已回放。 | 新增接收器待 macOS 硬件复核。根据公开实物的端点和连接身份逐个增加其余型号。 |
| Logitech G435 | 0ADF Holtek 在耳机已连接且接收器原已启用转发时只读电压估算，0ACB 诊断为需维护模式，无发送。 | 本机无两款硬件。0ACB 需要无中断的只读电量依据；0ADF 需在实机核对路由与纯 GET。 |
| Logitech Centurion、G735 | G PRO X 2 `0AF7`、G522 `0B18`、G PRO X 3 `0B45`、ASTRO A20 X `0B35/0B2E` 使用各自已确认的 `FFA0:0001` 路径；G735 `0AD8` 使用独立 `F2` 集合。各型号使用设备百分比。 | 本机无目标硬件；系统侧唯一接口、睡眠、充电切换待实测。其余耳机需要对应物理接口和可复现的成功电量请求与响应。公开 Windows 总表仅列「部分罗技」；私有目录的逐型号映射仍待核对。 |
| Razer 鼠标、BlackShark | USB／接收器，公开鼠标 15 PID，含 Viper V3 Pro 有线与原厂接收器。耳机 13 PID，V3／V3 Pro 与 Barracuda Pro 特定 PID 仅被动收现有通知。 | Barracuda X 2022、V2 Pro 2023 和部分主机变体需独立于模式切换的 GET 或被动报告。其余新增 PID 需实机，尤其 Barracuda Pro 独立运行会否推送。 |
| ASUS ROG / Omni | Omni 新增 Azoth、Azoth X、Keris II Ace、Harpe Ace／Mini、Strix Morph 96，并有 Azoth／Azoth X 有线路径。 | 六款与原两款需目标硬件。独立接收器和 Keris II Ace 有线缺精确集合证据。 |
| HyperX | Windows 公开列出的 Cloud II／II Core、III／III S、Alpha／Alpha 2、Flight／Flight S、Stinger Core、Core Wireless 均有对应接收器路径。Cloud III S `06BE/02CC` 与 Stinger 3 `03C6` 验证 `MI_03 / 01C0:0001`，使用设备百分比。Cloud Core `173F`、Stinger Core `1713` 和 Kingston Flight PS `1749` 显示毫伏。鼠标 Haste 第一代有线与无线、Haste 2／Core／Mini 和部分 Dart 已回放；Core 恢复初期屏蔽实物已报告的 40% 启动假值。 | 目标硬件待 macOS 实测。Core 有线 `1740` 缺确切控制接口和成功回包，三个毫伏路径缺机型专属校准。Stinger Core PS `0B93` 缺该接收器的有效回包，`0D97` 缺连接模式和同 PID 成功读数。HP Dart `068E` 缺确切电量样本，HP Flight PS `0C8C` 公开实测标准查询无应答。 |
| MCHOSE / AULA / KYSONA | BY 与融元已有路径之外，新增 A5 V3 Pro／Ultra、K7 V2 Pro／Ultra+ 的 1014/1018 明确设备名与配对码，G87 V3 2.4G 的 1015 QHW，以及 V9 Pro 2 的 6011 MC。V9 Pro 2 与 K7 Ultra+ 有外部 Windows 实机读数，其余新路径按原厂协议、实物枚举及合成回包验证。 | 目标实物的有线、蓝牙、充电与睡眠仍待验证。G87 V3、A5 V3 Pro／Ultra、K7 V2 Pro 缺公开成功回包。1015 的其他同 VID/PID 键盘保留独立。AULA F108 Pro 与本机键盘共 ID，需可确认实体的描述符。 |
| WEIKAV | NUT75 2.4G 回放 | 真机与不同连接。 |
| ARDOR GAMING | Fury V2 1D57:FA60 的设备推送，确认两次有效五字节档位数据后发布 | 原始 50% 和 75% 抓包通过回放。需本机硬件及睡眠／热插拔验证；共享接收器的其他鼠标逐型号确认。 |
| KYSONA M600 / Pulsar / Attack Shark R11 Ultra | 公开 USB 直连和精确接收器走 CompX Report 08。Pulsar X2 V3／eS 的有线 3402/3406 与共享 5402/5403 接收器走独立 Sonix GET，5403 的公开实机 24% 已回放。 | 目标硬件验收。Pulsar 3402 缺公开原始有线回复，3406/5403 充电电流未知。Attack Shark X3／R1 的共享身份资料不一致，KYSONA 私有 BLE 需要其准确端点和回包。 |
| 8BitDo | SF30/SN30 Pro、Pro 2／3、Ultimate 2 D-Input 完整输入和 310B X-Input 的独立接收器已回放。Retro 87／R8 五个 USB 身份只做被动识别。 | 202E 虽有外部 Windows 百分比，仍需可复现的读电帧；R8 目前没有数字电量，配件槽缺实物身份与占用回包。310B 需实测与游戏共存。 |
| LAMZU / Scyrox | CompX 及证实的 Aurora Maya／Maya X／Atlantis Mini／TACHI 和 Scyrox V6S／V8S／V12 系列对应 VID/PID，按有线／接收器分别回放。 | 目标硬件身份、合并、睡眠及温启动。其他私有 SKU 需明确端点和语义。 |
| SteelSeries | Aerox 3／Gen 2／5／9、Prime、Rival 3／Gen 2、Rival 650 的对应 USB／接收器；Arctis / Nova / GameBuds 有 38 个已登记 USB 接收器或基站 PID，涵盖直报、五档、九档和活动耳塞语义。Aerox 3 Wireless Gen 2 `1880` 走官方 GG 主电池路径。Nova 4 `12F2`、Nova 4X `12F6` 和 Arctis 7+ 有线 `220C` 被动显示独立身份。 | 目标实机。被动身份及 `1882` 暂缺各自确切读电路径。Arctis 7+ 的已适配接收器为 `220E`。其他异步基站和蓝牙专用模式待精确依据。 |
| Corsair | Sabre V2 Pro Ultralight，以及 VOID、HS70、HS80、Virtuoso 的 22 个精确 USB 耳机身份和 Bragi／旧协议回放。 | 目标实机，其他 Slipstream、Xbox 变体、特殊有线及无线键鼠。 |
| Keychron / NuPhy | Ultra-Link M5／M6 8K、Link-KM M6／Nape Pro、对应直连 USB，另有 4K Link D038、1K Link D030/D031、Type-C Link-KM D029。D030/M3 回放 87%，D031/M6 的被动唤醒事件回放 76%。NuPhy WH80 有线样本和接收器协议已回放，有线公开实测 100% 并充电。 | 目标硬件验收。D031 无新唤醒事件就无读数。Keychron Q6 Ultra、G4 缺对应原厂端点和回包；WH80 接收器缺电量实物回包，K5/K8 的公开材料涉及第三方固件。 |
| ATK / VGN | 部分 CompX 鼠标。N9 Ultra `1204` 的 USB CDC、N9 V2 Ultimate `1262` 的 Report 55，以及 ATK V75X 有线、V75X／Z87／VGN N75 Pro 2.4G 键盘通过回放。 | N9 Pro `11CB` 缺确切同 PID 串口接口和正常回包，其他 N9 USB VID/PID 目前仅识别。N75 Pro 有线缺实物回包，其他键盘型号与已适配部分仍需硬件验收。 |
| Turtle Beach / HECATE / JBL | HECATE G5 Max 双模式和 JBL Quantum 520／650／950 USB 接收器和有线已接入。 | 目标实机。Turtle Beach 三个系列已识别，700X 的公开读取得先开启共享 CoAP 客户端。需要该客户端不影响其他程序的证据，或已确认的普通 GET-only 路径。 |
| Sony INZONE | Buds / H5 / H9 II USB HID 回放；初代 H9 / H7 原生 CDC 接收器，公开 50% 抓包与模拟串口通过回放 | 真机复核 macOS CDC 端点、休眠及独占冲突。H5 两种确切 HID 集合只打开同一实体下的唯一匹配。 |
| Sony PlayStation / Nintendo / GameSir / Flydigi | DualSense / Edge 与 DualShock 4 USB 和经典蓝牙完整输入报告被动监听，校验报文与蓝牙 CRC；档位显示约值，零发送。 | Sony DS4 官方 USB 接收器与 Nintendo Switch Pro USB／蓝牙、Joy-Con 左右蓝牙的完整输入也已回放。目标手柄待本机共存验证；GameSir Nova 两个 USB 身份、Cyclone 两个 USB 被动端点、Flydigi Vader 5 Pro 与 Apex 5 的底层只读路径已回放。GameSir DS4 模拟明确不取伪电量。其他 XInput/GIP、蓝牙和控制模式仍需精确回包或平台依据。 |
| Bluetooth / Windows HFP / XInput | macOS 使用 HID 属性、已连接系统清单和标准 GATT BAS。Game Controller 读取已连接手柄的公开电量，仅在已有原生行均能证明独立时显示，未知重叠时保留原生行，诊断附匿名计数。临时会话标识不进入持久偏好。 | 当前无蓝牙或 GCController 硬件。Apple 公开 API 无可用的 GC 对象至单个 HID/蓝牙实例映射，Windows GIP 及两路径精确合并仍需外部等价证据。 |
| AJAZZ / Red Square Kiro | AJ139 V2 MC 两模式、T520 Max 有线及接收器、AJ159 APEX `3151:5007` 8K 底座和 Kiro `3554:FB5A` 接收器已有只读路径与回放。 | AJ159 NL 缺其共享接收器的型号和槽位规则及原始报文。AJ159 APEX 的 `402C` BLE 与 `402D` 接收器保留证据边界。AJ199 等发布列名的其他变体需分别验证成功端点与设备身份。AK820 Pro 蓝牙有公开系统百分比，2.4G 样本持续误报或无读数。Kiro `3554:F511` 有线已知原版可读，缺原始读电交换且 PID 共享，双连接自动合并待补证。 [APEX 底座实机](https://github.com/Aiacos/ajazz-control-center/commit/1f2be0c) · [Kiro 原版实机](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/issues/52) |
| 本机通用 2.4G 接收器与 SONiX valkyrie-87 | 两个 `05ac:024f` 实体分别归到 `03110000` 与 `03130000`，八个 HID 接口均无标准电量／电源对象。通用接收器在 MI_03/04 暴露 `FF60:0061`，SONiX 在 MI_02 暴露 `FF68:0061`。 | VK HUB 同 VID/PID 只作为通用键盘入口，已命名 VK87 型号使用不同 PID。AULA F108 Pro 的同 VID/PID 产品名为 `F108Pro Dongle`，本机两个产品字符串不同。仍需分别标注到实体、端点的可信只读协议与有效新回复。 |
