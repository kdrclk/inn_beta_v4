#!/usr/bin/env python3
"""
bridge_optimized.py

MQTT <-> Firebase bridge for mesh uplinks and downlinks.

Key fixes vs original:
- Removes duplicated/broken __main__ blocks and undefined init_mqtt() usage.
- Uses a pooled HTTP session + a bounded ThreadPoolExecutor (instead of spawning unbounded threads).
- Fixes active_cmd_cache shape bugs (was used as both dict and list) by using a per-node FIFO queue.
- Adds locking around shared state used by multiple threads.
- Hardens parsing / validation (AES block sizes, payload lengths, timeouts).

Env vars:
- MQTT_HOST, MQTT_PORT, MQTT_USER, MQTT_PASS
- MESH_AES_KEY (hex, 16/24/32 bytes)
- FIREBASE_DB_URL (e.g. https://<db>.firebaseio.com)
- FIREBASE_CRED_PATH (optional)
"""

from __future__ import annotations

import json
import os
import struct
import threading
import time
from collections import OrderedDict, deque
from dataclasses import dataclass
from datetime import datetime
from typing import Any, Deque, Dict, Optional, Set, Tuple

import requests
from Crypto.Cipher import AES
from dotenv import load_dotenv

try:
    import firebase_admin
    from firebase_admin import credentials, db
except Exception:  # pragma: no cover
    firebase_admin = None  # type: ignore
    credentials = None  # type: ignore
    db = None  # type: ignore

try:
    import paho.mqtt.client as mqtt
except Exception:  # pragma: no cover
    mqtt = None  # type: ignore


# -----------------------------
# Config
# -----------------------------

load_dotenv()

MQTT_BROKER = os.getenv("MQTT_HOST", "broker.hivemq.com")
MQTT_PORT = int(os.getenv("MQTT_PORT", "8883"))
MQTT_USER = os.getenv("MQTT_USER")
MQTT_PASS = os.getenv("MQTT_PASS")

MESH_AES_KEY_HEX = os.getenv("MESH_AES_KEY", "000102030405060708090A0B0C0D0E0F")

MQTT_TOPIC_BINARY = "inn/uplink/binary"
MQTT_TOPIC_JSON = "inn/uplink"
MQTT_TOPIC_ALIVE = "inn/alive"
MQTT_TOPIC_DIRECT_CMD = "inn/cmd"
MQTT_TOPIC_DOWNLINK = "inn/downlink"
MQTT_TOPIC_MONITOR = "inn/monitor"

FIREBASE_CRED_PATH = os.getenv("FIREBASE_CRED_PATH", "firebase-service-account.json")
FIREBASE_DB_URL = (os.getenv("FIREBASE_DB_URL") or "").rstrip("/")

HTTP_TIMEOUT_S = float(os.getenv("HTTP_TIMEOUT_S", "5"))
HTTP_WORKERS = int(os.getenv("HTTP_WORKERS", "8"))

RETRY_CHECK_PERIOD_S = float(os.getenv("RETRY_CHECK_PERIOD_S", "2.0"))
RETRY_AFTER_S = float(os.getenv("RETRY_AFTER_S", "4.0"))
RETRY_MAX = int(os.getenv("RETRY_MAX", "3"))

PROCESSED_CMD_CACHE_SIZE = int(os.getenv("PROCESSED_CMD_CACHE_SIZE", "2048"))
KNOWN_DEVICES_REFRESH_S = float(os.getenv("KNOWN_DEVICES_REFRESH_S", "300"))


# -----------------------------
# Small utilities
# -----------------------------

def now_ms() -> int:
    return int(time.time() * 1000)


def log_system_event(client: Optional["mqtt.Client"], level: str, message: str, source: str = "Bridge") -> None:
    ts = datetime.now().strftime("%H:%M:%S.%f")[:-3]
    line = f"[{ts}] [{level}] {message}"
    print(line)
    if client is not None:
        try:
            if client.is_connected():
                client.publish(MQTT_TOPIC_MONITOR, line)
        except Exception:
            pass


def _normalize_firebase_url(base: str, path: str) -> str:
    # base already stripped
    if not base:
        return ""
    if not path.startswith("/"):
        path = "/" + path
    return f"{base}{path}.json"


def _safe_int(val: Any, default: int = 0) -> int:
    try:
        return int(val)
    except Exception:
        return default


class LRUSet:
    """A small LRU set for deduplication (bounded)."""

    def __init__(self, capacity: int) -> None:
        self._cap = max(1, capacity)
        self._od: "OrderedDict[str, None]" = OrderedDict()

    def __contains__(self, key: str) -> bool:
        return key in self._od

    def add(self, key: str) -> None:
        if key in self._od:
            self._od.move_to_end(key)
            return
        self._od[key] = None
        if len(self._od) > self._cap:
            self._od.popitem(last=False)


class AsyncHttp:
    """Pooled HTTP session + bounded executor for fire-and-forget Firebase REST calls."""

    def __init__(self, timeout_s: float, max_workers: int) -> None:
        self._timeout = timeout_s
        self._session = requests.Session()
        self._executor = __import__("concurrent.futures").futures.ThreadPoolExecutor(
            max_workers=max(1, max_workers),
            thread_name_prefix="fb-http",
        )

    def close(self) -> None:
        try:
            self._executor.shutdown(wait=False, cancel_futures=True)
        except Exception:
            pass
        try:
            self._session.close()
        except Exception:
            pass

    def get_json(self, url: str) -> Optional[Any]:
        if not url:
            return None
        try:
            resp = self._session.get(url, timeout=self._timeout)
            if resp.status_code != 200:
                return None
            if resp.text == "null":
                return None
            return resp.json()
        except Exception:
            return None

    def patch_async(self, url: str, data: Dict[str, Any]) -> None:
        if not url:
            return

        def _do() -> None:
            try:
                self._session.patch(url, json=data, timeout=self._timeout)
            except Exception:
                pass

        self._executor.submit(_do)


# -----------------------------
# Mesh parsing
# -----------------------------

def _aes_ecb_decrypt(ciphertext: bytes, key_hex: str) -> Optional[bytes]:
    try:
        key = bytes.fromhex(key_hex)
        if len(key) not in (16, 24, 32):
            raise ValueError("MESH_AES_KEY must be 16/24/32 bytes in hex.")
        if len(ciphertext) % 16 != 0:
            # ECB requires full blocks; dropping avoids exceptions & noisy logs.
            return None
        cipher = AES.new(key, AES.MODE_ECB)
        return cipher.decrypt(ciphertext)
    except Exception:
        return None


def parse_mesh_packet(hex_data: str, key_hex: str) -> Optional[Dict[str, Any]]:
    """
    Parses mesh packet: header(21 bytes) + encrypted_payload.
    Header: sender(4), target(4), pid(2), hop(1), type(1), len(1), iv(4), crc(4)
    Struct: <IIHBBBII (Little Endian)
    """
    try:
        raw = bytes.fromhex(hex_data.strip())
    except Exception:
        return None

    if len(raw) < 21:
        return None

    header = raw[:21]
    sender_id, _target_id, packet_id, _hop, _ptype, p_len, _iv, _crc = struct.unpack("<IIHBBBII", header)
    ciphertext = raw[21:]

    if p_len == 0 and not ciphertext:
        return None

    decrypted = _aes_ecb_decrypt(ciphertext, key_hex)
    if decrypted is None:
        return None

    if p_len > len(decrypted):
        return None

    payload = decrypted[:p_len]
    return {
        "sender_id": f"{sender_id:08X}",
        "payload_hex": payload.hex().upper(),
        "packet_id": packet_id,
    }


# -----------------------------
# Commands & retry cache
# -----------------------------

@dataclass
class PendingCmd:
    cmd_id: str
    device_key: str
    node_id: str          # hex string without prefix
    channel: int
    val: Optional[int]    # only meaningful for 'set'
    payload_hex: str
    enqueued_ts: float
    retry_count: int = 0


# -----------------------------
# Bridge state
# -----------------------------

class Bridge:
    def __init__(self) -> None:
        self._lock = threading.RLock()

        self.mqtt_client: Optional["mqtt.Client"] = None
        self.http = AsyncHttp(timeout_s=HTTP_TIMEOUT_S, max_workers=HTTP_WORKERS)

        self.known_devices: Set[str] = set()
        self._known_devices_loaded_at: float = 0.0

        self.processed_cmd_ids = LRUSet(PROCESSED_CMD_CACHE_SIZE)

        # node_id -> FIFO queue[PendingCmd]
        self.active_cmd_cache: Dict[str, Deque[PendingCmd]] = {}

    # ---------- Firebase ----------

    def init_firebase(self) -> None:
        if not FIREBASE_DB_URL:
            print("Firebase Configuration Missing (FIREBASE_DB_URL).")
            return
        if firebase_admin is None:
            print("firebase_admin not available; REST-only mode.")
            return

        try:
            if getattr(firebase_admin, "_apps", None):
                return

            if os.path.exists(FIREBASE_CRED_PATH):
                cred = credentials.Certificate(FIREBASE_CRED_PATH)
                firebase_admin.initialize_app(cred, {"databaseURL": FIREBASE_DB_URL})
                print("Firebase Initialized (Admin SDK).")
            else:
                print(f"Warning: {FIREBASE_CRED_PATH} not found. Using REST API only.")
        except Exception as e:
            print(f"Firebase Init Error: {e}")

    def refresh_known_devices(self, force: bool = False) -> None:
        if not FIREBASE_DB_URL:
            return
        now = time.time()
        if not force and (now - self._known_devices_loaded_at) < KNOWN_DEVICES_REFRESH_S:
            return

        url = _normalize_firebase_url(FIREBASE_DB_URL, "/cihazlar_anlik")
        url = f"{url}?shallow=true"
        data = self.http.get_json(url)
        if isinstance(data, dict):
            with self._lock:
                self.known_devices = set(data.keys())
                self._known_devices_loaded_at = now
            print(f"Loaded {len(self.known_devices)} known devices.")

    def firebase_patch_async(self, path: str, data: Dict[str, Any]) -> None:
        if not FIREBASE_DB_URL:
            return
        url = _normalize_firebase_url(FIREBASE_DB_URL, path)
        self.http.patch_async(url, data)

    def firebase_update_device(self, firebase_device_id: str, data: Dict[str, Any]) -> None:
        # Prefer Admin SDK if available
        if firebase_admin is not None and getattr(firebase_admin, "_apps", None) and db is not None:
            try:
                ref = db.reference(f"cihazlar_anlik/{firebase_device_id}")
                ref.update(data)
                return
            except Exception:
                pass
        self.firebase_patch_async(f"/cihazlar_anlik/{firebase_device_id}", data)

    # ---------- MQTT downlink ----------

    def send_downlink(self, target_id: str, hex_payload: str) -> bool:
        if not target_id or not hex_payload or self.mqtt_client is None:
            return False
        payload = json.dumps({"target": target_id, "data": hex_payload}, separators=(",", ":"))
        try:
            if self.mqtt_client.is_connected():
                log_system_event(self.mqtt_client, "TX", f"Gate'e İletildi -> T:{target_id} Len:{len(hex_payload)//2}B")
                self.mqtt_client.publish(MQTT_TOPIC_DOWNLINK, payload)
                return True
        except Exception:
            pass
        print("[MQTT] Err: Client not connected. Cannot send.")
        return False

    # ---------- Command enqueue / ack ----------

    def _enqueue_pending(self, cmd: PendingCmd) -> None:
        node = cmd.node_id.upper()
        with self._lock:
            q = self.active_cmd_cache.get(node)
            if q is None:
                q = deque()
                self.active_cmd_cache[node] = q
            q.append(cmd)

    def _dequeue_match(
        self,
        node_id: str,
        channel: Optional[int],
        actual_val: Optional[int],
    ) -> Optional[PendingCmd]:
        node = node_id.upper()
        with self._lock:
            q = self.active_cmd_cache.get(node)
            if not q:
                return None

            # find first match (FIFO)
            idx = None
            for i, item in enumerate(q):
                if channel is not None and item.channel != channel:
                    continue
                if actual_val is not None and item.val is not None and item.val != actual_val:
                    continue
                idx = i
                break

            if idx is None:
                return None

            # remove by index from deque
            matched = q[idx]
            del q[idx]
            if not q:
                self.active_cmd_cache.pop(node, None)
            return matched

    def sync_command_status(self, firebase_id: str, status: str, actual_val: Optional[int]) -> None:
        """
        Tries fast cache-based sync first; falls back to REST GET on last few commands.
        firebase_id examples:
          - cihaz_<NODE>_<CH>
          - cihaz_<NODE>
        """
        if not FIREBASE_DB_URL:
            return

        node_id, channel = self._parse_node_channel_from_firebase_id(firebase_id)

        # Fast: cache hit
        if node_id:
            matched = self._dequeue_match(node_id, channel, actual_val)
            if matched:
                status_to_write = status
                if actual_val == 255:
                    status_to_write = "BASARISIZ"
                self.firebase_patch_async(
                    f"/cihaz_komutlari/{firebase_id}/{matched.cmd_id}",
                    {"durum": status_to_write, "tamamlanma_timestamp": now_ms(), "son_guncelleme": now_ms()},
                )
                print(f"[ACK] {firebase_id} -> {matched.cmd_id} marked {status_to_write} (cache)")
                return

        # Slow: check last few commands
        self._sync_command_status_slow(firebase_id, status, actual_val)

    def _sync_command_status_slow(self, firebase_id: str, status: str, actual_val: Optional[int]) -> None:
        url = _normalize_firebase_url(FIREBASE_DB_URL, f"/cihaz_komutlari/{firebase_id}")
        url = f'{url}?orderBy="$key"&limitToLast=5'
        data = self.http.get_json(url)
        if not isinstance(data, dict):
            return

        for cmd_id, cmd_data in data.items():
            if not isinstance(cmd_data, dict):
                continue
            cur = (cmd_data.get("durum") or "").upper()
            if cur not in ("BEKLIYOR", "ILETILDI", "GONDERILDI"):
                continue

            loop_status = status
            cmd_type = cmd_data.get("cmd")

            if actual_val is not None:
                if actual_val == 255:
                    loop_status = "BASARISIZ"
                elif cmd_type == "set":
                    target_val = _safe_int(cmd_data.get("val"), -1)
                    if target_val != -1 and target_val != actual_val:
                        loop_status = "BASARISIZ"
            elif cmd_type == "config":
                loop_status = "TAMAMLANDI"

            self.firebase_patch_async(
                f"/cihaz_komutlari/{firebase_id}/{cmd_id}",
                {"durum": loop_status, "tamamlanma_timestamp": now_ms(), "son_guncelleme": now_ms()},
            )
            print(f"[ACK] {firebase_id} -> {cmd_id} marked {loop_status} (slow)")
            return

    @staticmethod
    def _parse_node_channel_from_firebase_id(firebase_id: str) -> Tuple[Optional[str], Optional[int]]:
        # cihaz_<NODE>_<CH> or cihaz_<NODE>
        parts = (firebase_id or "").split("_")
        if len(parts) >= 3 and parts[0] == "cihaz":
            node = parts[1].upper()
            try:
                ch = int(parts[2])
            except Exception:
                ch = None
            return node, ch
        if len(parts) >= 2 and parts[0] == "cihaz":
            return parts[1].upper(), None
        return None, None

    # ---------- Command processing ----------

    def process_firebase_cmd(self, cmd_data: Dict[str, Any]) -> bool:
        """
        cmd_data is expected to contain:
        - cmd, val, channel, timestamp
        - komut_id (or embedded later)
        - device_key (firebase path key)
        - target_node (optional; inferred from device_key)
        """
        try:
            cmd_id = str(cmd_data.get("komut_id") or "")
            if not cmd_id:
                return False

            if cmd_id in self.processed_cmd_ids:
                return False
            self.processed_cmd_ids.add(cmd_id)

            device_key = str(cmd_data.get("device_key") or "")
            target_node = self._infer_target_node(cmd_data)

            channel = _safe_int(cmd_data.get("channel"), 0)
            cmd_type = str(cmd_data.get("cmd") or "")
            aksiyon = str(cmd_data.get("aksiyon") or "")
            val = _safe_int(cmd_data.get("val"), 0)

            hex_payload = self._build_downlink_payload(cmd_type, aksiyon, cmd_data, channel, val, target_node)

            if not target_node or not hex_payload:
                return False

            # enqueue for ack matching / retry
            pending = PendingCmd(
                cmd_id=cmd_id,
                device_key=device_key,
                node_id=target_node.upper(),
                channel=channel,
                val=val if cmd_type == "set" else None,
                payload_hex=hex_payload,
                enqueued_ts=time.time(),
            )
            self._enqueue_pending(pending)

            # send immediately
            sent = self.send_downlink(target_node, hex_payload)

            # async status updates
            if sent and device_key:
                self.firebase_patch_async(
                    f"/cihaz_komutlari/{device_key}/{cmd_id}",
                    {"durum": "GONDERILDI", "iletilme_tarihi": now_ms(), "son_guncelleme": now_ms()},
                )

            log_system_event(self.mqtt_client, "CMD", f"Firebase Emri: {cmd_type} -> {val} (node={target_node}, ch={channel})")
            return sent
        except Exception as e:
            print(f"Process Cmd Error: {e}")
            return False

    @staticmethod
    def _infer_target_node(cmd_data: Dict[str, Any]) -> str:
        target_node = str(cmd_data.get("target_node") or "")
        if not target_node:
            device_key = str(cmd_data.get("device_key") or "")
            if device_key.startswith("cihaz_"):
                parts = device_key.split("_")
                if len(parts) >= 2:
                    target_node = parts[1]
            else:
                target_node = device_key

        # strip common prefixes
        if target_node.startswith("gateway_"):
            target_node = target_node.replace("gateway_", "")
        if target_node.startswith("cihaz_"):
            parts = target_node.split("_")
            if len(parts) >= 2:
                target_node = parts[1]

        return target_node.strip()

    def _build_downlink_payload(
        self,
        cmd_type: str,
        aksiyon: str,
        cmd_data: Dict[str, Any],
        channel: int,
        val: int,
        target_node: str,
    ) -> str:
        # returns hex string (no spaces)
        if cmd_type == "set":
            return f"F2{channel:02X}{val:02X}"

        if cmd_type == "reset" or aksiyon.upper() == "RESET":
            return "FF"

        if aksiyon.upper() == "FACTORY_RESET":
            return "FE"

        if cmd_type == "sys_config":
            sub = _safe_int(cmd_data.get("sub"), 0)
            return f"F3{sub:02X}{val:02X}"

        if cmd_type == "config" or aksiyon.upper() == "CONFIG":
            pin = _safe_int(cmd_data.get("pin"), 0)
            ctype = _safe_int(cmd_data.get("type"), 0)
            interval = max(0, min(255, _safe_int(cmd_data.get("interval"), 10)))

            if "pin_mode" in cmd_data:
                pin_mode = _safe_int(cmd_data.get("pin_mode"), 0)
                if pin_mode == 0 and ctype == 2:
                    pin_mode = 1
            else:
                pin_mode = 1 if ctype == 2 else 0

            payload = f"F1{channel:02X}{ctype:02X}{pin:02X}{pin_mode:02X}{interval:02X}"

            # Keep local whitelist cache in sync (but do not auto-resurrect)
            correct_cache_key = f"cihaz_{target_node.upper()}_{channel:02d}"
            with self._lock:
                if ctype == 0:
                    self.known_devices.discard(correct_cache_key)
                else:
                    self.known_devices.add(correct_cache_key)

            return payload

        return ""

    # ---------- Uplink processing ----------

    def process_uplink_json(self, data: Dict[str, Any]) -> None:
        try:
            device_id = str(data.get("id") or "UNKNOWN").upper()
            rssi = _safe_int(data.get("rssi"), 0)
            raw_hex = data.get("raw")
            if not isinstance(raw_hex, str):
                return

            try:
                payload = bytes.fromhex(raw_hex)
            except Exception:
                return

            if len(payload) < 2:
                return

            channel_id = payload[0]
            data_type = payload[1]
            firebase_id = f"cihaz_{device_id}_{channel_id:02d}"
            ts = now_ms()

            # F3 system config ack: [SubCmd] [0xF3] [Val]
            if len(payload) >= 3 and payload[1] == 0xF3:
                sub_cmd = payload[0]
                val = payload[2]
                if sub_cmd == 0x00:
                    is_test_mode = val == 1
                    print(f"[ACK] Test Mode {device_id}: {is_test_mode}")
                    self._update_all_channels_for_node(device_id, {"test_mode": is_test_mode, "son_guncelleme": ts})
                elif sub_cmd == 0x01:
                    print(f"[ACK] Hops {device_id}: {val}")
                    self._update_all_channels_for_node(device_id, {"hops": val, "son_guncelleme": ts})
                return

            with self._lock:
                if firebase_id not in self.known_devices:
                    # Avoid zombie resurrection: ignore unknown devices.
                    print(f"Unknown Device: {firebase_id}. Ignoring.")
                    return

            update: Dict[str, Any] = {}

            if data_type == 0x01 and len(payload) >= 4:  # SENSOR
                val = int.from_bytes(payload[2:4], "little", signed=True)
                update.update({"deger_birincil": val, "is_online": True, "rssi": rssi, "son_guncelleme": ts})

            elif data_type == 0x02 and len(payload) >= 3:  # ACTUATOR
                val = payload[2]
                durum_str = "ACIK" if val == 1 else "KAPALI"
                cmd_status = "TAMAMLANDI"
                if val == 255:
                    durum_str = "HATA"
                    cmd_status = "BASARISIZ"

                update.update(
                    {"deger_birincil": val, "durum": durum_str, "is_online": True, "rssi": rssi, "son_guncelleme": ts}
                )

                # command status feedback
                self.sync_command_status(firebase_id, cmd_status, val)

            elif data_type == 0xF1 and len(payload) >= 3:  # CONFIG ACK
                success_code = payload[2]
                print(f"[ACK] Config {firebase_id} code={success_code}")
                # mark any queued config cmd for that node/channel as done (cache match)
                self.sync_command_status(firebase_id, "TAMAMLANDI" if success_code != 0 else "BASARISIZ", None)

                update.update({"durum": "AKTIF", "is_online": True, "rssi": rssi, "son_guncelleme": ts})

            elif data_type == 0xF3 and len(payload) >= 3:  # TEST MODE ACK (per channel)
                mode_val = payload[2]
                update.update({"test_mode": mode_val == 1, "son_guncelleme": ts})

            if update:
                self.firebase_update_device(firebase_id, update)
        except Exception as e:
            print(f"Uplink Process Error: {e}")

    def _update_all_channels_for_node(self, node_id: str, data: Dict[str, Any]) -> None:
        with self._lock:
            keys = [k for k in self.known_devices if k.startswith(f"cihaz_{node_id}_")]
        for k in keys:
            self.firebase_update_device(k, data)

    # ---------- Retry monitor ----------

    def start_retry_monitor(self) -> None:
        t = threading.Thread(target=self._retry_loop, daemon=True, name="retry-monitor")
        t.start()

    def _retry_loop(self) -> None:
        print("Starting Retry Monitor...")
        while True:
            time.sleep(RETRY_CHECK_PERIOD_S)
            try:
                now = time.time()
                nodes: Dict[str, Deque[PendingCmd]]
                with self._lock:
                    nodes = {k: deque(v) for k, v in self.active_cmd_cache.items()}

                for node, q in nodes.items():
                    changed = False
                    new_q: Deque[PendingCmd] = deque()

                    for item in q:
                        elapsed = now - item.enqueued_ts
                        if elapsed > RETRY_AFTER_S:
                            if item.retry_count < RETRY_MAX:
                                item.retry_count += 1
                                item.enqueued_ts = now
                                log_system_event(
                                    self.mqtt_client,
                                    "RETRY",
                                    f"Resend cmd={item.cmd_id} node={node} try={item.retry_count}/{RETRY_MAX}",
                                )
                                if self.mqtt_client is not None:
                                    self.send_downlink(item.node_id, item.payload_hex)
                                new_q.append(item)
                            else:
                                changed = True
                                log_system_event(
                                    self.mqtt_client,
                                    "FAIL",
                                    f"Timeout cmd={item.cmd_id} node={node} after {RETRY_MAX} retries",
                                )
                                if item.device_key:
                                    self.firebase_patch_async(
                                        f"/cihaz_komutlari/{item.device_key}/{item.cmd_id}",
                                        {"durum": "BASARISIZ", "hata": "TIMEOUT_MAX_RETRY", "son_guncelleme": now_ms()},
                                    )
                        else:
                            new_q.append(item)

                    if changed or len(new_q) != len(q):
                        with self._lock:
                            if new_q:
                                self.active_cmd_cache[node] = new_q
                            else:
                                self.active_cmd_cache.pop(node, None)

            except Exception as e:
                print(f"Retry Monitor Error: {e}")

    # ---------- REST poller (optional backup) ----------

    def start_rest_poller(self) -> None:
        if not FIREBASE_DB_URL:
            return
        t = threading.Thread(target=self._poll_commands_rest_loop, daemon=True, name="rest-poller")
        t.start()

    def _poll_commands_rest_loop(self) -> None:
        print("Starting REST Polling for Commands (backup)...")
        url = _normalize_firebase_url(FIREBASE_DB_URL, "/cihaz_komutlari")
        while True:
            time.sleep(60.0)  # backup only
            try:
                data = self.http.get_json(url)
                if not isinstance(data, dict):
                    continue

                pending: list[Dict[str, Any]] = []
                config: list[Dict[str, Any]] = []

                for device_key, commands in data.items():
                    if not isinstance(commands, dict):
                        continue
                    for cmd_id, cmd_data in commands.items():
                        if not isinstance(cmd_data, dict):
                            continue
                        if (cmd_data.get("durum") or "") == "BEKLIYOR":
                            cmd_data = dict(cmd_data)
                            cmd_data["komut_id"] = cmd_id
                            cmd_data["device_key"] = device_key
                            if (cmd_data.get("cmd") or "") == "config":
                                config.append(cmd_data)
                            else:
                                pending.append(cmd_data)

                pending.sort(key=lambda x: _safe_int(x.get("timestamp"), 0))
                config.sort(key=lambda x: _safe_int(x.get("timestamp"), 0))

                for cmd in pending:
                    self.process_firebase_cmd(cmd)
                    time.sleep(0.2)

                if not pending:
                    for cmd in config:
                        self.process_firebase_cmd(cmd)
                        time.sleep(1.0)

            except Exception as e:
                print(f"Polling Error: {e}")

    # ---------- MQTT callbacks ----------

    def _on_connect(self, client: "mqtt.Client", _userdata: Any, _flags: Dict[str, Any], rc: int) -> None:
        msg = f"Connected to MQTT Broker (RC: {rc})"
        print(msg)
        client.subscribe(MQTT_TOPIC_BINARY)
        client.subscribe(MQTT_TOPIC_JSON)
        client.subscribe(MQTT_TOPIC_ALIVE)
        client.subscribe(MQTT_TOPIC_DIRECT_CMD)
        log_system_event(client, "BILGI", msg)

    def _on_message(self, client: "mqtt.Client", _userdata: Any, msg: Any) -> None:
        topic = msg.topic
        try:
            payload_str = msg.payload.decode("utf-8", errors="replace")
        except Exception:
            return

        try:
            if topic == MQTT_TOPIC_DIRECT_CMD:
                cmd_data = json.loads(payload_str)
                if isinstance(cmd_data, dict):
                    self.process_firebase_cmd(cmd_data)
                return

            if topic == MQTT_TOPIC_ALIVE:
                self._handle_alive(payload_str)
                return

            if topic == MQTT_TOPIC_BINARY:
                parsed = parse_mesh_packet(payload_str, MESH_AES_KEY_HEX)
                if not parsed:
                    return
                node = {"id": parsed["sender_id"], "raw": parsed["payload_hex"], "rssi": -50}
                # publish compatibility JSON (optional)
                client.publish(MQTT_TOPIC_JSON, json.dumps(node, separators=(",", ":")))
                self.process_uplink_json(node)
                return

            if topic == MQTT_TOPIC_JSON:
                data = json.loads(payload_str)
                if isinstance(data, dict):
                    self.process_uplink_json(data)
                return
        except Exception as e:
            print(f"MQTT Message Error: {e}")

    def _handle_alive(self, payload_str: str) -> None:
        # Format example: "ALIVE ID:9540C2F IP:192.168.1.142"
        import re

        m = re.search(r"ID:([0-9A-Fa-f]+)", payload_str)
        if not m:
            return
        gw_id = m.group(1).upper()
        firebase_id = f"gateway_{gw_id}"
        with self._lock:
            if firebase_id in self.known_devices:
                return
            self.known_devices.add(firebase_id)

        update = {
            "ad": f"Heltec Gateway ({gw_id[-4:]})",
            "durum": "ON",
            "is_online": True,
            "tip": "GATEWAY",
            "ip": payload_str.split("IP:")[-1].replace(")", "").strip(),
            "son_guncelleme": now_ms(),
        }
        self.firebase_update_device(firebase_id, update)

    # ---------- MQTT startup ----------

    def start_mqtt(self) -> None:
        if mqtt is None:
            raise RuntimeError("paho-mqtt not installed in this environment.")
        self.mqtt_client = mqtt.Client()

        if MQTT_PORT == 8883:
            try:
                self.mqtt_client.tls_set()
            except Exception:
                pass

        if MQTT_USER and MQTT_PASS:
            self.mqtt_client.username_pw_set(MQTT_USER.strip(), MQTT_PASS.strip())

        self.mqtt_client.on_connect = self._on_connect
        self.mqtt_client.on_message = self._on_message

        print(f"Connecting to {MQTT_BROKER}:{MQTT_PORT}...")
        self.mqtt_client.connect(MQTT_BROKER, MQTT_PORT, 60)
        self.mqtt_client.loop_forever()


def main() -> None:
    bridge = Bridge()
    bridge.init_firebase()

    # initial device cache (and periodic refresh on a timer)
    bridge.refresh_known_devices(force=True)

    def _refresh_loop() -> None:
        while True:
            time.sleep(KNOWN_DEVICES_REFRESH_S)
            bridge.refresh_known_devices(force=False)

    threading.Thread(target=_refresh_loop, daemon=True, name="known-devices-refresh").start()

    if FIREBASE_DB_URL:
        bridge.start_rest_poller()

    bridge.start_retry_monitor()

    try:
        bridge.start_mqtt()
    finally:
        bridge.http.close()


if __name__ == "__main__":
    main()
