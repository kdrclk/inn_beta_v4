
import paho.mqtt.client as mqtt
import time
import json
import threading

# --- Credentials ---
mqtt_server = "ea1e6dd1ad7243e19048dd1d61caf72b.s2.eu.hivemq.cloud"
mqtt_port = 8883
mqtt_user = "mqtt_usr1"
mqtt_pass = "WGFqFL4MtQnX5"

TARGET_NODE = "D3723DA2"
CMD_PAYLOAD = "F20101" # Set Ch1 to 1 (Example)
TOPIC_DOWN = "inn/downlink"
TOPIC_UP = "inn/uplink"

ack_received = False

def on_connect(client, userdata, flags, rc):
    print(f"Connected to MQTT: {rc}")
    client.subscribe(TOPIC_UP)

def on_message(client, userdata, msg):
    global ack_received
    payload_str = msg.payload.decode()
    try:
        data = json.loads(payload_str)
        # Check if ID matches Node and it's an ACK (We assume Gateway forwards raw hex)
        # ACK Packet structure: [CMD_TYPE] [STATUS]
        # So "F201" means ACK for CMD F2, Status 01
        if data.get("id") == TARGET_NODE and "raw" in data:
            raw = data["raw"]
            # Check if it echoes our command type
            cmd_type = CMD_PAYLOAD[0:2] # "F2"
            if raw.startswith(cmd_type): 
                print(f"[ACK] CONFIRMED! Node {TARGET_NODE} executed {cmd_type}")
                ack_received = True
    except:
        pass

client = mqtt.Client()
client.username_pw_set(mqtt_user, mqtt_pass)
client.tls_set()
client.on_connect = on_connect
client.on_message = on_message

client.connect(mqtt_server, mqtt_port, 60)

# Start MQTT Loop in a thread so we can block on main thread
client.loop_start()

time.sleep(1)

# --- RETRY LOOP ---
for i in range(1, 6):
    if ack_received:
        break
        
    print(f"[Attempt {i}/5] Sending Command...")
    # Wrap in Gateway JSON
    gw_payload = f'{{"target":"{TARGET_NODE}","data":"{CMD_PAYLOAD}"}}'
    client.publish(TOPIC_DOWN, gw_payload)
    
    # Wait for ACK
    for _ in range(50): # Wait 5 seconds (50 * 0.1)
        if ack_received:
            break
        time.sleep(0.1)

if ack_received:
    print("SUCCESS: Transaction Complete.")
else:
    print("FAILURE: No ACK received after 5 attempts.")

client.loop_stop()
client.disconnect()
