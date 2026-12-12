// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.
// Labels from src/ui/strings.rs; order: Chinese, English, Russian.
const APP_STRINGS = {
  // macOS overrides the taskbar layout labels in the native settings.
  "mac.layout.title": ["菜单栏多设备排列", "Menu Bar Layout", "Вид в строке меню"],
  "mac.layout.stacked": ["紧凑双行（图标在上）", "Compact Stacked", "Компактно (сверху)"],
  "mac.layout.inline": ["单行横排（图标在左）", "Single Row", "В строку (слева)"],
  "settings.taskbar_monitor.title": ["任务栏显示器", "Taskbar Monitor", "Монитор панели задач"],
  "settings.taskbar_monitor.disconnected": ["副屏已断开 · 暂用主屏", "Monitor disconnected · using primary", "Монитор отключён · временно на основном"],
  "settings.taskbar_position.title": ["任务栏小组件位置", "Taskbar Widget Position", "Позиция на панели задач"],
  "settings.taskbar_position.tray_left": ["托盘左侧", "Left of tray", "Слева от трея"],
  "settings.taskbar_position.taskbar_left": ["任务栏左侧", "Left of taskbar", "Слева на панели"],
  "tray.style": ["图标样式", "Icon style", "Стиль значка"],
  "settings.tray_priority.bluetooth_first": ["优先蓝牙设备", "Bluetooth First", "Устройство Bluetooth"],
  "action.add_bluetooth": [
    "添加蓝牙设备",
    "Add Bluetooth",
    "Bluetooth"
  ],
  "action.add_keyboard": [
    "添加键盘",
    "Add Keyboard",
    "Клавиатура"
  ],
  "action.close": [
    "收起",
    "Close",
    "Закрыть"
  ],
  "action.scan": [
    "重新扫描",
    "Rescan",
    "Поиск"
  ],
  "app.header_title": [
    "无线设备电量",
    "Device Battery",
    "Заряд устройств"
  ],
  "device.audio": [
    "无线音频设备",
    "Wireless Audio",
    "Беспроводное аудиоустройство"
  ],
  "device.bluetooth": [
    "蓝牙外设",
    "Bluetooth Device",
    "Bluetooth-устройство"
  ],
  "device.charging_short": [
    "充电中",
    "Charging",
    "Заряжается"
  ],
  "device.gamepad": [
    "手柄",
    "Gamepad",
    "Геймпад"
  ],
  "device.keyboard": [
    "无线键盘",
    "Wireless Keyboard",
    "Беспроводная клавиатура"
  ],
  "device.mouse": [
    "2.4G 无线鼠标",
    "Wireless Mouse",
    "Беспроводная мышь"
  ],
  "device.offline": [
    "已离线",
    "Offline",
    "Не в сети"
  ],
  "device.online": [
    "正常",
    "Online",
    "В сети"
  ],
  "device.updated_at": [
    "更新于 {time}",
    "Updated at {time}",
    "Обновлено в {time}"
  ],
  "settings.engine_mode.compatible": [
    "兼容模式（实验性）",
    "Compatible (Experimental)",
    "Совместимый режим (экспериментальный)"
  ],
  "settings.engine_mode.normal": [
    "普通模式",
    "Normal",
    "Обычный режим"
  ],
  "settings.glass.title": [
    "磨砂通透度",
    "Glass Transparency",
    "Прозрачность стекла"
  ],
  "settings.low_battery.title": [
    "低电量提醒",
    "Low Battery Alert",
    "Уведомление о низком заряде"
  ],
  "settings.off": [
    "关闭",
    "Off",
    "Выкл."
  ],
  "settings.taskbar_backdrop.title": [
    "任务栏文字底框",
    "Taskbar Text Backdrop",
    "Подложка текста на панели"
  ],
  "settings.taskbar_layout.inline": [
    "图标在左侧",
    "Icon on left",
    "Значок слева"
  ],
  "settings.taskbar_layout.stacked": [
    "图标在上方（更窄）",
    "Icon above (narrower)",
    "Значок сверху (уже)"
  ],
  "settings.theme.dark": [
    "暗夜",
    "Dark",
    "Тёмное"
  ],
  "settings.theme.light": [
    "浅色",
    "Light",
    "Светлое"
  ],
  "settings.theme.title": [
    "外观风格",
    "Appearance",
    "Оформление"
  ],
  "settings.tray_priority.audio_first": [
    "优先耳机设备",
    "Headset First",
    "Гарнитура"
  ],
  "settings.tray_priority.keyboard_first": [
    "优先键盘",
    "Keyboard First",
    "Клавиатура"
  ],
  "settings.tray_priority.lowest_battery": [
    "低电量优先",
    "Lowest First",
    "Меньший заряд"
  ],
  "settings.tray_priority.mouse_first": [
    "优先鼠标",
    "Mouse First",
    "Мышь"
  ],
  "settings.tray_priority.title": [
    "多设备显示优先级",
    "Tray Display Priority",
    "Приоритет в трее"
  ],
  "settings.tray_style.capsule": [
    "胶囊",
    "Capsule",
    "Капсула"
  ],
  "settings.tray_style.circle": [
    "圆环",
    "Circle",
    "Круг"
  ],
  "settings.tray_style.number": [
    "纯数字",
    "Number",
    "Число"
  ],
  "settings.tray_style.title": [
    "托盘图标样式",
    "Tray Icon Style",
    "Стиль значка в трее"
  ],
  "settings.tray_style.vertical": [
    "竖向",
    "Vertical",
    "Столбик"
  ],
  "settings.unknown_probe.title": [
    "探测未知设备（实验性）",
    "Probe unknown devices (Experimental)",
    "Поиск неизвестных устройств (эксп.)"
  ],
  "tray.menu.refresh_now": [
    "立即刷新",
    "Refresh Now",
    "Обновить сейчас"
  ],
  "tray.quit": [
    "退出",
    "Quit",
    "Выход"
  ],
  "tray.settings": [
    "设置",
    "Settings",
    "Настройки"
  ]
};
