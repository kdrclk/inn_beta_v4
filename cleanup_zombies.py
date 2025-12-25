import requests
import os
from dotenv import load_dotenv

load_dotenv(dotenv_path="backend/.env")
FIREBASE_DB_URL = os.getenv("FIREBASE_DB_URL")

zombies = [
    ("cihaz_003", "-OgRgVtnXEEWpf1-4_DV"),
    ("cihaz_002", "-OgRgYgiJijUjT0FyezT"),
    ("cihaz_001", "-OgRga6S-3DLFw4sBPH6"),
    ("None", "-OgRpOWgdH-_U5atFt5f") 
]

print("--- Cleaning Zombies ---")
for dev, cmd_id in zombies:
    url = f"{FIREBASE_DB_URL}/cihaz_komutlari/{dev}/{cmd_id}.json"
    resp = requests.delete(url)
    print(f"Deleting {dev}/{cmd_id} -> {resp.status_code}")
print("--- Done ---")
