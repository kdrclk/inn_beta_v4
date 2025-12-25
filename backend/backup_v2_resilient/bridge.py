from Crypto.Cipher import AES
import struct
import os
import time
import json
import threading
import requests
import paho.mqtt.client as mqtt
import firebase_admin
from firebase_admin import credentials
from firebase_admin import db
from dotenv import load_dotenv

# Load environment variables
load_dotenv()

# --- Configuration ---
MQTT_BROKER = os.getenv("MQTT_HOST", "broker.hivemq.com")
MQTT_PORT = int(os.getenv("MQTT_PORT", 8883))
MQTT_USER = os.getenv("MQTT_USER")
MQTT_PASS = os.getenv("MQTT_PASS")
MESH_AES_KEY_HEX = os.getenv("MESH_AES_KEY", "000102030405060708090A0B0C0D0E0F")

MQTT_TOPIC_BINARY = "inn/uplink/binary"
MQTT_TOPIC_JSON = "inn/uplink"

FIREBASE_CRED_PATH = os.getenv("FIREBASE_CRED_PATH", "firebase-service-account.json")
FIREBASE_DB_URL = os.getenv("FIREBASE_DB_URL")

# --- Firebase Init ---
try:
    if os.path.exists(FIREBASE_CRED_PATH):
        cred = credentials.Certificate(FIREBASE_CRED_PATH)
    else:
        print(f"Warning: {FIREBASE_CRED_PATH} not found. Firebase init might fail (Will rely on REST fallback).")
        cred = None

    if cred and FIREBASE_DB_URL:
        firebase_admin.initialize_app(cred, {
            'databaseURL': FIREBASE_DB_URL
        })
        print("Firebase Initialized.")
    elif FIREBASE_DB_URL:
         print("Firebase Admin SDK skipped (No Key). Using REST API.")
    else:
        print("Firebase Configuration Missing (CRED_PATH or DB_URL).")
except Exception as e:
    print(f"Firebase Init Error: {e}")

# --- Helper: Decrypt (AES ECB) ---
def decrypt_payload(ciphertext, key_hex):
    try:
        key = bytes.fromhex(key_hex)
        cipher = AES.new(key, AES.MODE_ECB)
        decrypted = cipher.decrypt(ciphertext)
        return decrypted
    except Exception as e:
        print(f"Decryption Error: {e}")
        return None

# --- Helper: Parse Mesh Packet ---
def parse_mesh_packet(hex_data):
    try:
        raw_bytes = bytes.fromhex(hex_data)
        if len(raw_bytes) < 21: return None # Header is 21 bytes
        
        # Header: sender(4), target(4), pid(2), hop(1), type(1), len(1), iv(4), crc(4)
        # Struct fmt: <IIHB B B II (Little Endian)
        header_bytes = raw_bytes[:21]
        sender_id, target_id, packet_id, hop, p_type, p_len, iv, crc = struct.unpack('<IIHBBBII', header_bytes)
        
        encrypted_payload = raw_bytes[21:]
        
        # Payload Check
        if len(encrypted_payload) == 0 and p_len == 0:
             return None # Empty Packet?
             
        # Decrypt
        decrypted_padded = decrypt_payload(encrypted_payload, MESH_AES_KEY_HEX)
        if not decrypted_padded: return None
        
        real_payload = decrypted_padded[:p_len]
        
        return {
            "sender_id": f"{sender_id:08X}",
            "payload_hex": real_payload.hex().upper(),
            "packet_id": packet_id
        }
    except Exception as e:
        print(f"Parse Error: {e}")
        return None

# --- Helper: REST Update ---
def update_firebase_rest(device_id, data):
    if not FIREBASE_DB_URL: return
    url = f"{FIREBASE_DB_URL}/cihazlar_anlik/{device_id}.json"
    try:
        response = requests.patch(url, json=data)
        if response.status_code == 200:
            print(f"Updated Firebase (REST): {device_id}")
        else:
            print(f"REST Error {response.status_code}: {response.text}")
    except Exception as e:
        print(f"REST Connection Error: {e}")

# --- Helper: REST Command Sync ---
def sync_command_status_rest(firebase_id, status="TAMAMLANDI", actual_val=None):
    if not FIREBASE_DB_URL: return
    
    try:
        # --- OPTIMIZATION: Check In-Memory Cache First ---
        # firebase_id format: cihaz_5C3B00AB_35
        node_id = None
        channel_id = None
        parts = firebase_id.split('_')
        
        if len(parts) >= 3:
            node_id = parts[1].upper()
            try: channel_id = int(parts[2])
            except: channel_id = None
        elif len(parts) >= 2: # heuristic
            node_id = parts[1].upper()

        cached_entry = None
        if node_id and node_id in active_cmd_cache:
            cached_entry = active_cmd_cache[node_id]
            cmd_id = cached_entry['id']
            
            # --- STRICT VALIDATION (Prevent False Positives) ---
            # 1. Check Channel
            if channel_id is not None and cached_entry['channel'] != channel_id:
                print(f"[CACHE SKIP] Channel Mismatch. Exp: {cached_entry['channel']} Got: {channel_id}")
                cached_entry = None # Invalidate hit
            
            # 2. Check Value (If provided)
            # actual_val comes from the Node's ACK packet
            elif actual_val is not None and cached_entry['val'] is not None:
                if actual_val != cached_entry['val']:
                     print(f"[CACHE SKIP] Value Mismatch. Exp: {cached_entry['val']} Got: {actual_val}")
                     cached_entry = None
            
            if cached_entry:
                print(f"[CACHE HIT] Verified ACK for {node_id} -> {cmd_id}")
        
        # If Cache Hit, Direct Update (Skip GET)
        if cached_entry:
            cmd_id = cached_entry['id']
            try:
                # 2. Update to Status + Timestamp
                timestamp = int(time.time() * 1000)
                patch_url = f"{FIREBASE_DB_URL}/cihaz_komutlari/{firebase_id}/{cmd_id}.json"
                
                status_to_write = status
                if actual_val == 255: status_to_write = 'BASARISIZ'
                
                requests.patch(patch_url, json={
                    "durum": status_to_write,
                    "tamamlanma_timestamp": timestamp
                })
                print(f"Command {cmd_id} marked {status_to_write} (FAST PATCH)")
                
                # Cleanup Cache ONLY on Success (or Failure)
                # But allow re-entry if packet is duplicated? No, idempotency is fine.
                # Remove to prevent future stale hits for this specific command
                if node_id in active_cmd_cache and active_cmd_cache[node_id]['id'] == cmd_id:
                     del active_cmd_cache[node_id]
                     
                return # DONE
            except Exception as e:
                print(f"Fast Patch Failed: {e}, falling back to slow sync...")

        # --- SLOW PATH (Fallback) ---
        # 1. Get last commands (Increased limit to 3 to avoid missing it)
        url = f"{FIREBASE_DB_URL}/cihaz_komutlari/{firebase_id}.json?orderBy=\"$key\"&limitToLast=3"
        response = requests.get(url)
        
        if response.status_code == 200 and response.text != 'null':
            cmds = response.json()
            if cmds:
                for cmd_id, cmd_data in cmds.items():
                    try:
                        current_status = cmd_data.get('durum', '')
                        cmd_type = cmd_data.get('cmd')
                        
                        if current_status in ['BEKLIYOR', 'ILETILDI']:
                            print(f"Sync Checking: {cmd_id} ({cmd_type}) vs ActVal: {actual_val}")
                            
                            # --- VERIFICATION ---
                            # If we have an actual value (Actuator Feedback), Check it!
                            if actual_val is not None and cmd_type == 'set':
                                target_val = int(cmd_data.get('val', -1))
                                if actual_val == 255:
                                    print(f"CMD ERROR (255) from Node. Marking as BASARISIZ.")
                                    status = 'BASARISIZ'
                                elif target_val != -1 and target_val != actual_val:
                                    # --- STALE ACK PROTECTION (REST) ---
                                    cmd_ts = float(cmd_data.get('timestamp', 0)) / 1000.0
                                    elapsed = time.time() - cmd_ts
                                    if elapsed < 3.0:
                                        print(f"CMD MISMATCH (Allocated): Exp {target_val}, Got {actual_val}. Ignoring STALE ACK ({elapsed:.1f}s).")
                                        continue # Ignore this packet (using continue in loop)
                                    else:
                                        print(f"CMD MISMATCH (Final): Exp {target_val}, Got {actual_val}. Marking BASARISIZ.")
                                        status = 'BASARISIZ'
                                        # continue # OLD: Deadlock risk
                            
                            # 2. Update to Status + Timestamp
                            timestamp = int(time.time() * 1000)
                            patch_url = f"{FIREBASE_DB_URL}/cihaz_komutlari/{firebase_id}/{cmd_id}.json"
                            requests.patch(patch_url, json={
                                'durum': status, 
                                'tamamlanma_timestamp': timestamp,
                                'son_guncelleme': timestamp
                            })
                            print(f"Updated Firebase (REST): {firebase_id}")

                            # 3. Clear from Cache (Completed)
                            if node_id and node_id in active_cmd_cache:
                                if active_cmd_cache[node_id]['id'] == cmd_id:
                                    del active_cmd_cache[node_id]
                                    
                    except Exception as inner_e:
                        print(f"Error syncing cmd {cmd_id}: {inner_e}")
                        continue
                        
    except Exception as e:
        print(f"REST Cmd Sync Error: {e}")

# --- Global Client for Thread Access ---
mqtt_client_instance = None
known_devices = set()
processed_cmd_ids = set()
active_cmd_cache = {} # Cache for fast ACK: {node_id_hex: cmd_id}

# --- Monotonic Command Tracking ---
from collections import defaultdict
BRIDGE_START_TIME = int(time.time() * 1000)
# Default: Ignore anything older than Bridge Startup
last_cmd_times = defaultdict(lambda: BRIDGE_START_TIME)

# --- Cache Init ---
def init_device_cache():
    global known_devices
    try:
        url = f"{FIREBASE_DB_URL}/cihazlar_anlik.json?shallow=true"
        resp = requests.get(url)
        if resp.status_code == 200 and resp.json():
            keys = resp.json().keys()
            known_devices = set(keys)
            print(f"Loaded {len(known_devices)} known devices.")
    except Exception as e:
        print(f"Cache Init Error: {e}")

# --- Helper: Send Hex Downlink ---
def send_downlink(client, target_id, hex_payload):
    if not hex_payload or not target_id: return
    
    gateway_payload = { "target": target_id, "data": hex_payload }
    compact_json = json.dumps(gateway_payload, separators=(',', ':'))
    
    if client and client.is_connected():
        client.publish("inn/downlink", compact_json)
        print(f"Forwarded to LoRa: {compact_json}")
        return True
    else:
        print("MQTT Not Connected. Dropping Command.")
        return False

# --- Helper: Process REST Command ---
def process_firebase_cmd_rest(cmd_data):
    try:
        print(f"New REST Command: {cmd_data}")
        target_node = cmd_data.get('target_node', '')
        
        # Strip common prefixes (gateway_, cihaz_) for Gateway compatibility
        if target_node.startswith('gateway_'):
            target_node = target_node.replace('gateway_', '')
        elif target_node.startswith('cihaz_'):
            # cihaz_ID_CH format -> extract ID
            parts = target_node.split('_')
            if len(parts) >= 2:
                target_node = parts[1]
        
        channel = int(cmd_data.get('channel', 0))
        cmd_type = cmd_data.get('cmd')
        val = int(cmd_data.get('val', 0))
        cmd_id = cmd_data.get('komut_id')
        device_key = cmd_data.get('device_key')
        
        cmd_ts = int(cmd_data.get('timestamp', 0))
        now_ms = int(time.time() * 1000)
        
        # Deduplication (Session-based)
        if cmd_id in processed_cmd_ids:
             print(f"Skipping Duplicate Command {cmd_id}")
             return
        processed_cmd_ids.add(cmd_id)
        
        # Cleanup Cache (Optional: Limit size)
        if len(processed_cmd_ids) > 1000:
             processed_cmd_ids.pop()

        # Expiration Check (60 seconds)
        # Monotonic & Startup Check
        # If command is older than last executed command OR older than startup
        # last_processed = last_cmd_times[target_node]
        
        # DEBUG LOG
        # print(f"CMD Check: {cmd_id} TS:{cmd_ts} Last:{last_processed} Sys:{BRIDGE_START_TIME}")

        # Relaxed Check: Allow if TS is same (rapid fire) but new ID. 
        # Only block if STRICTLY older.
        # if cmd_ts < last_processed:
        #      print(f"Skipping Stale/Zombie Command {cmd_id} (TS: {cmd_ts} < {last_processed})")
        #      # Optional: Mark as skipped in DB to clean up
        #      update_url = f"{FIREBASE_DB_URL}/cihaz_komutlari/{device_key}/{cmd_id}.json"
        #      requests.patch(update_url, json={'durum': 'ATLANDI_ESKI'})
        #      return
        
        # Valid Command -> Update Tracker
        # last_cmd_times[target_node] = cmd_ts
        
        # --- CACHE FOR ACK SPEEDUP ---
        if target_node:
            active_cmd_cache[target_node.upper()] = {
                'id': cmd_id,
                'channel': int(channel),
                'val': int(val) if cmd_type == 'set' else None,
                'ts': time.time() # Timestamp for Stale ACK protection
            }
            print(f"[CACHE] Stored pending cmd for {target_node}: {cmd_id} (Ch:{channel}, Val:{val})")

        hex_payload = ""
        
        aksiyon = cmd_data.get('aksiyon', '')
        
        if cmd_type == 'set':
             hex_payload = f"F2{channel:02X}{val:02X}"
        elif cmd_type == 'reset' or aksiyon == 'RESET':
             hex_payload = "FF"
        elif aksiyon == 'FACTORY_RESET':
             hex_payload = "FE"
        elif cmd_type == 'config' or aksiyon == 'CONFIG':
             # Pack: [F1] [CH] [TYPE] [PIN] [00] [INTERVAL]
             pin = int(cmd_data.get('pin', 0))
             ctype = int(cmd_data.get('type', 0))
             interval = int(cmd_data.get('interval', 10))
             
             # Derive Pin Mode: Prefer explicit 'pin_mode', else infer from Type
             if 'pin_mode' in cmd_data:
                 pin_mode = int(cmd_data['pin_mode'])
                 # Override: Type 2 (Output) with pin_mode=0 (Auto) -> force OUTPUT
                 if pin_mode == 0 and ctype == 2:
                     pin_mode = 1
             else:
                 # Type 2 (Relay/Output) -> Mode 1 (OUTPUT)
                 # Others -> Mode 0 (INPUT)
                 pin_mode = 1 if ctype == 2 else 0
             
             # Ensure byte limits
             interval = max(0, min(255, interval))
             hex_payload = f"F1{channel:02X}{ctype:02X}{pin:02X}{pin_mode:02X}{interval:02X}"
        
        if hex_payload and mqtt_client_instance:
            success = send_downlink(mqtt_client_instance, target_node, hex_payload)
            if success:
                # Update Status via REST
                 update_url = f"{FIREBASE_DB_URL}/cihaz_komutlari/{device_key}/{cmd_id}.json"
                 requests.patch(update_url, json={
                     'durum': 'ILETILDI',
                     'son_guncelleme': int(time.time() * 1000)
                 })
                 print(f"Command {cmd_id} marked as ILETILDI")
                 return True
                 
    except Exception as e:
        print(f"Process REST Cmd Error: {e}")
    return False

# --- Firebase Polling (REST) ---
def poll_firebase_commands_rest():
    if not FIREBASE_DB_URL: return
    
    print("Starting REST Polling for Commands...")
    url = f"{FIREBASE_DB_URL}/cihaz_komutlari.json"
    
    retry_cache = {} # Local Cache for Retries {cmd_id: last_try_time}
    
    while True:
        try:
            time.sleep(0.1) # Poll every 0.1 seconds (Instant)
            response = requests.get(url)
            if response.status_code != 200: 
                time.sleep(2)
                continue
            
            data = response.json()
            if not data: 
                time.sleep(0.2)
                continue
            
            # Priority Queue: Collect ALL pending commands first
            priority_cmds = []
            
            for device_id, commands in data.items():
                if not isinstance(commands, dict): continue
                
                for cmd_id, cmd_data in commands.items():
                    status = cmd_data.get('durum')
                    if status == 'BEKLIYOR':
                        cmd_data['komut_id'] = cmd_id
                        cmd_data['device_key'] = device_id
                        priority_cmds.append(cmd_data)
            
            # Sort by Timestamp to preserve order
            priority_cmds.sort(key=lambda x: x.get('timestamp', 0))
            
            if priority_cmds:
                print(f"Found {len(priority_cmds)} Priority Commands. Executing IMMEDIATELY.")
                for cmd in priority_cmds:
                    process_firebase_cmd_rest(cmd)
                    # Small throttle between commands to prevent packet collision (not 1.5s, but 0.5s for burst)
                    time.sleep(0.5)
            
            # Skip the rest of the logic (Retry/Cleanup) for this cycle if we found priority work
            # This ensures we don't waste time on maintenance tasks while commands are waiting
            if priority_cmds:
                continue

            # --- Secondary Low-Priority Pass (Retries & Cleanup) ---
            # Only runs if no new commands were processed
            # (Original Logic kept here if needed, or simplified)
                
                        
        except Exception as e:
            print(f"Polling Error: {e}")
            time.sleep(0.5) # Fast retry on error

# --- Firebase Listener (SDK - Placeholder) ---

# --- Firebase SSE Streaming (REAL-TIME) ---
def listen_firebase_commands_sse():
    if not FIREBASE_DB_URL: return
    print("Starting Firebase SSE Stream for Commands (Real-Time)...")
    url = f"{FIREBASE_DB_URL}/cihaz_komutlari.json"
    
    while True:
        try:
            # Open SSE Connection
            headers = {'Accept': 'text/event-stream'}
            response = requests.get(url, stream=True, headers=headers, timeout=30)
            
            if response.status_code != 200:
                print(f"SSE Connection Failed: {response.status_code}")
                time.sleep(5)
                continue
                
            print("SSE Stream Connected. Listening...")
            
            for line in response.iter_lines():
                if not line: continue
                
                decoded_line = line.decode('utf-8')
                
                # Parse 'event: put' or 'event: patch'
                if decoded_line.startswith('event: '):
                    continue
                
                if decoded_line.startswith('data: '):
                    try:
                        json_str = decoded_line[6:]
                        if json_str == 'null': continue
                        
                        data = json.loads(json_str)
                        print(f"SSE DATA: {data}") # DEBUG LOG
                        path = data.get('path', '/')
                        payload = data.get('data')
                        
                        if not payload: continue
                        
                        # Case 1: Initial Load or Root Update (path="/")
                        if path == '/':
                            if isinstance(payload, dict):
                                for dev_id, cmds in payload.items():
                                    if isinstance(cmds, dict):
                                        for cmd_id, cmd in cmds.items():
                                            if cmd.get('durum') == 'BEKLIYOR':
                                                cmd['komut_id'] = cmd_id
                                                cmd['target_node'] = dev_id # Helper
                                                process_firebase_cmd_rest(cmd)
                        
                        # Case 2: Specific Device Update (path="/cihaz_ID")
                        elif path.count('/') == 1:
                            dev_id = path.strip('/')
                            if isinstance(payload, dict):
                                for cmd_id, cmd in payload.items():
                                    if cmd.get('durum') == 'BEKLIYOR':
                                        cmd['komut_id'] = cmd_id
                                        cmd['target_node'] = dev_id
                                        process_firebase_cmd_rest(cmd)

                        # Case 3: Specific Command Update (path="/cihaz_ID/cmd_ID")
                        elif path.count('/') == 2:
                            parts = path.strip('/').split('/')
                            dev_id = parts[0]
                            cmd_id = parts[1]
                            
                            if isinstance(payload, dict) and payload.get('durum') == 'BEKLIYOR':
                                payload['komut_id'] = cmd_id
                                payload['target_node'] = dev_id
                                process_firebase_cmd_rest(payload)
                                
                    except Exception as e:
                        print(f"SSE Parse Error: {e}")
                        
        except Exception as e:
            print(f"SSE Stream Error: {e}")
            time.sleep(2) # Reconnect delay

def firebase_command_listener(event):
    pass 

# --- Helper: System Log (App Visualization via MQTT) ---
def log_system_event(seviye, mesaj, kaynak="Bridge"):
    t_str = time.strftime("%H:%M:%S")
    log_str = f"[{t_str}] [{seviye}] {mesaj}"
    if mqtt_client_instance and mqtt_client_instance.is_connected():
        mqtt_client_instance.publish("inn/monitor", log_str)

# --- Core Logic Refactored (Process Decrypted JSON) ---
def process_uplink_json(data):
    try:
        device_id = data.get('id', 'UNKNOWN')
        rssi = data.get('rssi', 0)
        
        if 'raw' in data:
            raw_hex = data['raw']
            try:
                payload_bytes = bytes.fromhex(raw_hex)
            except ValueError: return

            if len(payload_bytes) < 2: return

            channel_id = payload_bytes[0]
            data_type = payload_bytes[1]
            
            firebase_id = f"cihaz_{device_id}_{channel_id:02d}"
            update_data = {}
            timestamp = int(time.time() * 1000)
            
            # Auto-Discovery: Inject Defaults if New
            if firebase_id not in known_devices:
                print(f"New Device Discovered: {firebase_id}")
                known_devices.add(firebase_id)
                # Infer Sensor Type ID
                inferred_type = 2 if data_type == 0x02 else 1
                
                update_data.update({
                     'ad': f"Otomatik Cihaz {channel_id}", 
                     'lokasyon': 'Otomatik',
                     'parent_node': device_id,
                     'channel': channel_id,
                     'pin': channel_id, # Default Heuristic
                     'sensor_type': inferred_type,
                     'tip': 'ROLE' if data_type == 0x02 else 'SENS_GENERIC',
                     'durum': 'YENI'
                })
            
            if data_type == 0x01: # SENSOR
                if len(payload_bytes) >= 4:
                    val = int.from_bytes(payload_bytes[2:4], 'little', signed=True)
                    update_data.update({
                        "deger_birincil": val, 
                        "is_online": True,
                        "rssi": rssi,
                        "son_guncelleme": timestamp
                    })
                    print(f"Sensor Data {firebase_id}: {val}")
            
            elif data_type == 0x02: # ACTUATOR
                if len(payload_bytes) >= 3:
                    val = payload_bytes[2]
                    
                    durum_str = "KAPALI"
                    cmd_status = "TAMAMLANDI"
                    
                    if val == 1:
                        durum_str = "ACIK"
                    elif val == 255: # ERROR CODE
                        durum_str = "HATA"
                        cmd_status = "BASARISIZ"
                        
                    update_data.update({
                        "deger_birincil": val, 
                        "durum": durum_str,
                        "is_online": True,
                        "rssi": rssi,
                        "son_guncelleme": timestamp
                    })

                    
                    # --- SYNC COMMAND STATUS (UI FEEDBACK) ---
                    try:
                        # Primary: Try firebase_id (cihaz_NODE_CH)
                        sync_command_status_rest(firebase_id, cmd_status, val)
                        
                        # Fallback: Also try Node ID path (App uses widget.cihazId which is the full device ID)
                        # But App writes to cihaz_komutlari/{cihazId} where cihazId could be the device ID
                        # So we also check under the device_id path
                        sync_command_status_rest(device_id, cmd_status, val)
                    except Exception as e:
                        print(f"Cmd Sync Error: {e}")

            elif data_type == 0xF1: # CONFIG ACK
                 print(f"Config ACK for {firebase_id}")
                 # Mark Config Command as Complete
                 try:
                     c_url = f"{FIREBASE_DB_URL}/cihaz_komutlari/{firebase_id}.json"
                     resp = requests.get(c_url)
                     if resp.status_code == 200 and resp.json():
                         cmds = resp.json()
                         for cid, cdata in cmds.items():
                             if cdata.get('cmd') == 'config' and cdata.get('durum') in ['BEKLIYOR', 'ILETILDI']:
                                 requests.patch(f"{c_url.replace('.json', '')}/{cid}.json", 
                                     json={'durum': 'TAMAMLANDI', 'tamamlanma_timestamp': timestamp})
                                 print(f"Config Command {cid} Completed")
                 except Exception as e: print(f"Config ACK Error: {e}")

            if update_data:
                if firebase_admin._apps:
                    ref = db.reference(f'cihazlar_anlik/{firebase_id}')
                    ref.update(update_data)
                else:
                    update_firebase_rest(firebase_id, update_data)

    except Exception as e:
        print(f"Process Logic Error: {e}")

# --- MQTT Callbacks ---
def on_connect(client, userdata, flags, rc):
    msg = f"Connected to MQTT Broker (RC: {rc})"
    print(msg)
    # Subscribe to BOTH (Migration Phase)
    client.subscribe(MQTT_TOPIC_BINARY) 
    client.subscribe(MQTT_TOPIC_JSON)
    client.subscribe("inn/alive") # Auto-Discovery Topic
    client.subscribe("inn/cmd") # Direct Command Topic
    log_system_event("BILGI", msg)

def on_message(client, userdata, msg):
    try:
        topic = msg.topic
        payload_str = msg.payload.decode('utf-8')

        # --- PATH X: DIRECT COMMAND (Priority) ---
        if topic == "inn/cmd":
             try:
                 print(f"[DIRECT] Received Command via MQTT: {payload_str}")
                 cmd_data = json.loads(payload_str)
                 
                 # Process immediately (Priority)
                 process_firebase_cmd_rest(cmd_data)
                 # No need to return, just finish handling
                 return
             except Exception as e:
                 print(f"Direct Cmd Error: {e}")
                 return
        
        # --- PATH 0: GATEWAY HEARTBEAT (Auto-Discovery) ---
        if topic == "inn/alive":
             # Format: ALIVE ID:9540C2F IP:192.168.1.142
             import re
             match = re.search(r"ID:([0-9A-Fa-f]+)", payload_str)
             if match:
                 gw_id = match.group(1)
                 firebase_id = f"gateway_{gw_id}"
                 
                 if firebase_id not in known_devices:
                     print(f"New Gateway Discovered: {firebase_id}")
                     known_devices.add(firebase_id)
                     
                     update_data = {
                         "ad": f"Heltec Gateway ({gw_id[-4:]})",
                         "durum": "ON",
                         "is_online": True,
                         "tip": "GATEWAY", 
                         "ip": payload_str.split("IP:")[-1].replace(")", "").strip(),
                         "son_guncelleme": int(time.time() * 1000)
                     }
                     # update_firebase_rest(firebase_id, update_data)
                 else:
                     # Just update timestamp/IP for existing
                     pass
                     # update_firebase_rest(firebase_id, {
                     #    "is_online": True,
                     #    "son_guncelleme": int(time.time() * 1000)
                     # })
             return
        
        # --- PATH 1: BINARY UPLINK (New) ---
        if topic == MQTT_TOPIC_BINARY:
            print(f"[BIN] Received {len(payload_str)} char hex")
            parsed = parse_mesh_packet(payload_str)
            if parsed:
                # Construct JSON for App Compatibility
                json_node = {
                    "id": parsed['sender_id'],
                    "raw": parsed['payload_hex'],
                    "rssi": -50 # Dummy RSSI (Gateway pass-through doesn't send it yet)
                }
                json_str = json.dumps(json_node)
                
                # REPUBLISH as JSON for App & Self-Processing
                client.publish(MQTT_TOPIC_JSON, json_str)
                print(f"[BRIDGE] Repositing to {MQTT_TOPIC_JSON}: {json_str}")
                
                # Also process immediately? No, let the loop catch the republished msg 
                # OR process it right here to save RTT. Let's process direct.
                process_uplink_json(json_node)
            return

        # --- PATH 2: JSON UPLINK (Legacy/Republished) ---
        if topic == MQTT_TOPIC_JSON:
             # Prevent Loops if we are the one who published it (optional check via flag)
             # But simplistic processing is fine.
             try:
                data = json.loads(payload_str)
                process_uplink_json(data)
             except: pass
            
    except Exception as e:
        print(f"Error processing message: {e}")

# --- Main Loop ---
def main():
    init_device_cache() # Load existing devices to prevent overwriting names
    global mqtt_client_instance
    mqtt_client_instance = mqtt.Client()
    if MQTT_PORT == 8883:
        mqtt_client_instance.tls_set()
    
    if MQTT_USER and MQTT_PASS:
        mqtt_client_instance.username_pw_set(MQTT_USER.strip(), MQTT_PASS.strip())
        
    mqtt_client_instance.on_connect = on_connect
    mqtt_client_instance.on_message = on_message

    print(f"Connecting to {MQTT_BROKER}:{MQTT_PORT}...")
    
    try:
        mqtt_client_instance.connect(MQTT_BROKER, MQTT_PORT, 60)
        
        # Decide Deployment Mode: SDK vs REST Polling
        if firebase_admin._apps and FIREBASE_DB_URL:
            # SDK Mode
            print("Mode: Firebase Admin SDK (Streaming Listener)")
            t_cmd = threading.Thread(target=lambda: db.reference('cihaz_komutlari').listen(firebase_command_listener), daemon=True)
            t_cmd.start()
        elif FIREBASE_DB_URL:
            # REST Mode (Reverted to Polling for Stability)
            print("Mode: REST API (Polling)")
            # Start REST Command Poller
            t_cmd = threading.Thread(target=poll_firebase_commands_rest, daemon=True)
            t_cmd.start()
            
            # SSE Disabled for now
            # print("Mode: REST API (Real-Time SSE Streaming)")
            # t_cmd = threading.Thread(target=listen_firebase_commands_sse, daemon=True)
            # t_cmd.start()
        else:
            print("Warning: Firebase Config Missing. Bridge acting as MQTT Logger only.")
            
        mqtt_client_instance.loop_forever()
        
    except Exception as e:
        print(f"Connection Failed: {e}")

if __name__ == "__main__":
    main()
