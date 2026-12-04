# SPDX-FileCopyrightText: 2026 ZGMFX01A
# SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
# See LICENSE in the repository root for the full terms.

import asyncio
import json
import sys

from pymobiledevice3.exceptions import PyMobileDevice3Exception
from pymobiledevice3.lockdown import create_using_usbmux
from pymobiledevice3.services.companion import CompanionProxyService
from pymobiledevice3.usbmux import list_devices


async def connect(udid, transport):
    return await create_using_usbmux(
        serial=udid, connection_type=transport, autopair=False
    )


async def watch_value(proxy, udid, key):
    return (await proxy.get_value(udid, key))[key]


async def identify(device, errors):
    async with await connect(device.serial, device.connection_type) as phone:
        if not phone.paired:
            errors.append("This computer has not been trusted by the device")
            return []
        product = await phone.get_value(key="ProductType") or ""
        kind = await phone.get_value(key="DeviceClass")
        if kind not in ("iPhone", "iPad"):
            return []
        parent = {
            "parent": device.serial,
            "transport": device.connection_type,
        }
        name = await phone.get_value(key="DeviceName") or product or kind
        found = [
            {
                **parent,
                "id": device.serial,
                "name": name,
                "product": product,
            }
        ]
        if kind != "iPhone":
            return found
        proxy = CompanionProxyService(phone)
        try:
            watch_ids = await proxy.list()
        except (PyMobileDevice3Exception, OSError) as error:
            # Older or restricted iOS configurations do not expose this service.
            errors.append(f"Companion Proxy: {type(error).__name__}")
            return found
        for udid in watch_ids:
            try:
                product = await watch_value(proxy, udid, "ProductType") or ""
                found.append({**parent, "id": udid, "name": "Apple Watch", "product": product})
            except (PyMobileDevice3Exception, OSError, KeyError) as error:
                errors.append(type(error).__name__)
        return found


async def discover_one(device, errors):
    try:
        return await asyncio.wait_for(identify(device, errors), timeout=4.0)
    except (PyMobileDevice3Exception, OSError, ValueError, asyncio.TimeoutError) as error:
        # SDK exception text may contain the UDID; print only its type.
        errors.append(type(error).__name__)
        return []


async def discover():
    devices = {}
    # One stable endpoint when a trusted device is connected both ways.
    for device in sorted(await list_devices(), key=lambda device: not device.is_usb):
        devices.setdefault(device.serial, device)
    errors = []
    groups = await asyncio.gather(*(discover_one(device, errors) for device in devices.values()))
    found = [endpoint for group in groups for endpoint in group]
    return {"endpoints": found, "errors": errors}


async def read(parent, child, transport):
    async with await connect(parent, transport) as phone:
        if not phone.paired:
            raise ValueError("Host not trusted")
        if parent == child:
            battery = await phone.get_value("com.apple.mobile.battery")
            return {
                "percent": battery["BatteryCurrentCapacity"],
                "charging": battery.get("BatteryIsCharging"),
            }
        proxy = CompanionProxyService(phone)
        percent = await watch_value(proxy, child, "BatteryCurrentCapacity")
        try:
            charging = await watch_value(proxy, child, "BatteryIsCharging")
        except (PyMobileDevice3Exception, OSError, KeyError):
            charging = None
        return {"percent": percent, "charging": charging}


if sys.argv[1:] == ["discover"]:
    print(json.dumps(asyncio.run(discover())))
else:
    print(json.dumps(asyncio.run(read(*sys.argv[1:]))))
