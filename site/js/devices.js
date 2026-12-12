// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.
// Curated groups, not a complete hardware inventory. Evidence locations are recorded in site/README.md.
const DEVICES = [
  {brand:'Logitech', categories:['mouse'], models:'G PRO X SUPERLIGHT · G502 X · G903', protocol:'HID++ 1.0 / 2.0 · LIGHTSPEED / Unifying / Bolt', aliases:'罗技'},
  {brand:'Razer', categories:['mouse'], models:'Viper V2 Pro / V3 Pro · DeathAdder V3 Pro · Basilisk V3 Pro', protocol:'Razer HID · HyperSpeed / HyperPolling', aliases:'雷蛇'},
  {brand:'ASUS ROG', categories:['mouse','keyboard'], models:'ROG wireless mice & keyboards · OMNI receiver', localized:['ROG 无线键鼠 · OMNI 接收器','ROG wireless mice & keyboards · OMNI receiver','Беспроводные мыши и клавиатуры ROG · OMNI'], protocol:'ROG HID · OMNI', aliases:'华硕'},
  {brand:'Logitech G435', categories:['headset'], models:'G435 · 046D:0ADF / 0ACB', protocol:'USB receiver · HID / Realtek bridge', aliases:'罗技'},
  {brand:'Razer BlackShark', categories:['headset'], models:'V2 Pro (2020 / 2023) · V2 HyperSpeed · V3 / V3 Pro / V3 X', protocol:'USB receiver · Razer audio HID', aliases:'雷蛇 黑鲨'},
  {brand:'HyperX', categories:['headset','mouse'], models:'Cloud II / III / Alpha · Flight / Flight S · Stinger Core · Pulsefire Haste / Haste 2 / Dart', protocol:'Selected USB receiver / HID routes', aliases:'极度未知 金士顿'},
  {brand:'MCHOSE', categories:['mouse','keyboard','headset'], models:'A5 V3 Pro / Ultra · A7 V3 · K7 V2 Pro · G87 V3', protocol:'QHW / GLW / BY / RY / MC · M HUB', aliases:'迈从'},
  {brand:'AULA', categories:['keyboard','mouse'], models:'F87 Pro V2 · F108 Pro V2 · F75 V2', protocol:'HFD / SparkLink / HX / JM / RLW / Bytech', aliases:'狼蛛'},
  {brand:'KYSONA / RY', categories:['mouse','keyboard','bluetooth'], models:'KYSONA Uranus Pro · RY registered devices', localized:['KYSONA Uranus Pro · 已登记的 RY 设备','KYSONA Uranus Pro · registered RY devices','KYSONA Uranus Pro · зарегистрированные устройства RY'], protocol:'F7 Feature · 2.4 GHz / private BLE', aliases:'垦创 荣源'},
  {brand:'Weikav / NUT75', categories:['keyboard'], models:'NUT75', protocol:'Registered keyboard control interfaces', aliases:'维咖'},
  {brand:'ARDOR GAMING', categories:['mouse'], models:'Fury · 1D57:FA60', protocol:'Read-only HID input reports', aliases:'Ardor Fury'},
  {brand:'8BitDo', categories:['gamepad','keyboard'], models:'Ultimate 2 / 2C / 2.4G · Pro 2 / Pro 3 · Retro 87', protocol:'Vendor / D-Input · P2 / P3', aliases:'八位堂'},
  {brand:'Bloody', categories:['mouse'], models:'R90 Plus · 09DA:734B', protocol:'2.4 GHz · Bloody WorkShop 8', aliases:'血手幽灵 R90Plus', note:'dv.bloody'},
  {brand:'VGN', categories:['mouse'], models:'Dragonfly F2 Pro Max · Flying Saucer 8K', protocol:'2.4 GHz / USB · 3554:FB3E / FB3D', aliases:'蜻蜓 飞碟 F2ProMax'},
  {brand:'Rapoo', categories:['mouse'], models:'MT760 · 24AE:1870', protocol:'2.4 GHz · Windows / macOS', aliases:'雷柏 MT 760', note:'dv.rapoo'},
  {brand:'LAMZU Atlantis', categories:['mouse'], models:'Atlantis · 1K / 4K / USB', protocol:'CompX · 3554:F50D / F510 / F50F', aliases:'兰族', pending:true},
  {brand:'LAMZU', categories:['mouse'], models:'Maya / Maya X · THORN · Atlantis Mini · TACHI', protocol:'Aurora HID · selected USB / receiver routes', aliases:'兰族'},
  {brand:'Scyrox', categories:['mouse'], models:'V8 / V6 · V8S / V6S / V12', protocol:'CompX 0x08 · HID64 0x2E', aliases:'小旋风'},
  {brand:'SteelSeries', categories:['mouse','headset'], models:'Aerox 3 / 5 / 9 · Prime Wireless · Rival 3 / 650 · Arctis / Nova', protocol:'SteelSeries HID · selected receiver routes', aliases:'赛睿'},
  {brand:'Corsair', categories:['mouse','headset'], models:'Sabre V2 Pro Ultralight · Void / HS70 / HS80', protocol:'CompX · Bragi / Slipstream · Void HID', aliases:'美商海盗船'},
  {brand:'Keychron / NuPhy', categories:['mouse','keyboard'], models:'Nape Pro · Ultra-Link 8K · Keychron Link · NuPhy WH80', protocol:'Keychron HID / KC_GET_BATTERY · VIA / PMO', aliases:'渴创 努菲'},
  {brand:'ATK / VGN', categories:['headset','keyboard'], models:'ATK N9 Pro / Ultra · N9 V2 Pro / Ultimate · VGN N75 PRO', protocol:'ATK Hub · N9Serial / Bolutek / EVision', aliases:'艾图珂 蜻蜓'},
  {brand:'Turtle Beach', categories:['headset'], models:'Stealth 700P / 700X Gen 3 · Stealth 700 Gen 3 PC', protocol:'USB transmitter · Airoha RACE / CoAP', aliases:'乌龟海岸'},
  {brand:'HECATE', categories:['headset'], models:'G5 Max · 35BB:A00B / A211', protocol:'2.4 GHz / USB · HID D0 / E0', aliases:'漫步者 雷霆'},
  {brand:'Sony PlayStation', categories:['gamepad','bluetooth'], models:'DualShock 4 · DualSense · DualSense Edge', protocol:'USB / Bluetooth · PlayStation HID', aliases:'索尼 PS4 PS5'},
  {brand:'Nintendo / GameSir / Flydigi', categories:['gamepad'], models:'Switch Pro · GameSir Nova / Cyclone 2 · Flydigi Vader 5 Pro / Apex 5', protocol:'Switch / GameSir / Flydigi HID', aliases:'任天堂 小鸡 飞智'},
  {brand:'JBL', categories:['headset'], models:'Quantum 520 / 650 / 950 Wireless', protocol:'Selected USB receiver / audio HID routes', aliases:'杰宝'},
  {brand:'Windows Bluetooth', categories:['bluetooth','mouse','keyboard','headset'], models:'BLE Battery Service · classic HFP', protocol:'GATT 0x180F / 0x2A19 · Windows HFP', note:'dv.btNote', aliases:'蓝牙 标准 BLE'},
  {brand:'XInput', categories:['gamepad','headset'], models:'Wireless XInput controllers & headsets', localized:['无线 XInput 手柄与耳机','Wireless XInput controllers & headsets','Беспроводные геймпады и гарнитуры XInput'], protocol:'Windows XInput · coarse battery levels', note:'dv.xinputNote', aliases:'Xbox 手柄'},
  {brand:'Sony INZONE Buds', categories:['headset'], models:'YY2980 · earbuds + separate case · 054C:0EC2', protocol:'2.4 GHz receiver · HID 0x02', pending:true, aliases:'索尼 耳机 充电盒'},
  {brand:'AJAZZ', categories:['mouse','keyboard'], models:'AJ159 NL · AK820 / AK820Pro · Driver (J)', protocol:'NearLink / SONiX DriveAll / CompX', pending:true, aliases:'黑爵'},
  {brand:'Red Square Kiro', categories:['mouse'], models:'Kiro 1K receiver · 3554:FB5A', protocol:'CompX · Report 0x08', pending:true, aliases:'Kiro'}
];
