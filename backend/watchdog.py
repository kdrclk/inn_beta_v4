import os
import time
import requests
from dotenv import load_dotenv

# Load environment variables
load_dotenv()

FIREBASE_DB_URL = os.getenv("FIREBASE_DB_URL")

# --- Watchdog (Online/Offline Monitor) ---
def monitor_device_status():
    if not FIREBASE_DB_URL:
        print("Error: FIREBASE_DB_URL not set in .env")
        return

    print("Starting Watchdog Service...")
    print(" - Mode: REST API (Polling)")
    print(" - Interval: 40 seconds")
    print(" - Logic: If 'son_guncelleme' > 40s ago -> Set is_online=False")
    
    url = f"{FIREBASE_DB_URL}/cihazlar_anlik.json"
    
    while True:
        try:
            # Check every 40 seconds
            time.sleep(40) 
            
            response = requests.get(url)
            if response.status_code != 200: continue
            
            data = response.json()
            if not data: continue
            
            now_ms = int(time.time() * 1000)
            
            for device_id, device_data in data.items():
                if not isinstance(device_data, dict): continue
                
                is_online = device_data.get('is_online', False)
                last_seen = device_data.get('son_guncelleme', 0)
                
                # Check Timeout (40000ms)
                if is_online and (now_ms - last_seen > 40000):
                    print(f"Device Offline: {device_id} (Last seen: {now_ms - last_seen}ms ago)")
                    
                    # Update status to Offline
                    update_url = f"{FIREBASE_DB_URL}/cihazlar_anlik/{device_id}.json"
                    requests.patch(update_url, json={
                        'is_online': False
                    })
                    
        except Exception as e:
             print(f"Watchdog Error: {e}")
             time.sleep(5) # Wait a bit before retrying on error

if __name__ == "__main__":
    monitor_device_status()
