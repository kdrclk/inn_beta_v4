import paho.mqtt.client as mqtt
import time

# --- Credentials ---
mqtt_server = "ea1e6dd1ad7243e19048dd1d61caf72b.s2.eu.hivemq.cloud"
mqtt_port = 8883
mqtt_user = "mqtt_usr1"
mqtt_pass = "WGFqFL4MtQnX5"

def on_connect(client, userdata, flags, rc):
    print(f"Connected to MQTT: {rc}")
    
    # --- DIRECT INJECTION (BURST MODE) ---
    # Target: D3723DA2
    # Payload: Config Pin 1
    payload = '{"target":"D3723DA2","data":"F101030100"}'
    
    topic = "inn/downlink"
    
    print(f"--- STARTING BURST (5x) to {topic} ---")
    for i in range(5):
        client.publish(topic, payload)
        print(f"[{i+1}/5] SENT: {payload}")
        time.sleep(2) # Wait 2s between shots to hit Rx windows
    
    print("--- BURST COMPLETE ---")
    
    time.sleep(1)
    client.disconnect()

client = mqtt.Client()
client.username_pw_set(mqtt_user, mqtt_pass)
client.tls_set()
client.on_connect = on_connect

client.connect(mqtt_server, mqtt_port, 60)
client.loop_forever()
