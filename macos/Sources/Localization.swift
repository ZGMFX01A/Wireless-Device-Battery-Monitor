import Foundation

extension Preferences {
    func localizedName(_ device: DeviceSample, componentFirst: Bool = false) -> String {
        guard let component = device.bluetoothBatteryComponent else { return Labels.text(name(device), language) }
        let parentAlias = decorations[component.parentID]?.name
        let parent = Labels.text(parentAlias.flatMap { $0.isEmpty ? nil : $0 } ?? device.name, language)
        let key: String
        switch component.description {
        case 0x0107: key = "mac.ble.battery_backup"
        case 0x0108: key = "mac.ble.battery_aux"
        case 0x010D: key = "mac.ble.battery_left"
        case 0x010E: key = "mac.ble.battery_right"
        case 0x010F: key = "mac.ble.battery_internal"
        case 0x0110: key = "mac.ble.battery_external"
        default: key = component.description == nil ? "mac.ble.battery_unassigned" : "mac.ble.battery_component"
        }
        let displayID: String
        if let description = component.description {
            displayID = description <= 255 ? String(description, radix: 10) : String(format: "0x%04X", description)
        } else {
            displayID = String(component.ordinal, radix: 10)
        }
        let label = Labels.text(key, language).replacingOccurrences(of: "{id}", with: displayID)
        if componentFirst {
            let compact = component.description == nil ? Labels.text("mac.ble.battery_component", language)
                .replacingOccurrences(of: "{id}", with: displayID) : label
            return compact + " · " + parent
        }
        return parent + " · " + label
    }
}

enum Labels {
    private static let upstream: [String: [String]] = {
        guard let url = Bundle.main.url(forResource: "UpstreamStrings", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let values = try? JSONDecoder().decode([String: [String]].self, from: data) else { return [:] }
        return values
    }()

    private static let platform: [String: [String]] = [
        "protocol.controllerEmulationNoBattery": ["手柄此模拟模式未发布有效电量", "Controller battery unavailable in this emulation mode", "Заряд геймпада недоступен в этом режиме эмуляции"],
        "protocol.inzoneCase": ["Sony INZONE Buds 充电盒", "Sony INZONE Buds Charging Case", "Футляр Sony INZONE Buds"],
        "protocol.relayedCase": ["耳机转报的盒电量，充电状态未知", "Case level relayed by the earbuds, charging status unknown", "Заряд футляра передают наушники, состояние зарядки неизвестно"],
        "protocol.usbPower": ["设备报告使用 USB 供电", "Device reports USB power", "Питание устройства от USB"],
        "protocol.receiverUnlinked": ["接收器未连接外设", "No peripheral linked to the receiver", "Устройство не связано с приёмником"],
        "protocol.standardHIDBattery": ["标准 HID 元素报告电量", "Battery level from a standard HID element", "Заряд из стандартного элемента HID"],
        "protocol.standardHIDBatteryChargeUnknown": ["标准 HID 元素报告电量 · 充电状态未知", "Standard HID battery level · charging status unknown", "Заряд из элемента HID · состояние зарядки неизвестно"],
        "protocol.standardHIDBatteryAmbiguous": ["多个 HID 电量来源无法确定整机读数", "Multiple HID battery sources do not identify the whole-device level", "Несколько источников HID не определяют заряд всего устройства"],
        "protocol.standardHIDBatteryRestricted": ["系统当前限制读取此 HID 电量元素", "macOS currently restricts access to this HID battery element", "macOS ограничивает доступ к элементу HID для заряда"],
        "protocol.standardHIDBatteryUnavailable": ["此 HID 元素暂无有效电量", "No valid battery reading from this HID element", "Нет действительных показаний заряда из элемента HID"],
        "protocol.bluetoothHIDIdentityConflict": ["蓝牙 HID 设备归属冲突，电量未知", "Conflicting Bluetooth HID identities · battery unknown", "Конфликт идентификаторов Bluetooth HID · заряд неизвестен"],
        "protocol.atkN9Unverified": ["该 ATK N9 连接尚无已验证的只读电量回包", "No verified read-only battery report for this ATK N9 connection", "Нет подтверждённого отчёта о заряде для этого подключения ATK N9"],
        "protocol.turtleBeachCoAPClient": ["读取电量需要开启设备端 CoAP 客户端", "Reading battery requires the device CoAP client to be enabled", "Для чтения заряда требуется включить клиент CoAP устройства"],
        "protocol.turtleBeachUnverified": ["该连接尚无已验证的只读电量回包", "No verified read-only battery report for this connection", "Нет подтверждённого отчёта о заряде в этом режиме"],
        "protocol.estimatedVoltage": ["按电池电压估算", "Estimated from battery voltage", "Оценка по напряжению аккумулятора"],
        "protocol.batteryVoltage": ["设备报告电池电压 · 百分比未知", "Reported battery voltage · percentage unknown", "Напряжение аккумулятора · процент неизвестен"],
        "protocol.batteryVoltageChargeUnknown": ["设备报告电池电压 · 百分比与充电状态未知", "Reported battery voltage · percentage and charging state unknown", "Напряжение аккумулятора · процент и состояние зарядки неизвестны"],
        "protocol.hyperxCloudCoreWiredUnverified": ["此 USB-C 连接的电量协议尚未确认", "Battery protocol for this USB-C connection is unconfirmed", "Протокол заряда для этого подключения USB-C не подтверждён"],
        "protocol.g435Bridge": ["读取电量需要切换接收器维护模式", "Battery reading requires the receiver's maintenance mode", "Для чтения заряда нужен сервисный режим приёмника"],
        "protocol.g435LocalRoute": ["接收器未将电量查询转发到耳机", "Receiver is not routing battery queries to the headset", "Приёмник не перенаправляет запрос заряда гарнитуре"],
        "protocol.ardorNoFrame": ["尚未收到可确认的外设电量报告", "No confirmed peripheral battery report received", "Не получен подтверждённый отчёт о заряде"],
        "protocol.quantized": ["设备按档位报告电量", "Device reports a quantized level", "Устройство сообщает дискретный уровень"],
        "protocol.rogPairs": ["ROG Omni 配对清单格式无效", "Invalid ROG Omni paired-device list", "Неверный список устройств ROG Omni"],
        "protocol.rogDevices": ["ROG Omni 清单中没有受支持的外设", "No supported peripheral in the ROG Omni list", "В списке ROG Omni нет поддерживаемых устройств"],
        "protocol.rogUnavailable": ["ROG 外设可能处于休眠、离线或未支持此查询", "ROG peripheral may be asleep, disconnected, or unsupported", "Устройство ROG спит, отключено или не поддерживается"],
        "protocol.gamepadNoFullReport": ["手柄未发送含电量的完整 HID 输入报告", "Controller did not emit a full HID input report with battery status", "Геймпад не передал полный входной отчёт HID с зарядом"],
        "protocol.gamepadInputUnavailable": ["手柄 HID 输入接口不可用", "Controller HID input interface unavailable", "Входной интерфейс HID геймпада недоступен"],
        "protocol.serialEndpoint": ["找不到此接收器唯一的 macOS USB CDC 串口", "No unique macOS USB CDC port for this receiver", "Не найден однозначный USB CDC-порт macOS для приёмника"],
        "protocol.serialBusy": ["该串口正被其他应用占用", "Another app is using this serial port", "Этот последовательный порт занят другим приложением"],
        "mac.connection.link": ["合并连接", "Link Connection", "Объединить подключения"],
        "mac.connection.unlink": ["拆分连接", "Unlink", "Разъединить"],
        "mac.connection.same_device": ["这两个连接属于同一台外设？", "Do these connections belong to the same device?", "Эти подключения относятся к одному устройству?"],
        "mac.recognition.unknown": ["发现未知 USB 外设（被动）", "Discover unknown USB devices (passive)", "Обнаружение неизвестных USB-устройств (пассивное)"],
        "mac.recognition.active_probe": ["主动探测已验证的同源设备", "Actively Probe Verified Device Families", "Активный опрос проверенных семейств"],
        "mac.recognition.enable_probe": ["启用只读探测", "Enable Read-Only Probing", "Включить опрос только для чтения"],
        "mac.recognition.probe_explainer": ["兼容模式将向明确匹配的 AULA HFD 接收器读取一次电量。查询可能使设备短暂唤醒。", "Compatible mode sends a battery query to an exactly matched AULA HFD receiver. A query may briefly wake it.", "Режим совместимости запрашивает заряд у точно опознанного приёмника AULA HFD. Запрос может кратко пробудить устройство."],
        "mac.recognition.explainer": ["兼容模式显示更多系统已识别的外设。未知设备仅以系统提供的信息列出。", "Compatible mode lists more peripherals reported by macOS. Unknown devices use system-provided information only.", "Режим совместимости показывает больше устройств из macOS. Для неизвестных устройств используются только системные данные."],
        "mac.recognition.passive": ["macOS 已发现外设，暂无支持的电量路径", "Peripheral found by macOS; battery route unavailable", "macOS обнаружила устройство, данные о заряде недоступны"],
        "protocol.reported": ["设备报告电量", "Device-reported battery level", "Уровень заряда от устройства"],
        "protocol.charging": ["设备报告正在充电", "Device reports charging", "Устройство заряжается"],
        "protocol.charged": ["设备报告已充满", "Device reports fully charged", "Устройство полностью заряжено"],
        "protocol.chargeUnknown": ["充电状态未知", "Charging status unknown", "Состояние зарядки неизвестно"],
        "protocol.noReading": ["设备未报告有效电量", "Device did not report a valid level", "Устройство не сообщило допустимый уровень заряда"],
        "protocol.eightBitDoNoVerifiedBattery": ["该 USB 连接的电量协议尚未确认", "Battery protocol for this USB connection is unconfirmed", "Протокол заряда для этого USB-подключения не подтверждён"],
        "protocol.eightBitDoR8NoBattery": ["该 USB 连接未提供电量百分比", "This USB connection does not expose a battery percentage", "Это USB-подключение не сообщает процент заряда"],
        "protocol.endpoint": ["未找到唯一匹配的 USB 电量接口", "No unique matching USB battery interface", "Подходящий интерфейс USB не найден однозначно"],
        "protocol.access": ["USB 电量接口当前不可访问", "USB battery interface unavailable", "Интерфейс USB недоступен"],
        "protocol.invalidReport": ["USB 电量报文格式无效", "Invalid USB battery report", "Неверный отчёт о заряде USB"],
        "protocol.timeout": ["设备未在时限内返回可用电量", "Device returned no usable level before timeout", "Устройство не ответило вовремя"],
        "protocol.io": ["USB 电量通信失败", "USB battery communication failed", "Ошибка обмена данными о заряде USB"],
        "mac.no_reading": ["暂无读数", "No reading", "Нет показаний"],
        "mac.scanning": ["正在读取设备…", "Reading devices…", "Чтение устройств…"],
        "mac.refresh.partial": ["已刷新部分电量，部分设备读取失败。", "Some batteries refreshed. Other devices could not be read.", "Данные обновлены для части устройств."],
        "mac.refresh.no_targets": ["暂无可刷新的已知设备，可先重新扫描。", "No known devices to refresh. Rescan to find devices.", "Нет известных устройств. Запустите поиск."],
        "mac.refresh.limited": ["部分电量受读取间隔限制，保留最近读数。", "Some batteries are between polls. The latest readings are still shown.", "Для части устройств ещё действует интервал опроса."],
        "mac.refresh.settings_changed": ["识别设置或设备绑定已变更，请重试。", "Recognition settings or device bindings changed. Try again.", "Параметры распознавания или привязки изменились. Повторите попытку."],
        "mac.scan.failed": ["未能完成设备扫描，请重试。", "Device scan did not complete. Try again.", "Не удалось завершить поиск устройств."],
        "mac.discovery.demo": ["演示数据", "Demo Data", "Демонстрационные данные"],
        "mac.keyboard.bound": ["绑定键盘 · {name}", "Bound keyboard · {name}", "Привязанная клавиатура · {name}"],
        "mac.keyboard.unbind": ["解除绑定", "Unbind", "Отвязать"],
        "mac.binding.remove": ["解除「{name}」在应用内的绑定，并清除它的显示偏好。", "Remove the app binding for {name} and clear its display preferences.", "Отвязать {name} в приложении и удалить настройки отображения."],
        "mac.connected": ["已连接", "Connected", "Подключено"],
        "mac.tray.hidden": ["已连接设备，菜单栏显示已隐藏", "Connected devices are hidden from the menu bar", "Подключённые устройства скрыты в строке меню"],
        "mac.no_candidates": ["暂无可添加的已连接设备", "No connected devices to add", "Нет подключённых устройств для добавления"],
        "mac.track": ["关注设备", "Remember Device", "Запомнить устройство"],
        "mac.hide": ["从菜单栏隐藏", "Hide from Menu Bar", "Скрыть из строки меню"],
        "mac.show": ["在菜单栏显示", "Show in Menu Bar", "Показать в строке меню"],
        "mac.clear_pins": ["清除菜单栏固定设备", "Clear Pinned Devices", "Снять закрепление со всех устройств"],
        "mac.restore_pins": ["恢复菜单栏设备显示", "Restore Devices in Menu Bar", "Вернуть устройства в строку меню"],
        "mac.layout": ["菜单栏排列", "Menu Bar Layout", "Размещение в строке меню"],
        "mac.backdrop": ["菜单栏半透明底框", "Menu Bar Backdrop", "Фон строки меню"],
        "mac.language.auto": ["跟随系统", "System", "Системный"],
        "mac.autostart": ["登录时打开", "Open at Login", "Открывать при входе"],
        "mac.approval": ["请在系统设置中完成批准", "Approve in System Settings", "Подтвердите в Системных настройках"],
        "mac.login_settings": ["打开登录项设置", "Open Login Items Settings", "Открыть настройки объектов входа"],
        "mac.notification_permission": ["授权低电量通知", "Allow Battery Notifications", "Разрешить уведомления о заряде"],
        "mac.notifications.denied": ["系统未授权通知", "Notifications are not authorized", "Уведомления не разрешены"],
        "mac.notifications.settings": ["打开通知设置", "Open Notification Settings", "Открыть настройки уведомлений"],
        "mac.notifications.ready": ["通知权限已启用", "Notifications are enabled", "Уведомления включены"],
        "mac.bluetooth.system": ["蓝牙 · 系统连接", "Bluetooth · System Connection", "Bluetooth · системное подключение"],
        "mac.controller.system": ["macOS 游戏控制器", "macOS Game Controller", "Игровой контроллер macOS"],
        "mac.bluetooth.systemLevel": ["macOS 系统信息报告的电量，充电状态未知", "Battery level from System Information, charging status unknown", "Заряд из сведений о системе, состояние зарядки неизвестно"],
        "mac.ble.enable": ["允许蓝牙电量读取", "Allow Bluetooth Battery Reads", "Разрешить чтение заряда Bluetooth"],
        "mac.ble.no_level": ["标准蓝牙电量暂不可读", "Standard Bluetooth battery level unavailable", "Уровень заряда Bluetooth недоступен"],
        "mac.ble.level": ["Bluetooth Battery Service 报告百分比", "Percentage reported by Bluetooth Battery Service", "Процент от службы Battery Service"],
        "mac.ble.no_whole_level": ["此设备报告多个电池，整机电量未知", "Multiple batteries reported · whole-device level unknown", "Несколько батарей · общий заряд неизвестен"],
        "mac.ble.main_level": ["Battery Service 主电池", "Battery Service main battery", "Основная батарея службы Battery Service"],
        "mac.ble.battery_absent": ["设备报告此电池不在位", "Device reports this battery is absent", "Устройство сообщает, что батарея отсутствует"],
        "mac.ble.battery_left": ["左侧电池", "Left battery", "Левая батарея"],
        "mac.ble.battery_right": ["右侧电池", "Right battery", "Правая батарея"],
        "mac.ble.battery_internal": ["内部电池", "Internal battery", "Внутренняя батарея"],
        "mac.ble.battery_external": ["外部电池", "External battery", "Внешняя батарея"],
        "mac.ble.battery_backup": ["备用电池", "Backup battery", "Резервная батарея"],
        "mac.ble.battery_aux": ["辅助电池", "Auxiliary battery", "Вспомогательная батарея"],
        "mac.ble.battery_component": ["电池 {id}", "Battery {id}", "Батарея {id}"],
        "mac.ble.battery_unassigned": ["电池 {id} · 部件未知", "Battery {id} · component unknown", "Батарея {id} · компонент неизвестен"],
        "mac.update.mirrors": ["备用更新源", "Update Mirrors", "Зеркала обновлений"],
        "mac.update.default_mirror": ["使用默认源", "Use Default Mirror", "Вернуть зеркало по умолчанию"],
        "mac.update.invalid_mirrors": ["最多三个 HTTPS 地址，每行一个，无账户、参数或片段。", "Enter up to three HTTPS prefixes, one per line, without credentials, queries, or fragments.", "Введите до трёх HTTPS-адресов по одному в строке, без учётных данных, параметров и фрагментов."],
        "mac.update.idle": ["检查上游发布信息", "Check upstream releases", "Проверка выпусков проекта"],
        "mac.update.checking": ["正在检查发布…", "Checking releases…", "Проверка выпусков…"],
        "mac.update.windows": ["上游当前发布面向 Windows，暂无 macOS 安装包。", "The current upstream release is for Windows. No macOS package is available.", "Текущий выпуск предназначен для Windows. Пакет macOS отсутствует."],
        "mac.update.no_key": ["本机未配置可信的 macOS 更新公钥", "No trusted macOS update key is configured", "Доверенный ключ обновлений macOS не настроен"],
        "mac.update.invalid": ["macOS 发布元数据未通过签名或格式校验", "The macOS release metadata failed validation", "Метаданные релиза macOS не прошли проверку"],
        "mac.update.current": ["已是最新版本", "Up to date", "Установлена последняя версия"],
        "mac.update.available": ["已验证 macOS 发布 {version} 的签名元数据", "Verified macOS release metadata for {version}", "Проверены метаданные macOS {version}"],
        "mac.update.download": ["下载更新", "Download Update", "Загрузить обновление"],
        "mac.update.installed_notes": ["查看已安装版本说明", "Read Installed Release Notes", "Описание установленной версии"],
        "mac.update.ready": ["{version} 已验证，可以安装", "{version} is verified and ready to install", "Версия {version} проверена и готова к установке"],
        "mac.update.automatic_paused": ["此更新已尝试安装，可以检查后手动重试", "This update was already attempted. Check again to retry manually.", "Установка уже предпринималась. Проверьте обновление, чтобы повторить вручную."],
        "mac.update.failed": ["无法读取上游发布，请稍后重试。", "Could not read upstream releases. Try again later.", "Не удалось прочитать выпуски проекта. Повторите позже."],
        "mac.update.preparing": ["正在下载和验证更新包…", "Downloading and verifying the update…", "Загрузка и проверка обновления…"],
        "mac.update.install_failed": ["安装未完成。请检查签名和应用目录的写入权限后重试。", "Installation did not complete. Check the signature and write access to the app directory.", "Установка не завершена. Проверьте подпись и доступ на запись."],
        "mac.update.install": ["安装并重启", "Install and Relaunch", "Установить и перезапустить"],
        "mac.update.no_team": ["本机未配置可信的 macOS 签名团队", "No trusted macOS signing team is configured", "Доверенная команда подписи macOS не настроена"],
        "mac.project": ["查看上游发布", "View Upstream Releases", "Выпуски проекта"],
        "罗技 USB 接收器": ["罗技 USB 接收器", "Logitech USB Receiver", "USB-приёмник Logitech"],
        "罗技 LIGHTSPEED 接收器": ["罗技 LIGHTSPEED 接收器", "Logitech LIGHTSPEED Receiver", "Приёмник Logitech LIGHTSPEED"],
        "罗技 LIGHTSPEED 外设": ["罗技 LIGHTSPEED 外设", "Logitech LIGHTSPEED Device", "Устройство Logitech LIGHTSPEED"],
        "已连接的 HID 外设": ["已连接的 HID 外设", "Connected HID Device", "Подключённое HID-устройство"],
        "当前 USB 模式未发布电量": ["当前 USB 模式未发布电量", "Battery level is unavailable in this USB mode", "Заряд недоступен в этом режиме USB"],
        "接收器的电量协议未确认": ["接收器的电量协议未确认", "Receiver battery protocol unconfirmed", "Протокол заряда приёмника не подтверждён"],
        "蓝牙 HID": ["蓝牙 HID", "Bluetooth HID", "Bluetooth HID"],
        "macOS 未发布该设备电量": ["macOS 未发布该设备电量", "macOS does not expose this device’s battery level", "macOS не предоставляет заряд устройства"],
        "macOS 报告的电量不一致": ["macOS 报告的电量不一致", "macOS reported conflicting battery levels", "macOS сообщила разные уровни заряда"],
        "macOS 报告电量": ["macOS 报告电量", "Battery level reported by macOS", "Уровень заряда от macOS"],
        "HID++ 0x1000 · 设备按档位报告电量": ["HID++ 0x1000 · 设备按档位报告电量", "HID++ 0x1000 · Device reports a quantized level", "HID++ 0x1000 · Устройство сообщает дискретный уровень"],
        "HID++ 0x1000 · 设备报告电量": ["HID++ 0x1000 · 设备报告电量", "HID++ 0x1000 · Device-reported level", "HID++ 0x1000 · Уровень от устройства"],
        "HID++ 0x1004 · 设备报告电量": ["HID++ 0x1004 · 设备报告电量", "HID++ 0x1004 · Device-reported level", "HID++ 0x1004 · Уровень от устройства"],
        "HID++ 0x1000 · 电量精度未确认": ["HID++ 0x1000 · 电量精度未确认", "HID++ 0x1000 · Battery precision unconfirmed", "HID++ 0x1000 · Точность заряда не подтверждена"]
    ]

    static func text(_ key: String, _ language: Language) -> String {
        let languageCode = language == .auto
            ? Locale.preferredLanguages.first?.split(separator: "-").first.map(String.init) ?? "en"
            : language.rawValue
        let index = languageCode == "zh" ? 0 : languageCode == "ru" ? 2 : 1
        return (platform[key] ?? upstream[key])?[index] ?? key
    }
}
