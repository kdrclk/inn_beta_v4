import requests
import time
import json

# URL from user's env
FIREBASE_DB_URL = "https://inn-fb-default-rtdb.firebaseio.com"

def cleanup_stuck_commands():
    print("Fetching all commands...")
    url = f"{FIREBASE_DB_URL}/cihaz_komutlari.json"
    resp = requests.get(url)
    
    if resp.status_code != 200:
        print(f"Error fetching: {resp.status_code}")
        return

    data = resp.json()
    if not data:
        print("No commands found.")
        return

    deleted_count = 0
    now = time.time() * 1000

    for device_id, commands in data.items():
        if not isinstance(commands, dict): continue
        
        for cmd_id, cmd_data in commands.items():
            status = cmd_data.get('durum')
            ts = cmd_data.get('timestamp', 0)
            
            # Condition: BEKLIYOR and older than 30 seconds
            if status == 'BEKLIYOR' and (now - ts) > 30000:
                print(f"Deleting STUCK command: {device_id}/{cmd_id} (Type: {cmd_data.get('cmd')})")
                del_url = f"{FIREBASE_DB_URL}/cihaz_komutlari/{device_id}/{cmd_id}.json"
                requests.delete(del_url)
                deleted_count += 1
                
    print(f"Cleanup Complete. Deleted {deleted_count} stale commands.")

if __name__ == "__main__":
    cleanup_stuck_commands()
