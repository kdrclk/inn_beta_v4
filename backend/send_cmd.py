
import paho.mqtt.client as mqtt
import json
import time

# --- Credentials ---
mqtt_server = "ea1e6dd1ad7243e19048dd1d61caf72b.s2.eu.hivemq.cloud"
mqtt_port = 8883
mqtt_user = "mqtt_usr1"
mqtt_pass = "WGFqFL4MtQnX5"

def on_connect(client, userdata, flags, rc):
    print(f"Connected to MQTT: {rc}")
    
    # --- COMMAND TO SEND ---
    cmd = {
      "target": "D3723DA2", 
      "cmd": "config",
      "ch": 1,
      "type": 3,  # Analog
      "pin": 34,
      "mode": 0   # Input
    }
    
    topic = "inn/cmd"
    payload = json.dumps(cmd)
    
    client.publish(topic, payload)
    print(f"SENT to {topic}: {payload}")
    
    time.sleep(1)
    client.disconnect()

client = mqtt.Client()
client.username_pw_set(mqtt_user, mqtt_pass)
client.tls_set() # Enable SSL
client.on_connect = on_connect

client.connect(mqtt_server, mqtt_port, 60)
client.loop_forever()
