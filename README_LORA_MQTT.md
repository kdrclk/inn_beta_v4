# LoRa & MQTT Integration Setup Guide (Custom Industrial Mesh)

This guide explains how to set up the **Custom Industrial Mesh Protocol** on Heltec V3 devices.

## 1. Embedded Firmware (Heltec WiFi LoRa 32 V3)

### A. Protocol Overview
- **Type:** Smart Mesh (Flooding with TTL & PacketID).
- **Security:** AES-128 (Hardware Accelerated).
- **Packet:** Binary (Byte-Aligned) for maximum speed.

### B. LoRa Node (`embedded/lora_node/`)
1.  Open `lora_node.ino`.
2.  **Important:** Ensure `DEVICE_ID` is unique for each node (e.g., 0x01, 0x02).
3.  Upload to your End Nodes.
4.  **Function:** Reads sensors, encrypts data, and sends it to the Mesh.

### C. LoRa Gateway (`embedded/lora_gateway/`)
1.  Open `lora_gateway.ino`.
2.  Edit WiFi and MQTT credentials.
3.  Upload to your Gateway device (ID: 0x00).
4.  **Function:** Receives Mesh packets, decrypts them, and publishes JSON to HiveMQ.

## 2. Firmware Upload Guide (Arduino IDE)

### Prerequisites
1.  **Install Arduino IDE:** [Download Here](https://www.arduino.cc/en/software).
2.  **Install Heltec Board Support:**
    - Preferences -> Additional Board Manager URLs: `https://github.com/Heltec-Aaron-Lee/WiFi_Kit_series/releases/download/0.0.9/package_heltec_esp32_index.json`
    - Tools -> Board -> Boards Manager -> Search "Heltec ESP32" -> Install.
3.  **Install Libraries (Sketch -> Include Library -> Manage Libraries):**
    - `PubSubClient` (by Nick O'Leary)
    - `Heltec ESP32 Dev-Boards` (Built-in, select board correctly)
    - *Note:* `mbedtls` and `WiFi` are included in the ESP32 core.

### Upload Steps
1.  **Select Board:** Tools -> Board -> Heltec ESP32 Arduino -> **WiFi LoRa 32(V3)**.
2.  **Select Port:** Tools -> Port -> (Select your COM port).
3.  **Open Sketch:** Open `embedded/lora_node/lora_node.ino`.
4.  **Upload:** Click the Arrow icon (->).
5.  **Repeat** for `lora_gateway.ino` on the second device.

## 3. Alternative: VS Code (PlatformIO)
If you prefer VS Code, I have added `platformio.ini` configuration files.
1.  Install **PlatformIO IDE** extension in VS Code.
2.  Open the `embedded/lora_node` folder (File -> Open Folder).
3.  Click the **PlatformIO Alien Icon** on the left bar -> **Project Tasks** -> **Upload**.
4.  Repeat for `embedded/lora_gateway`.

## 4. Backend Bridge (Python/Docker)

### A. Configuration
1.  Create a `.env` file in the `backend/` folder:
    ```env
    MQTT_HOST=your-cluster.hivemq.cloud
    MQTT_PORT=8883
    MQTT_USER=your_user
    MQTT_PASS=your_password
    FIREBASE_DB_URL=https://your-project.firebaseio.com/
    ```
2.  Place your Firebase Service Account JSON file in `backend/` and name it `firebase-service-account.json`.

### B. Running Locally
```bash
cd backend
pip install -r requirements.txt
python bridge.py
```

### C. Deploying to Cloud (Docker)
This project is ready for **Fly.io** or **Render**.
1.  **Fly.io:**
    - `fly launch` (Detects Dockerfile)
    - Set secrets: `fly secrets set MQTT_PASS=...`
2.  **Render:**
    - New Web Service -> From Docker
    - Add Environment Variables.

## 3. Verification
- **Node:** Serial Monitor shows "Sending: {...}".
- **Gateway:** Serial Monitor shows "Received LoRa Packet..." and "Published to MQTT".
- **Bridge:** Console shows "Received: ..." and "Updated Firebase".
- **App:** Dashboard updates instantly with new values.
