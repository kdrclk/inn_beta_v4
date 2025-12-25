import requests
import time
import json
import os
from dotenv import load_dotenv

load_dotenv(dotenv_path="backend/.env")
FIREBASE_DB_URL = os.getenv("FIREBASE_DB_URL")
DEVICE_ID = "5C3B00AB"
PIN = 35

def send_cmd(aksiyon, val):
    url = f"{FIREBASE_DB_URL}/cihaz_komutlari/{DEVICE_ID}.json"
    timestamp = int(time.time() * 1000)
    cmd_data = {
        "aksiyon": aksiyon,
        "channel": PIN,
        "cmd": "set",
        "durum": "BEKLIYOR",
        "gonderen_uid": "TRAFFIC_TESTER",
        "target_node": DEVICE_ID,
        "timestamp": timestamp,
        "val": val,
        "pin": PIN
    }
    resp = requests.post(url, json=cmd_data)
    print(f"[{time.strftime('%H:%M:%S')}] Sent {aksiyon} (Val: {val}) -> Resp: {resp.status_code}")

print("--- Starting Traffic Simulation (3s Interval) ---")
for i in range(4): # 4 Cycles = 8 Commands
    send_cmd("BASLAT", 1)
    time.sleep(3)
    send_cmd("DURDUR", 0)
    time.sleep(3)
print("--- Simulation Complete ---")
