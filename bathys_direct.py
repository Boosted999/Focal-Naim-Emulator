"""Read Bathys device metadata through the Windows BLE stack."""

import argparse
import asyncio
import json
from pathlib import Path
import sys

GAIA_SERVICE = "00001100-d102-11e1-9b23-00025b00a5a5"
GAIA_COMMAND = "00001101-d102-11e1-9b23-00025b00a5a5"
GAIA_RESPONSE = "00001102-d102-11e1-9b23-00025b00a5a5"
GAIA_VENDOR = bytes.fromhex("00 0a")
DEVICE_NAME = "00002a00-0000-1000-8000-00805f9b34fb"
CODECS = {
    0: "None",
    1: "SBC",
    2: "MP3",
    3: "AAC",
    4: "FastStream",
    5: "aptX",
    6: "aptX Low Latency",
    7: "aptX Sprint",
    8: "aptX HD",
    9: "aptX Adaptive",
    10: "HFP",
    255: "Not supported",
}


async def read_gaia_state(client):
    notifications = asyncio.Queue()
    loop = asyncio.get_running_loop()

    def receive(_characteristic, data):
        loop.call_soon_threadsafe(notifications.put_nowait, bytes(data))

    async def query(command, payload_length):
        reply = GAIA_VENDOR + (command | 0x8000).to_bytes(2, "big")
        try:
            async with asyncio.timeout(4):
                await client.write_gatt_char(
                    GAIA_COMMAND, GAIA_VENDOR + command.to_bytes(2, "big"), response=True
                )
                while True:
                    response = await notifications.get()
                    if response.startswith(reply):
                        break
        except TimeoutError as error:
            raise RuntimeError(f"No Bathys response for query 0x{command:04X}.") from error
        if len(response) < 5:
            raise RuntimeError(f"Malformed response for query 0x{command:04X}.")
        if response[4]:
            raise RuntimeError(f"Bathys rejected query 0x{command:04X} (status {response[4]}).")
        payload = response[5:]
        if len(payload) != payload_length:
            raise RuntimeError(f"Unexpected response length for query 0x{command:04X}.")
        return payload

    await client.start_notify(GAIA_RESPONSE, receive)
    version = await query(0x0300, 3)
    if version[0] != 1:
        raise RuntimeError(f"Unsupported Bathys GAIA API version: {'.'.join(map(str, version))}.")
    codec, = await query(0x5002, 1)
    preset, = await query(0x0294, 1)
    enabled, = await query(0x02A0, 1)
    if enabled not in (0, 1):
        raise RuntimeError("Bathys returned an unrecognized EQ switch value.")
    return {
        "gaia_api_version": ".".join(map(str, version)),
        "active_codec": CODECS.get(codec, f"Unknown ({codec})"),
        "eq_enabled": bool(enabled),
        "active_preset_id": preset,
    }


async def inspect_bathys(read_state=False):
    from bleak import BleakClient, BleakScanner

    observations = await BleakScanner.discover(timeout=8, return_adv=True)
    matches = [
        device
        for device, advertisement in observations.values()
        if any(
            (name or "").strip().casefold() in {"focal bathys", "bathys", "le-focal bathys"}
            for name in (device.name, advertisement.local_name)
        )
    ]
    if not matches:
        raise RuntimeError("No Bathys BLE advertisement was found.")
    if len(matches) != 1:
        raise RuntimeError("More than one Bathys was found. Keep only the intended headphone nearby.")

    async with BleakClient(
        matches[0], timeout=12, winrt={"use_cached_services": False}
    ) as client:
        service = client.services.get_service(GAIA_SERVICE)
        if service is None:
            raise RuntimeError("Bathys connected, but the expected GAIA GATT service was not exposed.")

        name_characteristic = client.services.get_characteristic(DEVICE_NAME)
        name = matches[0].name
        name_read = False
        if name_characteristic is not None and "read" in name_characteristic.properties:
            from bleak.exc import BleakError

            try:
                payload = await asyncio.wait_for(client.read_gatt_char(name_characteristic), timeout=4)
                name = payload.decode("utf-8", errors="replace").strip("\x00")
                name_read = True
            except (BleakError, TimeoutError):
                pass

        details = {
            "device_name": name,
            "device_name_read_from_gatt": name_read,
            "gatt_service_count": len(list(client.services)),
            "gaia_service": service.uuid,
            "gaia_characteristics": {
                characteristic.uuid: sorted(characteristic.properties)
                for characteristic in service.characteristics
            },
        }
        if read_state:
            details.update(await read_gaia_state(client))
        return details


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--packages", required=True, type=Path)
    parser.add_argument("--read-state", action="store_true", help="Read the active codec and EQ state.")
    args = parser.parse_args()

    if sys.platform != "win32" or not args.packages.is_dir():
        print("The project-local Windows BLE runtime is missing.", file=sys.stderr)
        return 1

    sys.path.insert(0, str(args.packages.resolve()))
    try:
        details = asyncio.run(asyncio.wait_for(inspect_bathys(args.read_state), timeout=40))
    except (RuntimeError, TimeoutError, OSError) as error:
        print(f"Bathys probe failed: {str(error) or type(error).__name__}", file=sys.stderr)
        return 1
    print(json.dumps(details, ensure_ascii=True, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

