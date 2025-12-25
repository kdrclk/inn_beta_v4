
import paho.mqtt.client as mqtt
import time

# --- Credentials ---
mqtt_server = "ea1e6dd1ad7243e19048dd1d61caf72b.s2.eu.hivemq.cloud"
mqtt_port = 8883
mqtt_user = "mqtt_usr1"
mqtt_pass = "WGFqFL4MtQnX5"

def on_connect(client, userdata, flags, rc):
    print(f"Connected to MQTT: {rc}")
    
    # --- RESET COMMAND (0xFF) ---
    # Direct Injection to Gateway to avoid any bridge parsing issues
    payload = '{"target":"74087F1E","data":"FF"}' 
    
    topic = "inn/downlink"
    client.publish(topic, payload)
    print(f"SENT RESET to {topic}: {payload}")
    
    time.sleep(1)
    client.disconnect()

client = mqtt.Client()
client.username_pw_set(mqtt_user, mqtt_pass)
client.tls_set()
client.on_connect = on_connect

client.connect(mqtt_server, mqtt_port, 60)
client.loop_forever()
