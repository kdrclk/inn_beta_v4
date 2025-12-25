import requests
import json
import time

# URL from bridge.py
FIREBASE_DB_URL = "https://smart-garden-iot-default-rtdb.europe-west1.firebasedatabase.app"
GATEWAY_ID = "9540C2F0"

def inject_gateway():
    key = f"cihaz_{GATEWAY_ID}_99"
    # Inject a dummy device so the App discovers the NODE ID
    data = {
        "ad": "Gateway (Sistem)",
        "node_id": GATEWAY_ID,       # Common field
        "parentNodeId": GATEWAY_ID,  # Dart Model likely uses this
        "target_node": GATEWAY_ID,   # Python Bridge uses this
        "pin": 99,
        "channel": 99,
        "lokasyon": "Sistem",
        "sensor_type": 2, # Output
        "durum": "KAPALI",
        "is_online": True,
        "son_guncelleme": int(time.time() * 1000)
    }
    
    url = f"{FIREBASE_DB_URL}/cihazlar_anlik/{key}.json"
    print(f"Injecting {key} to {url}...")
    resp = requests.put(url, json=data)
    print(f"Status: {resp.status_code}")
    print(resp.text)
    print("\n[SUCCESS] Gateway ID injected into Firebase.")
    print("Restart your Flutter App to see '9540C2F0' in the Node List.")

if __name__ == "__main__":
    inject_gateway()
