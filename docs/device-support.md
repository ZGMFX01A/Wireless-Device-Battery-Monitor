# 设备适配申请与信息采集

[English](#english) | [Русский](#русский)

> [!CAUTION]
> **提交适配申请前，必须先完成以下两项实测（缺一不可，瞎勾选或无法提供有效来源将直接关闭）：**
> 1. **先尝试本软件的「兼容模式」**：打开 **「设置 → 识别模式 → 兼容模式（实验性）」**，若仍未发现请继续开启 **「探测未知设备（实验性）」** 并重新扫描。
> 2. **必须亲测确认官方客户端 / 网页驱动 / 其他软件可获取到准确电量**：如果你自己通过任何软件或方式都看不到该设备的**准确电量百分比**，说明没有可供分析与对照的数据来源，无法适配——**请勿提交申请**。

申请新设备适配，或反馈已有设备的识别、电量、充电及连接状态问题，请选择对应语言的表单。三份表单的字段、必填要求和采集命令一致。

| 语言 / Language / Язык | 表单 / Form / Форма |
| --- | --- |
| 简体中文 | [设备适配](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/issues/new?template=device-support.zh-CN.yml) |
| English | [Device support](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/issues/new?template=device-support.en.yml) |
| Русский | [Поддержка устройства](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/issues/new?template=device-support.ru.yml) |

## 提交哪些信息

- **兼容模式测试结果（必测）**：先开启「兼容模式（实验性）」与「探测未知设备（实验性）」并重新扫描，如实记录是否发现设备及电量/名称表现。
- **品牌与完整型号**：包含 Pro / Max / SE、代数、硬件版本等后缀。不要只写品牌、系列名或简称。
- **官方驱动下载地址或官方网页驱动地址**：至少提供一个与该型号对应的官方地址；如需在页面中选择型号、区域或版本，请注明选项。
- **连接方式及接收器**：明确 2.4G、蓝牙或 USB 数据线；接收器请注明型号、原装/替换/共享/高回报率版本、工作模式和配对设备。
- **版本信息**：本软件版本、Windows 版本与内部版本号（`winver`）、设备及接收器固件、官方驱动版本。查不到的版本请写“未知”。
- **问题与官方客户端/驱动实测对照（必须）**：复现步骤、实际/预期结果，以及**亲测可看到的准确电量百分比与充电状态**。尽量提供同一时间的两边截图与读数，并标注官方驱动运行、退出或未测试。
- **下面的设备识别信息**，以及已测试的休眠唤醒、充电和连接方式切换结果。

## 通用设备识别命令

以下命令无需预先知道 VID/PID，只读取 Windows 中当前存在的 PnP 设备节点，不会向外设发送电量查询或配置命令。

### 方式 A：USB / 2.4G 接收器（推荐：自动插拔差集）

先**拔下**目标设备的 USB 接收器或数据线，在 Windows PowerShell 中完整运行以下命令；看到提示后**插回**接收器/数据线，等待 3 秒按 **Enter**，脚本会自动只输出该设备新增的全部条目：

```powershell
& {
  $q = { Get-CimInstance Win32_PnPEntity -Filter 'Present = True' -ErrorAction Stop | Where-Object { $_.PNPDeviceID -match '^(USB|HID)\\' } }
  $before = @(& $q | Select-Object -ExpandProperty PNPDeviceID)
  Read-Host "请插入目标设备的 USB 接收器或数据线，等待 3 秒后按 Enter"
  & $q | Where-Object { $before -notcontains $_.PNPDeviceID } |
    Sort-Object PNPClass, Name, PNPDeviceID |
    Format-List Name, Manufacturer, PNPClass, Status, ConfigManagerErrorCode, PNPDeviceID,
      @{Name='HardwareID'; Expression={$_.HardwareID -join "`n"}},
      @{Name='CompatibleID'; Expression={$_.CompatibleID -join "`n"}}
}
```

### 方式 B：蓝牙连接

保持目标蓝牙设备已配对、连接并唤醒，在 Windows PowerShell 中运行：

```powershell
Get-CimInstance Win32_PnPEntity -Filter 'Present = True' -ErrorAction Stop |
  Where-Object { $_.PNPDeviceID -match '^(BTHENUM|BTHLEDEVICE|BTHLE)\\|^HID\\(\{|.*BTH)' } |
  Sort-Object PNPClass, Name, PNPDeviceID |
  Format-List Name, Manufacturer, PNPClass, Status, ConfigManagerErrorCode, PNPDeviceID,
    @{Name='HardwareID'; Expression={$_.HardwareID -join "`n"}},
    @{Name='CompatibleID'; Expression={$_.CompatibleID -join "`n"}}
```

使用 `Win32_PnPEntity` 是为了直接取得真实的 `HardwareID` 与 `CompatibleID` 数组；只在 `Get-PnpDevice` 后追加 `Format-List HardwareID` 不保证已取回该属性。使用换行展开数组，避免多条硬件标识被显示成省略号。保留状态异常的当前设备，便于定位驱动或枚举问题，不只筛选 `Status OK`。

字段含义：

| 字段 | 用途 |
| --- | --- |
| `Name` / `Manufacturer` / `PNPClass` | Windows 识别的名称、厂商与设备类别；名称可能是通用名称，不能代替完整产品型号。 |
| `Status` / `ConfigManagerErrorCode` | Windows 设备状态与设备管理器错误码，帮助确认是否存在驱动或枚举异常。 |
| `PNPDeviceID` | 设备实例路径，帮助区分 USB 接收器、复合接口和 HID collection。 |
| `HardwareID` | 硬件匹配标识，通常可提供 VID/PID、REV、MI、COL 等线索，具体字段取决于设备。 |
| `CompatibleID` | 兼容匹配标识；部分 HID 条目包含 Usage Page / Usage（UP/U）线索，不等于完整 HID 报告描述符。 |

这些属性的定义见 [Microsoft：Win32_PnPEntity](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-pnpentity)。

## 怎样确认哪些条目属于目标设备

1. **USB / 2.4G 接收器**：直接运行上面的方式 A，插拔时一次只操作目标接收器或数据线，即可自动筛出该设备的全部 `USB\` 与 `HID\` 条目（含全部 `MI_XX` / `COLXX`），无需人工比对。仅关闭无线外设，通常不会让仍插着的接收器条目消失。
2. **蓝牙**：先在 Windows 中配对、连接并唤醒设备，再运行方式 B。配对节点可能在断开后保留；请同时注明 Windows 蓝牙设置中的连接情况，以及是否能显示电量，不能仅以 PnP 条目存在推断在线。
3. **提交原文**：将相关条目的文本贴入表单；若命令报错或没有结果，请保留错误原文，并补充“设备管理器 → 目标设备属性 → 详细信息 → 硬件 ID”的内容。不要把空输出当成设备没有协议支持的结论。

公开输出前，可遮盖 `PNPDeviceID` 实例路径末段的序列号或蓝牙地址；请保留硬件标识中的 VID、PID、REV、MI、COL、UP、U 等字段，以及同一设备各接口的对应关系。

## 进阶：只读 HID 诊断模式（二线排障按需使用）

常规新设备提交只需提供上面的识别命令输出即可。仅当设备已接入或已确认 `VID:PID`，但实机仍出现**无法识别、选错接口、电量卡死或需要确认 `HIDP_CAPS` / 真实产品字符串 / 原始收发报文**时，可在退出托盘程序与官方驱动后，直接用主程序自带的 `--diag` 参数采集脱敏报告：

```powershell
# 1) 纯只读枚举：查看目标 VID:PID 的全部 HID collection、产品字符串及 Input/Output/Feature 报告容量（零写入）
.\WirelessDeviceBatteryMonitor.exe --diag 0c45:fdfd | Out-Host

# 2) 受控协议跟踪：复用本程序已审计的只读路径采样一次，并记录实际选中的驱动与原始 TX/RX 报文 Hex
.\WirelessDeviceBatteryMonitor.exe --diag 0c45:fdfd --probe | Out-Host

# 3) 额外监听厂商控制页（仅 UsagePage >= 0xFF00，绝不读取标准键鼠输入）并写入文件（也可改用 | Set-Clipboard）
.\WirelessDeviceBatteryMonitor.exe --diag 2dc8:5206 --probe --listen 2000 --out diag.txt
```

安全与脱敏边界：
- 输出自动剥离设备序列号、Windows 实例路径与本地文件路径；
- `--probe` 只运行本程序已登记的只读采样链路，不提供任意字节写入；加 `--compat` 可切换为兼容模式；
- `--listen` 上限 5000 ms，且严格仅监听厂商页（`UsagePage >= 0xFF00`），不触碰键盘按键或鼠标移动接口。

## 适配中可能遇到的问题

- **型号、固件与模式差异**：同品牌、相似名称、相同 VID，甚至同型号不同固件，也可能使用不同协议。2.4G、蓝牙、USB 模式要分别验证；替换或高回报率接收器也可能改变接口。
- **驱动占用**：厂商驱动或网页驱动可能占用通信接口。请记录它运行、退出时的结果；网页驱动需关闭相关标签页。未测试请注明，不要把猜测写成结论。
- **休眠与在线判断**：外设休眠、关机后接收器仍可能存在；Windows 也可能保留配对节点或历史读数。请记录休眠前、唤醒刷新后及关机后的表现。
- **电量与充电语义**：部分设备只上报分档电量，不提供充电状态，或者充电时暂时返回旧值。请对照官方驱动记录插拔充电线后的变化，区分真实的 0%、未知电量和停止更新。
- **共享接收器与多设备**：同一接收器可能连接多个外设。必须确认电量属于哪个设备，不能仅凭接收器存在或同名条目认定型号与电量归属。
- **协议资料与实机验证不足**：本命令提供身份与接口线索，不能直接给出完整 HID 报告描述符、报告长度、报告 ID 或电量命令。适配仍可能需要分析官方驱动/网页驱动的协议，并请设备持有人验证读数、充电、休眠唤醒和切换模式的表现；提供信息不代表已完成适配。

## Apple 外设的连接与采集

- **Magic Mouse / Keyboard / Trackpad**：配对或使用 USB 数据线，再重新扫描。Windows 读取已登记 HID 电量报告，macOS 读取 IOKit 的电量属性或标准 HID 电量。普通、兼容模式使用相同的已登记路径。Windows 旧键盘若只暴露不可查询的 Input 报告，程序不会改动系统 SDP 缓存强行读取。
- **AirPods / Beats**：先配对、连接，再在程序蓝牙列表中选中。Windows 公开广播按 10% 分档，只有地址与型号都能对应当前配对设备时才使用。macOS 读取系统报告里已连接耳机的百分比；系统报告没有提供充电状态时显示未知。
- **iPhone / iPad / Apple Watch**：Windows 和 macOS 均使用安装了 [pymobiledevice3](https://pypi.org/project/pymobiledevice3/) 的独立 Python 3.11+ 环境。手机须已信任电脑，Windows 还需 Apple Mobile Device 服务。网络方式要求系统已能通过 Wi‑Fi 枚举设备。Apple Watch 通过已信任 iPhone 的 Companion Proxy 读取。

先退出正在运行的托盘程序。将 `WDBM_APPLE_PYTHON` 设为该环境 Python 可执行文件的绝对路径，再从同一终端启动程序并重新扫描。手机、平板和手表使用蓝牙设备列表的既有绑定入口。

```powershell
$env:WDBM_APPLE_PYTHON = 'C:\venvs\apple-battery\Scripts\python.exe'
.\WirelessDeviceBatteryMonitor.exe
```

macOS 从终端启动已安装的应用（把 Python 路径替换为你自己的虚拟环境）：

```sh
WDBM_APPLE_PYTHON="$HOME/.venvs/apple-battery/bin/python" \
  /Applications/WirelessDeviceBatteryMonitor.app/Contents/MacOS/WirelessDeviceBatteryMonitor
```

## English

> [!CAUTION]
> **Both steps below are strictly required before submitting (requests without real testing or with false checkboxes will be closed):**
> 1. **Try Compatible mode in this app first**: Enable **Settings → Recognition Mode → Compatible (Experimental)**; if the device is still missing, also enable **Probe unknown devices (Experimental)** and rescan.
> 2. **Verify an official client / web driver / another tool shows the accurate battery level**: If you cannot view an **accurate battery percentage** anywhere yourself, there is no reference source to analyze or verify against — **do NOT submit a request**.

Use the [English device support form](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/issues/new?template=device-support.en.yml) for new device requests or identification, battery, charging, and connection problems. Chinese and Russian forms are linked in the language table above; all three use the same fields, required inputs, and collection command.

Include the **Compatible mode test result (required)**, exact brand/model and variant, an **official driver download or official web driver URL**, the connection mode, receiver model and paired devices, app/Windows/firmware/driver versions, reproduction steps, and the **accurate battery/charging readings personally observed in the official client/method** (ideally with screenshots). Mark unknown versions and untested cases explicitly.

Run Option A (USB / 2.4 GHz automatic plug-in diff) or Option B (Bluetooth) above in Windows PowerShell. Both commands only read current Windows PnP nodes without requiring a known VID/PID or sending device protocol commands, keep devices with Windows errors, and expand `HardwareID` / `CompatibleID` arrays completely.

For USB / 2.4 GHz devices, Option A records the current device list while unplugged and prints only the newly added USB and HID interfaces (including all `MI_XX` and `COLXX` entries) after you plug the target receiver/cable back in. Turning off the peripheral alone usually leaves its receiver present. Bluetooth pairing nodes can remain after disconnection; also report the connection and battery status shown by Windows.

Paste text output into the form. If the command fails or returns nothing, include the error and the hardware IDs from Device Manager. Serial numbers or Bluetooth addresses in the final instance-path segment may be redacted; preserve VID/PID/REV/MI/COL/UP/U fields and interface relationships.

For second-line troubleshooting on an already identified `VID:PID` (when `HIDP_CAPS`, product strings, or raw TX/RX frames are needed after exiting the tray app and official utility), the app binary provides a redacted read-only diagnostic CLI:
`.\WirelessDeviceBatteryMonitor.exe --diag <vid>:<pid> [--probe] [--compat] [--listen <ms>] [--out <file>]` (pipe to `| Out-Host` or `| Set-Clipboard`, or pass `--out`). It never outputs serial numbers or local paths, `--probe` only runs audited read-only routes, and `--listen` is capped at 5000 ms and restricted to vendor-defined collections (`UsagePage >= 0xFF00`).

Compatibility can vary by firmware, receiver, and connection mode. Vendor utilities or web drivers may compete for an interface. Receivers can remain present while peripherals sleep or power off, and some devices report only coarse battery steps or no charging state. Record behavior with the official utility running/exited, during sleep/wake, while connecting/disconnecting a charging cable, and after changing modes; mark untested cases.

These identifiers do **not** include a complete HID report descriptor or battery protocol. Driver analysis and device-owner validation may still be needed before support can be confirmed.

## Русский

> [!CAUTION]
> **Перед отправкой заявки обязательно выполните оба шага (заявки без проверки или с фиктивными галочками будут закрыты):**
> 1. **Сначала проверьте «Совместимый режим» в программе**: включите **Настройки → Режим распознавания → Совместимый режим (экспериментальный)**; если устройство не найдено, также включите **Поиск неизвестных устройств (эксп.)** и повторите сканирование.
> 2. **Лично убедитесь, что официальный клиент / веб-драйвер / другая программа показывает точный заряд**: если вы сами ни в одной программе не видите **точный процент заряда**, источника для анализа и проверки нет — **НЕ подавайте заявку**.

Для запроса поддержки нового устройства или сообщения о проблемах с определением, зарядом батареи, зарядкой и подключением используйте [русскую форму](https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/issues/new?template=device-support.ru.yml). Китайская и английская формы указаны в таблице языков выше. Во всех трёх формах одинаковые поля, обязательные сведения и команда сбора данных.

Укажите **результат проверки совместимого режима (обязательно)**, производителя, полную модель и её версию, **официальную ссылку на скачивание драйвера или официальный веб-драйвер**, способ подключения, модель приёмника и сопряжённые устройства, версии приложения/Windows/прошивки/драйвера, шаги воспроизведения и **лично проверенные точные показания заряда/зарядки в официальном клиенте** (желательно со скриншотами). Неизвестные версии и непроверенные случаи отмечайте явно.

Выполните в Windows PowerShell вариант A (USB / 2,4 ГГц с автоматической разницей при подключении) или вариант B (Bluetooth) выше. Обе команды читают только присутствующие узлы PnP в Windows без знания VID/PID и без отправки команд протокола, сохраняют устройства с ошибками Windows и полностью разворачивают массивы `HardwareID` / `CompatibleID`.

Для USB / 2,4 ГГц вариант A запоминает список при отключённом приёмнике/кабеле и после подключения выводит только добавленные интерфейсы USB и HID (включая все `MI_XX` и `COLXX`). Выключение самого беспроводного устройства обычно не удаляет запись приёмника. Узлы сопряжения Bluetooth могут сохраняться после отключения; дополнительно укажите состояние подключения и заряд, показанные Windows.

Вставьте текст вывода в форму. При ошибке или пустом выводе сообщите об этом, приложите текст ошибки и ИД оборудования из диспетчера устройств. В последнем сегменте пути экземпляра можно скрыть серийный номер или Bluetooth-адрес, сохранив поля VID/PID/REV/MI/COL/UP/U и связь между интерфейсами.

Для углублённой диагностики уже известного `VID:PID` (когда нужны `HIDP_CAPS`, строки продукта или сырые кадры TX/RX после выхода из программы и официальной утилиты) используйте встроенный режим без личных данных:
`.\WirelessDeviceBatteryMonitor.exe --diag <vid>:<pid> [--probe] [--compat] [--listen <ms>] [--out <file>]` (с `| Out-Host`, `| Set-Clipboard` или `--out`). Серийные номера и локальные пути не выводятся, `--probe` запускает только проверенные маршруты чтения, а `--listen` ограничен 5000 мс и только vendor-коллекциями (`UsagePage >= 0xFF00`).

Совместимость зависит от прошивки, приёмника и способа подключения. Утилита производителя или веб-драйвер могут занимать интерфейс связи. Приёмник может оставаться подключённым, когда устройство спит или выключено; некоторые устройства передают заряд крупными шагами либо не сообщают статус зарядки. Опишите поведение при работающей/закрытой официальной утилите, после сна и пробуждения, при подключении/отключении зарядного кабеля и смене способа подключения. Непроверенные случаи отметьте явно.

Эти идентификаторы **не содержат полный дескриптор отчётов HID или протокол чтения заряда**. Для подтверждения поддержки могут потребоваться анализ драйвера и проверка владельцем устройства.
