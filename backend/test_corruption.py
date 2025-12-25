import os
import time
import json
import paho.mqtt.client as mqtt
from dotenv import load_dotenv

load_dotenv()

# --- Config ---
MQTT_BROKER = os.getenv("MQTT_HOST", "broker.hivemq.com")
MQTT_PORT = int(os.getenv("MQTT_PORT", 8883))
MQTT_USER = os.getenv("MQTT_USER")
MQTT_PASS = os.getenv("MQTT_PASS")
TOPIC_DOWNLINK = "inn/downlink"

# TARGET NODE ID (From user logs)
TARGET_NODE = "F91F76D4" 
# COMMAND: F2 (Set) 01 (Ch1) 00 (Value: OFF)
HEX_PAYLOAD = "F20100"

def on_connect(client, userdata, flags, rc):
    print(f"Connected to MQTT (RC: {rc})")

client = mqtt.Client()
client.username_pw_set(MQTT_USER, MQTT_PASS)
client.tls_set() # Secure connection
client.on_connect = on_connect

print(f"Connecting to {MQTT_BROKER}...")
client.connect(MQTT_BROKER, MQTT_PORT, 60)
client.loop_start()

try:
    while True:
        payload = {
            "target": TARGET_NODE,
            "data": HEX_PAYLOAD
        }
        json_payload = json.dumps(payload)
        client.publish(TOPIC_DOWNLINK, json_payload)
        print(f"SENT: {json_payload}")
        print("Waiting 5s...")
        time.sleep(5)

except KeyboardInterrupt:
    print("Stopped.")
    client.loop_stop()
    client.disconnect()
