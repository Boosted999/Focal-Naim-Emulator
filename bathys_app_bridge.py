"""Expose the real Bathys GAIA path (BR/EDR RFCOMM + HFP + A2DP + BLE) to a local Android Emulator."""

import argparse
import asyncio
import json
import os
from pathlib import Path
import sys
import time

from bumble import a2dp, att, avdtp, core, gatt, hci, hfp, rfcomm
from bumble.device import Device, DeviceConfiguration
from bumble.keys import JsonKeyStore
from bumble.pairing import PairingConfig
from bumble.transport import open_transport

from bathys_direct import GAIA_COMMAND, GAIA_RESPONSE, GAIA_SERVICE

GAIA_DATA = "00001103-d102-11e1-9b23-00025b00a5a5"
GAIA_RFCOMM_UUID = core.UUID("00001107-D102-11E1-9B23-00025B00A5A5")
BLOCKED_OPCODES = frozenset(range(0x0640, 0x0650))  # Block VM/firmware DFU commands
MODEL_NAMES = {"le-focal bathys", "focal bathys", "bathys"}


def can_forward(command):
    if len(command) < 4:
        return False
    opcode = int.from_bytes(command[2:4], "big")
    if opcode in BLOCKED_OPCODES:
        return False
    return True


def encode_bredr_gaia(pdu: bytes) -> bytes:
    """Wrap a GAIA BLE PDU (vendor(2)+cmd(2)+payload) into a GAIA v1 BR/EDR frame."""
    if len(pdu) < 4:
        raise ValueError("GAIA PDU too short")
    payload_len = len(pdu) - 4
    if payload_len > 0xFE:
        raise ValueError("GAIA payload exceeds BR/EDR max length")
    return bytes((0xFF, 0x01, 0x00, payload_len)) + pdu


class BredrGaiaParser:
    """Incremental parser for Qualcomm GAIA v1 BR/EDR RFCOMM frames."""

    def __init__(self):
        self._buf = bytearray()

    def feed(self, data: bytes):
        self._buf.extend(data)
        packets = []
        while True:
            sof = self._buf.find(b"\xff")
            if sof < 0:
                self._buf.clear()
                break
            if sof > 0:
                del self._buf[:sof]
            if len(self._buf) < 4:
                break
            if self._buf[1] != 0x01:
                del self._buf[:1]
                continue
            flags = self._buf[2]
            payload_len = self._buf[3]
            has_check = bool(flags & 0x01)
            frame_len = 8 + payload_len + (1 if has_check else 0)
            if len(self._buf) < frame_len:
                break
            frame = bytes(self._buf[:frame_len])
            del self._buf[:frame_len]
            if has_check:
                xor = 0
                for b in frame[:-1]:
                    xor ^= b
                if xor != frame[-1]:
                    print("Dropped GAIA RFCOMM frame with bad checksum.", flush=True)
                    continue
            packets.append(frame[4 : 8 + payload_len])
        return packets


def advertising_data(company_id, source_metadata, android_classic_address):
    linked_address = bytes.fromhex(android_classic_address.replace(":", ""))
    if len(source_metadata) != 8 or len(linked_address) != 6:
        raise ValueError("The Bathys discovery identity has an unexpected length.")
    entry = company_id.to_bytes(2, "little") + source_metadata[:2] + linked_address
    return b"\x02\x01\x06" + bytes((len(entry) + 1, 0xFF)) + entry


async def find_physical_bathys(timeout=15, expected_metadata=None):
    from bleak import BleakScanner

    loop = asyncio.get_running_loop()
    found = asyncio.Event()
    result = []

    def on_detect(device, advertisement):
        if result:
            return
        names = (device.name, advertisement.local_name)
        name_match = any((name or "").strip().casefold() in MODEL_NAMES for name in names)
        for company in (0xA40B, 0x0BA4):
            data = advertisement.manufacturer_data.get(company)
            if not data or len(data) != 8:
                continue
            if name_match or (expected_metadata is not None and data == expected_metadata):
                result.append((device, company, data))
                loop.call_soon_threadsafe(found.set)
                return

    async with BleakScanner(detection_callback=on_detect):
        try:
            await asyncio.wait_for(found.wait(), timeout=timeout)
        except TimeoutError as error:
            raise RuntimeError(
                "Bathys BLE advertisement was not found within timeout."
            ) from error
    return result[0]


def load_identity(state_dir: Path) -> dict:
    path = state_dir / "identity.json"
    if path.exists():
        try:
            return json.loads(path.read_text(encoding="utf-8"))
        except Exception:
            pass
    return {}


def save_identity(state_dir: Path, data: dict) -> None:
    state_dir.mkdir(parents=True, exist_ok=True)
    path = state_dir / "identity.json"
    path.write_text(json.dumps(data, indent=2), encoding="utf-8")


def write_bridge_error(state_dir: Path | None, summary: str, detail: str) -> None:
    if state_dir is None:
        return
    try:
        state_dir.mkdir(parents=True, exist_ok=True)
        path = state_dir / "bridge-error.txt"
        path.write_text(f"{summary}\n---\n{detail}\n", encoding="utf-8")
    except Exception:
        pass


def clear_bridge_error(state_dir: Path | None) -> None:
    if state_dir is None:
        return
    try:
        (state_dir / "bridge-error.txt").unlink(missing_ok=True)
    except Exception:
        pass


async def _safe_disconnect(client) -> None:
    if client is None:
        return
    try:
        await asyncio.wait_for(client.disconnect(), timeout=2.0)
    except Exception:
        pass


class GaiaRelay:
    def __init__(self, physical, virtual, expected_metadata=None, on_address_update=None, state_dir=None):
        self.physical = physical
        self.virtual = virtual
        self._expected_metadata = expected_metadata
        self._on_address_update = on_address_update
        self._state_dir = state_dir
        self._ble = None
        self._write_with_response = True
        self._keepalive_task = None
        self._last_ble_tx = 0.0
        self._pending_keepalive_replies = 0
        self._guest = None
        self._rfcomm_dlc = None
        self._lock = asyncio.Lock()
        self._queue = asyncio.Queue()
        flags = gatt.Characteristic.Properties
        self.response = gatt.Characteristic(
            GAIA_RESPONSE, flags.READ | flags.NOTIFY, att.Attribute.READABLE,
            gatt.CharacteristicValue(read=self.read_response),
        )
        self.data = gatt.Characteristic(
            GAIA_DATA, flags.READ | flags.NOTIFY, att.Attribute.READABLE,
            gatt.CharacteristicValue(read=self.read_data),
        )
        self.command = gatt.Characteristic(
            GAIA_COMMAND, flags.WRITE, att.Attribute.WRITEABLE,
            gatt.CharacteristicValue(write=self.write_command),
        )
        virtual.add_service(gatt.Service(GAIA_SERVICE, [self.command, self.response, self.data]))

    async def _ensure_ble(self, max_attempts=2, scan_timeout=15):
        from bleak import BleakClient

        if self._ble is None or not self._ble.is_connected:
            target = self.physical
            try:
                found_dev, _, _ = await find_physical_bathys(
                    timeout=scan_timeout, expected_metadata=self._expected_metadata
                )
                target = found_dev
                self.physical = found_dev
                print(f"Discovered Bathys BLE at {found_dev.address}.", flush=True)
                if self._on_address_update is not None:
                    self._on_address_update(found_dev.address)
                await asyncio.sleep(0.3)
            except Exception as scan_err:
                if target is None:
                    raise
                print(
                    f"Initial Bathys BLE scan failed ({type(scan_err).__name__}); falling back to cached target.",
                    flush=True,
                )
            last_error = None
            for attempt in range(max_attempts):
                connect_timeout = 8 if attempt == 0 else 15
                client = BleakClient(
                    target,
                    services=[GAIA_SERVICE],
                    timeout=connect_timeout,
                    winrt={"use_cached_services": False},
                )
                try:
                    await client.connect()
                    await asyncio.sleep(0.25)
                    if client.services.get_service(GAIA_SERVICE) is None:
                        raise RuntimeError("The real Bathys GAIA service was not found.")
                    cmd_char = client.services.get_characteristic(GAIA_COMMAND)
                    cmd_props = getattr(cmd_char, "properties", None) if cmd_char else None
                    self._write_with_response = ("write" in cmd_props) if cmd_props else True
                    loop = asyncio.get_running_loop()

                    def on_notify(_sender, data):
                        pkt = bytes(data)
                        if self._pending_keepalive_replies > 0 and pkt.startswith(b"\x00\x0a\x83\x00"):
                            self._pending_keepalive_replies -= 1
                            return
                        loop.call_soon_threadsafe(self._queue.put_nowait, pkt)

                    await client.start_notify(GAIA_RESPONSE, on_notify)
                    self._ble = client
                    self._last_ble_tx = time.monotonic()
                    self._pending_keepalive_replies = 0
                    self._start_keepalive()
                    clear_bridge_error(self._state_dir)
                    print("Physical Bathys BLE opened for the official app.", flush=True)
                    return self._ble
                except BaseException as error:
                    last_error = error
                    await _safe_disconnect(client)
                    if attempt + 1 < max_attempts:
                        await asyncio.sleep(0.8)
                        try:
                            target, _, _ = await find_physical_bathys(
                                timeout=scan_timeout, expected_metadata=self._expected_metadata
                            )
                            self.physical = target
                            print(f"Discovered Bathys BLE at {target.address}.", flush=True)
                            if self._on_address_update is not None:
                                self._on_address_update(target.address)
                            await asyncio.sleep(0.3)
                        except Exception as scan_err:
                            print(
                                f"Bathys BLE rescan failed: {type(scan_err).__name__}: {scan_err}",
                                flush=True,
                            )
                            raise last_error
            raise last_error
        return self._ble

    def _stop_keepalive(self):
        task = self._keepalive_task
        self._keepalive_task = None
        if task is not None and not task.done():
            task.cancel()

    def _start_keepalive(self):
        if self._keepalive_task is not None and not self._keepalive_task.done():
            return

        async def keepalive_loop():
            ping = bytes.fromhex("000a0300")  # Read-only GAIA Get API Version
            try:
                while True:
                    await asyncio.sleep(2.5)
                    if self._ble is None or not self._ble.is_connected:
                        return
                    if (time.monotonic() - self._last_ble_tx) < 6.0:
                        continue
                    async with self._lock:
                        if self._ble is None or not self._ble.is_connected:
                            return
                        if (time.monotonic() - self._last_ble_tx) < 6.0:
                            continue
                        self._pending_keepalive_replies += 1
                        try:
                            await asyncio.wait_for(
                                self._ble.write_gatt_char(
                                    GAIA_COMMAND, ping, response=self._write_with_response
                                ),
                                timeout=2.5,
                            )
                            self._last_ble_tx = time.monotonic()
                        except Exception:
                            self._pending_keepalive_replies = max(0, self._pending_keepalive_replies - 1)
                            return
            except asyncio.CancelledError:
                return
            except Exception:
                return

        self._keepalive_task = asyncio.create_task(keepalive_loop())

    async def prewarm(self):
        try:
            async with self._lock:
                if self._ble is None or not self._ble.is_connected:
                    await self._ensure_ble(max_attempts=1, scan_timeout=8)
        except Exception as error:
            print(f"BLE pre-warm skipped ({type(error).__name__}); will connect on app open.", flush=True)

    async def connect(self, guest):
        if self._guest is not None and self._guest is not guest:
            raise RuntimeError("A different Android session already owns this relay.")
        client = await self._ensure_ble()
        if self._guest is None:
            self._guest = guest
            guest.on("disconnection", lambda _reason: asyncio.create_task(self.disconnect(guest=guest)))
        return client

    def attach_rfcomm(self, dlc):
        parser = BredrGaiaParser()
        first_pdu = True
        while not self._queue.empty():
            try:
                self._queue.get_nowait()
            except asyncio.QueueEmpty:
                break
        self._rfcomm_dlc = dlc
        print("Android official app connected to GAIA RFCOMM.", flush=True)

        def on_data(data):
            nonlocal first_pdu
            for pdu in parser.feed(data):
                if first_pdu:
                    first_pdu = False
                    print(f"First GAIA RFCOMM PDU received: {pdu[:4].hex()} (len={len(pdu)})", flush=True)
                asyncio.create_task(self.forward_rfcomm_pdu(dlc, pdu))

        def on_close():
            print("Android official app closed GAIA RFCOMM.", flush=True)
            asyncio.create_task(self.disconnect(dlc=dlc))

        dlc.sink = on_data
        dlc.on("close", on_close)

        async def open_ble():
            async with self._lock:
                if dlc is not self._rfcomm_dlc:
                    return
                try:
                    await self._ensure_ble()
                except Exception as error:
                    print(f"Unable to open physical Bathys BLE on RFCOMM connect: {type(error).__name__}: {error}", flush=True)

        asyncio.create_task(open_ble())

    async def forward_rfcomm_pdu(self, dlc, pdu):
        if not can_forward(pdu):
            opcode = pdu[2:4].hex() if len(pdu) >= 4 else "short"
            print(f"Blocked RFCOMM GAIA opcode: {opcode}", flush=True)
            return
        async with self._lock:
            for attempt in range(2):
                if dlc is not self._rfcomm_dlc:
                    return
                try:
                    client = await self._ensure_ble()
                    await asyncio.wait_for(
                        client.write_gatt_char(
                            GAIA_COMMAND, pdu, response=self._write_with_response
                        ),
                        timeout=4.0,
                    )
                    self._last_ble_tx = time.monotonic()
                    print(f"RFCOMM->BLE {pdu[:4].hex()} (len={len(pdu)})", flush=True)
                    return
                except Exception as error:
                    if attempt == 0:
                        print(f"RFCOMM->BLE retry ({pdu[:4].hex()}): {type(error).__name__}: {error}", flush=True)
                        stale = self._ble
                        self._ble = None
                        self.physical = None
                        await _safe_disconnect(stale)
                        await asyncio.sleep(0.8)
                    else:
                        print(f"RFCOMM->BLE error ({pdu[:4].hex()}): {type(error).__name__}: {error}", flush=True)
                        write_bridge_error(
                            self._state_dir,
                            "Bathys 블루투스(BLE) 통신에 실패했습니다.\nBathys 전원 및 블루투스 상태를 확인한 뒤 [재시도]를 눌러주세요.",
                            f"RFCOMM->BLE ({pdu[:4].hex()}): {type(error).__name__}: {error}",
                        )

    async def disconnect(self, guest=None, dlc=None):
        async with self._lock:
            if guest is not None:
                if guest is not self._guest:
                    return
                self._guest = None
            if dlc is not None:
                if dlc is not self._rfcomm_dlc:
                    return
                self._rfcomm_dlc = None
            if guest is None and dlc is None:
                self._guest = None
                self._rfcomm_dlc = None
            if guest is None and dlc is None:
                self._stop_keepalive()
                if self._ble and self._ble.is_connected:
                    await _safe_disconnect(self._ble)
                self._ble = None
            elif self._guest is None and self._rfcomm_dlc is None:
                if self._ble and self._ble.is_connected:
                    self._start_keepalive()

    async def write_command(self, guest, value):
        if not can_forward(value):
            opcode = value[2:4].hex() if len(value) >= 4 else "short"
            print(f"Blocked BLE GAIA opcode: {opcode}", flush=True)
            raise att.ATT_Error(att.ErrorCode.WRITE_NOT_PERMITTED)
        try:
            async with self._lock:
                client = await self.connect(guest)
                await asyncio.wait_for(
                    client.write_gatt_char(
                        GAIA_COMMAND, value, response=self._write_with_response
                    ),
                    timeout=4.0,
                )
                self._last_ble_tx = time.monotonic()
            print(f"BLE->BLE {value[:4].hex()} (len={len(value)})", flush=True)
        except Exception as error:
            print(f"Unable to forward the official-app query: {type(error).__name__}", flush=True)
            raise att.ATT_Error(att.ErrorCode.UNLIKELY_ERROR) from error

    async def read_response(self, guest):
        return await self.read_characteristic(guest, GAIA_RESPONSE)

    async def read_data(self, guest):
        return await self.read_characteristic(guest, GAIA_DATA)

    async def read_characteristic(self, guest, uuid):
        try:
            async with self._lock:
                client = await self.connect(guest)
                return bytes(await client.read_gatt_char(uuid))
        except Exception as error:
            raise att.ATT_Error(att.ErrorCode.UNLIKELY_ERROR) from error

    async def relay_notifications(self):
        while True:
            packet = await self._queue.get()
            if self._rfcomm_dlc is not None:
                try:
                    frame = encode_bredr_gaia(packet)
                    self._rfcomm_dlc.write(frame)
                    print(f"BLE->RFCOMM {packet[:4].hex()} (len={len(packet)})", flush=True)
                except Exception as error:
                    print(f"BLE->RFCOMM error: {type(error).__name__}: {error}", flush=True)
            if self._guest is not None:
                try:
                    await self.virtual.notify_subscriber(self._guest, self.response, packet)
                    print(f"BLE->BLE {packet[:4].hex()} (len={len(packet)})", flush=True)
                except Exception as error:
                    print(f"BLE->BLE error: {type(error).__name__}: {error}", flush=True)


def expose_guest_profiles(virtual, relay):
    # Expose HFP Hands-Free + GAIA RFCOMM (no virtual A2DP Sink) so the official app connects
    # while Android media audio (e.g. Mimi hearing test tones) routes to the emulator speaker
    # -> Windows default output (BTD600 -> real Bathys) instead of being swallowed by virtual A2DP.
    rfcomm_server = rfcomm.Server(virtual)

    hf_config = hfp.HfConfiguration(
        supported_hf_features=[
            hfp.HfFeature.EC_NR,
            hfp.HfFeature.REMOTE_VOLUME_CONTROL,
            hfp.HfFeature.CODEC_NEGOTIATION,
        ],
        supported_hf_indicators=[],
        supported_audio_codecs=[hfp.AudioCodec.CVSD, hfp.AudioCodec.MSBC],
    )

    def on_hfp_dlc(dlc):
        print("Android guest opened HFP Hands-Free channel.", flush=True)
        asyncio.create_task(relay.prewarm())
        protocol = hfp.HfProtocol(dlc, hf_config)

        async def run_hfp():
            for attempt in range(2):
                try:
                    await protocol.run()
                    return
                except TimeoutError:
                    if attempt == 0:
                        await asyncio.sleep(1.0)
                        continue
                    print("HFP session ended (TimeoutError).", flush=True)
                except Exception as error:
                    print(f"HFP session ended ({type(error).__name__}).", flush=True)
                    return

        asyncio.create_task(run_hfp())

    def on_gaia_dlc(dlc):
        relay.attach_rfcomm(dlc)

    hfp_channel = rfcomm_server.listen(on_hfp_dlc)
    gaia_channel = rfcomm_server.listen(on_gaia_dlc)

    virtual.sdp_service_records = {
        0x00010002: hfp.make_hf_sdp_records(0x00010002, hfp_channel, hf_config),
        0x00010003: rfcomm.make_service_sdp_records(0x00010003, gaia_channel, GAIA_RFCOMM_UUID),
    }

    return None, rfcomm_server


async def run(port, state_dir, seconds):
    state_dir.mkdir(parents=True, exist_ok=True)
    clear_bridge_error(state_dir)
    identity = load_identity(state_dir)

    physical = identity.get("physical_address")
    company = identity.get("company")
    metadata = bytes.fromhex(identity["metadata"]) if "metadata" in identity else None

    if company is None or metadata is None or not physical:
        physical_dev, company, metadata = await find_physical_bathys(timeout=15)
        physical = physical_dev
        identity["company"] = company
        identity["metadata"] = metadata.hex()
        identity["physical_address"] = physical_dev.address

    if "static_address" not in identity:
        identity["static_address"] = hci.Address.generate_static_address().to_string(
            with_type_qualifier=False
        )
    if "irk" not in identity:
        identity["irk"] = os.urandom(16).hex()
    save_identity(state_dir, identity)

    async with await open_transport(f"android-netsim:127.0.0.1:{port},mode=host,name=BathysRelay") as transport:
        config = DeviceConfiguration(
            name="Focal Bathys",
            address=hci.Address(identity["static_address"], hci.Address.RANDOM_DEVICE_ADDRESS),
            class_of_device=0x240418,
            classic_enabled=True,
            le_simultaneous_enabled=True,
            irk=bytes.fromhex(identity["irk"]),
        )
        virtual = Device.from_config_with_hci(config, transport.source, transport.sink)
        virtual.keystore = JsonKeyStore(filename=str(state_dir / "android-pairing.json"))
        virtual.pairing_config_factory = lambda _connection: PairingConfig(mitm=False)
        def update_physical_address(addr: str) -> None:
            identity["physical_address"] = addr
            save_identity(state_dir, identity)

        relay = GaiaRelay(
            physical,
            virtual,
            expected_metadata=metadata,
            on_address_update=update_physical_address,
            state_dir=state_dir,
        )
        listener, rfcomm_server = expose_guest_profiles(virtual, relay)
        await asyncio.wait_for(virtual.power_on(), timeout=8)
        address = virtual.public_address.to_string(with_type_qualifier=False)
        await virtual.set_discoverable(True)
        await virtual.set_connectable(True)
        await virtual.start_advertising(
            own_address_type=hci.OwnAddressType.RANDOM,
            advertising_data=advertising_data(company, metadata, address),
            scan_response_data=b"\x10\x09LE-Focal Bathys",
            auto_restart=True,
        )
        virtual.on(
            "connection",
            lambda connection: print(
                f"Android guest connected to relay over {connection.transport.name}.", flush=True
            ),
        )
        print(f"Bridge ready (virtual Classic={address}). Pair Focal Bathys in Android Bluetooth settings, then open the official app.", flush=True)
        forwarding = asyncio.create_task(relay.relay_notifications())
        try:
            if seconds > 0:
                await asyncio.sleep(seconds)
            else:
                await asyncio.Future()
        finally:
            forwarding.cancel()
            await asyncio.gather(forwarding, return_exceptions=True)
            await relay.disconnect()
            await virtual.power_off()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", required=True, type=int)
    parser.add_argument("--packages", required=True, type=Path)
    parser.add_argument("--state-dir", required=True, type=Path)
    parser.add_argument("--seconds", type=int, default=0)
    args = parser.parse_args()
    sys.path.insert(0, str(args.packages.resolve()))
    try:
        asyncio.run(run(args.port, args.state_dir, args.seconds))
    except KeyboardInterrupt:
        return 0
    except Exception as error:
        print(f"Bridge failed: {type(error).__name__}: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

