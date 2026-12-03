cask "wireless-device-battery-monitor" do
  version "3.0.0"
  # Replace with the SHA-256 from build-info-macos.json before publishing the tap.
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/releases/download/v#{version}/WirelessDeviceBatteryMonitor-macOS-v#{version}.dmg"
  name "Wireless Device Battery Monitor"
  desc "Monitor battery levels of wireless peripherals"
  homepage "https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor"

  depends_on macos: :ventura

  app "WirelessDeviceBatteryMonitor.app"

  zap trash: [
    "~/Library/Application Support/WirelessDeviceBatteryMonitor",
    "~/Library/Caches/WirelessDeviceBatteryMonitor",
    "~/Library/LaunchAgents/io.github.zgmfx01a.wireless-device-battery-monitor.plist",
  ]
end
