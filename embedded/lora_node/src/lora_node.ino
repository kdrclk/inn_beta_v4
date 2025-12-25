/*
 * Custom Industrial Mesh Node Firmware (UNIVERSAL EDITION)
 * Platform: Heltec WiFi LoRa 32 V3
 * Features: Dynamic Provisioning, Remote Config, Multi-Driver Support,
 * Persistence
 */

#include "Arduino.h"
#include "LoRaWan_APP.h"
#include "mesh_protocol.h"
#include "oled/SSD1306Wire.h"
#include <Preferences.h>
#include <Wire.h>
#include <mbedtls/aes.h>
#include <set>
#include <vector>

// --- Configuration ---
uint32_t DEVICE_ID = 0;
#define RF_FREQUENCY 868000000
#define TX_OUTPUT_POWER 14
#define LORA_BANDWIDTH 0
#define LORA_SPREADING_FACTOR 7
#define LORA_CODINGRATE 1
#define LORA_PREAMBLE_LENGTH 8

// --- Pin Definitions ---
#define VEXT_PIN 36
#define OLED_RST 21
#define OLED_SDA 17
#define OLED_SCL 18

// --- Sensor Types ---
#define SENS_GPIO_IN 0x01
#define SENS_GPIO_OUT 0x02
#define SENS_ANALOG 0x03
#define SENS_4_20MA 0x04

// --- Security ---
const uint8_t AES_KEY[16] = {0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07,
                             0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F};

// --- Dynamic Config Structure ---
struct SensorConfig {
  uint8_t channel;
  uint8_t type;
  uint8_t pin;
  uint8_t pinModeVal; // 0=Input, 1=Output, 2=InputPullup
  uint8_t state;      // Last Known State (0/1)
  // Tracking for "Report on Change"
  uint8_t lastReportedState;
  uint32_t lastReportTime;
};

std::vector<SensorConfig> activeSensors;

// --- Globals ---
bool repeatingTestMode = false; // Toggle via CMD 0xF3
uint8_t myMaxHops = 5;          // Default Hops
SSD1306Wire factory_display(0x3c, OLED_SDA, OLED_SCL, OLED_RST,
                            GEOMETRY_128_64);
static RadioEvents_t RadioEvents;
bool lora_idle = true;
uint16_t currentPacketId = 0;
Preferences prefs;

// --- ACK State ---
volatile bool needAck = false;
uint8_t ackCmdType = 0;
bool pendingReboot = false;
bool needSave = false; // Async Save Flag

// --- Retry Queue Struct ---
struct TxItem {
  MeshPacket packet;
  size_t packetSize;
  uint32_t lastSent;
  uint8_t retries;
  bool requireAck; // NEW: Control Reliability
};
std::vector<TxItem> txQueue;

// --- Prototypes ---
void OnTxDone(void);
void OnRxDone(uint8_t *payload, uint16_t size, int16_t rssi, int8_t snr);
void sendMeshPacket(uint32_t target, uint8_t type, uint8_t *data, uint8_t len,
                    bool requireAck = true);
void encryptPayload(uint8_t *input, uint8_t *output, uint8_t len);
void decryptPayload(uint8_t *input, uint8_t *output, uint8_t len);
void saveConfigs();
void loadConfigs();
void processCommand(uint8_t *payload, uint8_t len);
void processTxQueue();

void setup() {
  Serial.begin(115200);
  pinMode(Vext, OUTPUT);
  digitalWrite(Vext, LOW);
  delay(100);

  Mcu.begin();

  // FIX: Match the namespace used in saveConfigs ("node_config")
  prefs.begin("node_config", false); // Open NVS
  DEVICE_ID = prefs.getUInt("dev_id", 0);
  myMaxHops = prefs.getUChar("hops", 5); // Load Hops
  Serial.printf("[INIT] Max Hops: %d\n", myMaxHops);
  if (DEVICE_ID == 0) {
    uint64_t chipid = ESP.getEfuseMac();
    DEVICE_ID = (uint32_t)(chipid >> 32);
    prefs.putUInt("dev_id", DEVICE_ID);
  }
  Serial.printf("Node ID: %08X\n", DEVICE_ID); // Added Print

  // 1. Load Existing Config
  loadConfigs();

  // 2. If Virgin (No Config), Inject Defaults
  // 2. If Virgin (No Config), do NOT inject defaults anymore
  if (activeSensors.empty()) {
    Serial.println("[INIT] No Config Found. Waiting for commands.");
    // activeSensors.push_back({1, SENS_GPIO_OUT, 35, 1, 0});
    // ... defaults removed
  } else {
    Serial.printf("[INIT] Loaded %d Sensors from NVS.\n", activeSensors.size());
  }

  prefs.end();

  // 3. Apply Pin Modes & Restore State
  for (auto &s : activeSensors) {
    if (s.pinModeVal == 1) {
      pinMode(s.pin, OUTPUT);
      digitalWrite(s.pin, s.state); // Restore Last State
      Serial.printf("[INIT] Pin %d Restored to %d\n", s.pin, s.state);
    } else if (s.pinModeVal == 2)
      pinMode(s.pin, INPUT_PULLUP);
    else
      pinMode(s.pin, INPUT);
  }

  factory_display.init();
  factory_display.setFont(ArialMT_Plain_10);
  factory_display.drawString(0, 0, "Universal Node");
  factory_display.display();

  RadioEvents.TxDone = OnTxDone;
  RadioEvents.RxDone = OnRxDone;
  Radio.Init(&RadioEvents);
  Radio.SetChannel(RF_FREQUENCY);
  Radio.SetTxConfig(MODEM_LORA, TX_OUTPUT_POWER, 0, LORA_BANDWIDTH,
                    LORA_SPREADING_FACTOR, LORA_CODINGRATE,
                    LORA_PREAMBLE_LENGTH, false, true, 0, 0, false, 3000);
  Radio.SetRxConfig(MODEM_LORA, LORA_BANDWIDTH, LORA_SPREADING_FACTOR,
                    LORA_CODINGRATE, 0, LORA_PREAMBLE_LENGTH, 0, false, 0, true,
                    0, 0, false, true);
  Radio.Rx(0);
}

void loop() {
  if (needSave) {
    prefs.begin("node_config", false);
    saveConfigs();
    prefs.end();
    needSave = false;
    Serial.println("[NVS] Config Saved (Async).");
  }

  Radio.IrqProcess();
  processTxQueue();

  if (needAck && lora_idle) {
    uint8_t ackPayload[2] = {ackCmdType, 0x01};
    sendMeshPacket(GATEWAY_ADDR, TYPE_ACK, ackPayload, 2,
                   false); // ACK is Unreliable
    needAck = false;
  }

  // --- SAFE REBOOT LOGIC ---
  // Reboot only after all packets (including ACK) are sent
  if (pendingReboot && txQueue.empty() && lora_idle && !needAck) {
    Serial.println("[SYS] Rebooting now...");
    delay(500);
    ESP.restart();
  }

  static uint32_t lastLoop = 0;
  static size_t sensorIdx = 0;

  if (millis() - lastLoop > 5000) {
    if (activeSensors.empty())
      return;
    if (!lora_idle)
      return;

    lastLoop = millis();

    if (sensorIdx >= activeSensors.size())
      sensorIdx = 0;
    auto &sensor = activeSensors[sensorIdx];

    uint8_t payload[8];
    uint8_t len = 0;
    payload[0] = sensor.channel;

    if (sensor.type == SENS_ANALOG) {
      int val = 0;
      if (sensor.channel == 1)
        val = 950 + (esp_random() % 50);
      else if (sensor.channel == 2)
        val = 50 + (int)(50 * sin(millis() / 1000.0));

      payload[1] = 0x01; // SENSOR
      memcpy(&payload[2], &val, 2);
      memset(&payload[4], 0, 3);
      payload[7] = 100; // Bat
      len = 8;
      Serial.printf("[READ] Ch%d Val: %d\n", sensor.channel, val);

    } else if (sensor.type == SENS_GPIO_OUT) {
      // Report CURRENT Known State (Source of Truth)
      // FIX: Report ONLY on Change OR Heartbeat (60s) to reduce traffic
      uint8_t status = sensor.state;

      bool shouldReport = false;
      if (status != sensor.lastReportedState)
        shouldReport = true;
      if (millis() - sensor.lastReportTime > 60000)
        shouldReport = true;

      if (shouldReport) {
        payload[1] = 0x02; // ACTUATOR
        payload[2] = status;
        len = 3;
        Serial.printf("[READ] Ch%d Status: %d (Change/HB)\n", sensor.channel,
                      status);

        sensor.lastReportedState = status;
        sensor.lastReportTime = millis();
      }
    }

    if (len > 0) {
      sendMeshPacket(GATEWAY_ADDR, TYPE_DATA, payload, len);
    }
    sensorIdx++;
  }
}

void loadConfigs() {
  activeSensors.clear();
  int count = prefs.getInt("s_count", 0);
  for (int i = 0; i < count; i++) {
    SensorConfig s;
    char key[16];
    sprintf(key, "s_%d_ch", i);
    s.channel = prefs.getInt(key);
    sprintf(key, "s_%d_type", i);
    s.type = prefs.getInt(key);
    sprintf(key, "s_%d_pin", i);
    s.pin = prefs.getInt(key);
    sprintf(key, "s_%d_mode", i);
    s.pinModeVal = prefs.getInt(key, 0);
    sprintf(key, "s_%d_state", i);
    s.state = prefs.getInt(key, 0);
    // Init Tracking
    s.lastReportedState = 0xFF; // Force first report
    s.lastReportTime = 0;
    activeSensors.push_back(s);
  }
}

void saveConfigs() {
  prefs.putInt("s_count", activeSensors.size());
  for (int i = 0; i < activeSensors.size(); i++) {
    char key[16];
    sprintf(key, "s_%d_ch", i);
    prefs.putInt(key, activeSensors[i].channel);
    sprintf(key, "s_%d_type", i);
    prefs.putInt(key, activeSensors[i].type);
    sprintf(key, "s_%d_pin", i);
    prefs.putInt(key, activeSensors[i].pin);
    sprintf(key, "s_%d_mode", i);
    prefs.putInt(key, activeSensors[i].pinModeVal);
    sprintf(key, "s_%d_state", i);
    prefs.putInt(key, activeSensors[i].state);
  }
  Serial.println("[NVS] Config Saved.");
}

#define CMD_CONFIG 0xF1
#define CMD_SET 0xF2

void processCommand(uint8_t *payload, uint8_t len) {
  if (len < 1)
    return;
  uint8_t cmd_type = payload[0];

  // --- CASE 1: CONFIGURATION (0xF1) ---
  if (cmd_type == CMD_CONFIG && len >= 5) {
    SensorConfig s;
    s.channel = payload[1];
    s.type = payload[2];
    s.pin = payload[3];
    s.pinModeVal = payload[4];
    s.state = 0;

    s.state = 0;

    // FIX: Support DELETION
    if (s.type == 0) {
      // DELETE MODE
      for (auto it = activeSensors.begin(); it != activeSensors.end();) {
        if (it->channel == s.channel) {
          it = activeSensors.erase(it);
          Serial.printf("[CMD] DELETED Ch%d\n", s.channel);
        } else {
          ++it;
        }
      }
    } else {
      // ADD/UPDATE MODE
      bool found = false;
      for (auto &existing : activeSensors) {
        if (existing.channel == s.channel) {
          existing = s;
          found = true;
          break;
        }
      }
      if (!found)
        activeSensors.push_back(s);
    }

    prefs.begin("node_config", false);
    saveConfigs();
    prefs.end();

    if (s.type == 0) {
      // Send Ack and Return early (No pinMode setup needed)
      uint8_t respLoad[3] = {s.channel, CMD_CONFIG, 0x01};
      sendMeshPacket(GATEWAY_ADDR, TYPE_DATA, respLoad, 3);
      return;
    }

    Serial.printf("[CMD] ConfigCh%d Mode%d\n", s.channel, s.pinModeVal);

    if (s.pinModeVal == 1)
      pinMode(s.pin, OUTPUT);
    else if (s.pinModeVal == 2)
      pinMode(s.pin, INPUT_PULLUP);
    else
      pinMode(s.pin, INPUT);

    // Send Confirmation (ACK)
    // Payload: [Channel] [CMD_CONFIG] [0x01=Success]
    uint8_t respLoad[3] = {s.channel, CMD_CONFIG, 0x01};
    sendMeshPacket(GATEWAY_ADDR, TYPE_DATA, respLoad, 3);
  }

  // --- CASE 2: SET ACTUATOR (0xF2) ---
  else if (cmd_type == CMD_SET && len >= 3) {
    uint8_t targetCh = payload[1];
    uint8_t targetVal = payload[2];
    Serial.printf("[CMD] WRITING Ch%d -> %d\n", targetCh, targetVal);

    for (auto &s : activeSensors) {
      if (s.channel == targetCh) {
        if (s.pin > 99) {
          Serial.printf("ERR: Invalid Pin %d\n", s.pin);
          continue;
        }

        if (s.pinModeVal == 1) {
          Serial.printf("Pin: %d\n", s.pin);
          digitalWrite(s.pin, targetVal);
          delay(10);

          int verifiedState = digitalRead(s.pin);
          uint8_t finalStatus =
              (verifiedState == targetVal) ? verifiedState : 0xFF;

          if (finalStatus == 0xFF)
            Serial.println("ERR: Physical Verification Failed!");
          else {
            Serial.printf("[CMD] Verified: %d. ACK Sent.\n", verifiedState);
            // Save State if Changed (ASYNC)
            if (s.state != finalStatus) {
              s.state = finalStatus;
              needSave = true; // Defer write to loop() to allow Fast ACK
            }
          }

          uint8_t respLoad[3] = {targetCh, 0x02, finalStatus};
          delay(
              10); // Allow Gateway RX Turnaround (Reduced from 50ms for speed)
          sendMeshPacket(0x00000000, TYPE_DATA, respLoad, 3);

        } else {
          Serial.println("ERR: Not Output");
          uint8_t respLoad[3] = {targetCh, 0x02, 0xFF};
          sendMeshPacket(0x00000000, TYPE_DATA, respLoad, 3);
        }
        break;
      }
    }
  }

  // --- CASE 3: SYS CONFIG (0xF3) ---
  else if (cmd_type == 0xF3 && len >= 3) {
    uint8_t subCmd = payload[1];
    uint8_t val = payload[2];

    if (subCmd == 0x00) { // SubCmd 00: Repeating Test Mode
      if (val == 0x01) {
        repeatingTestMode = true;
        Serial.println("[CMD] Repeating Test Mode: ON");
      } else {
        repeatingTestMode = false;
        Serial.println("[CMD] Repeating Test Mode: OFF");
      }
    } else if (subCmd == 0x01) { // SubCmd 01: Tx Power / HOPS
      // Map to Hops for now
      if (val > 0 && val <= 10) {
        myMaxHops = val;
        prefs.putUChar("hops", myMaxHops);
        Serial.printf("[CMD] Max Hops Updated to: %d\n", myMaxHops);
      }
    }

    // ACK
    uint8_t respLoad[3] = {subCmd, 0xF3, val};
    sendMeshPacket(0x00000000, TYPE_DATA, respLoad, 3);
  }

  // --- CASE 3: SYSTEM REBOOT (0xFF) ---
  else if (cmd_type == 0xFF) {
    // Send ACTUATOR packet [255, 2, 1] so Bridge syncs status
    uint8_t respLoad[3] = {0xFF, 0x02, 0x01};
    sendMeshPacket(GATEWAY_ADDR, TYPE_DATA, respLoad, 3);
    pendingReboot = true; // Request Reboot
  }

  // --- ACK DECISION ---
  ackCmdType = cmd_type;
  if (cmd_type != 0xFF && cmd_type != 0xF3) { // 0xF3 already ACKs itself
    needAck = true;
  }
} // End of processCommand

// --- RETRY QUEUE ---
// (Moved to Globals)

void processTxQueue() {
  if (txQueue.empty())
    return;
  if (!lora_idle)
    return;

  TxItem &item = txQueue.front();

  // SPECIAL CASE: Unreliable Packets (Fire & Forget)
  if (!item.requireAck) {
    int16_t rssi = Radio.Rssi(MODEM_LORA);
    if (rssi > -85 && rssi < -20 && rssi != 0) {
      // Simple LBT even for unreliable
      delay(10);
      return;
    }
    Serial.printf("[TX-NR] ID:%d (NoAck)\n", item.packet.header.packetId);
    Radio.Send((uint8_t *)&item.packet, item.packetSize);
    lora_idle = false;
    txQueue.erase(txQueue.begin()); // Remove Immediately
    return;
  }

  // --- STANDARD RELIABLE LOGIC ---
  // Check Delayed Start (for Collision Avoidance)
  if (millis() < item.lastSent && item.retries == 0) {
    // Waiting for random backoff slot...
    return;
  }

  if (item.retries >= 5) {
    Serial.printf("[TX-FAIL] Drop ID:%d\n", item.packet.header.packetId);
    txQueue.erase(txQueue.begin());
    return;
  }

  if (millis() - item.lastSent > (1000 + (esp_random() % 500))) {
    int16_t rssi = Radio.Rssi(MODEM_LORA);
    // LBT Fix: Real logic. Wait if RSSI > -85 (Channel Busy).
    if (rssi > -85 && rssi != 0) {
      Serial.printf("[LBT] Busy (RSSI %d). Waiting...\n", rssi);
      delay(50 + (esp_random() % 100)); // Wait & Random Backoff
      return;
    }

    Serial.printf("[TX-RETRY] ID:%d Try:%d\n", item.packet.header.packetId,
                  item.retries + 1);
    Radio.Send((uint8_t *)&item.packet, item.packetSize);
    lora_idle = false;
    item.lastSent = millis();
    item.retries++;
  }
}

void sendMeshPacket(uint32_t target, uint8_t type, uint8_t *data, uint8_t len,
                    bool requireAck) {
  TxItem item;
  item.packet.header.type = type;
  item.packet.header.senderId = DEVICE_ID;
  item.packet.header.targetId = target;
  item.packet.header.packetId = ++currentPacketId;
  item.packet.header.hopCount = myMaxHops; // Dynamic Hops
  item.packet.header.payloadLen = len;
  item.packet.header.iv = millis();
  item.requireAck = requireAck; // Set Flag

  uint8_t paddedLen = (len % 16 == 0) ? len : ((len / 16) + 1) * 16;
  encryptPayload(data, item.packet.payload, len);
  item.packet.header.crc = 0;

  item.packetSize = sizeof(MeshHeader) + paddedLen;
  item.lastSent = 0;
  item.retries = 0;

  txQueue.push_back(item);
  Serial.printf("[TX-QUEUE] Enqueue ID:%d P:%d Ack:%d\n",
                item.packet.header.packetId, txQueue.size(), requireAck);
}

std::vector<uint32_t> packetHistory;
const size_t MAX_HISTORY = 40;

bool isPacketSeen(uint32_t senderId, uint16_t packetId) {
  uint32_t hash = (senderId << 16) | packetId;
  for (uint32_t h : packetHistory) {
    if (h == hash)
      return true;
  }
  return false;
}

void addToHistory(uint32_t senderId, uint16_t packetId) {
  uint32_t hash = (senderId << 16) | packetId;
  packetHistory.push_back(hash);
  if (packetHistory.size() > MAX_HISTORY) {
    packetHistory.erase(packetHistory.begin());
  }
}

void OnRxDone(uint8_t *payload, uint16_t size, int16_t rssi, int8_t snr) {
  if (size < sizeof(MeshHeader))
    return;
  MeshPacket *packet = (MeshPacket *)payload;

  // FIX: Ignore my own echoes! (Loop Prevention)
  if (packet->header.senderId == DEVICE_ID) {
    Radio.Rx(0);
    return;
  }

  // --- 1. PROMISCUOUS MODE & LOOP PREVENTION ---
  // Unique Packet Hash: SenderID + PacketID
  if (isPacketSeen(packet->header.senderId, packet->header.packetId)) {
    // We have already processed or repeated this packet. Drop it.
    Radio.Rx(0);
    return;
  }
  addToHistory(packet->header.senderId, packet->header.packetId);

  Serial.printf("[RX-HOP] Sender:%d Target:%d ID:%d Hops:%d RSSI:%d\n",
                packet->header.senderId, packet->header.targetId,
                packet->header.packetId, packet->header.hopCount, rssi);

  bool isForMe = (packet->header.targetId == DEVICE_ID);
  bool isBroadcast = (packet->header.targetId == BROADCAST_ADDR);

  // --- 2. LOCAL PROCESSING ---
  if (isForMe || isBroadcast) {
    if (packet->header.type == TYPE_ACK) {
      if (!txQueue.empty()) {
        if (txQueue.front().packet.header.packetId == packet->header.packetId) {
          Serial.printf("[ACK] Confirmed ID:%d\n", packet->header.packetId);
          txQueue.erase(txQueue.begin());
        }
      }
    } else if (packet->header.type == TYPE_CMD) {
      Serial.printf("[RX] Config Command! ID:%d\n", packet->header.packetId);
      uint8_t dec[MAX_PAYLOAD_SIZE];
      memset(dec, 0, MAX_PAYLOAD_SIZE);
      decryptPayload(packet->payload, dec, packet->header.payloadLen);
      Serial.printf("[NODE-DEBUG] Decrypted: %02X %02X %02X\n", dec[0], dec[1],
                    dec[2]);
      processCommand(dec, packet->header.payloadLen);
    } else if (packet->header.type == TYPE_DATA && isForMe) {
      // If we receive targeted DATA (unlikely for Node, usually for Gateway),
      // we could handle it here
    }
  }

  // --- 3. SMART ROUTING (FORWARDING) ---
  // If packet is NOT strictly for me (or is broadcast), AND has hops left, WE
  // REPEAT IT.
  if (!isForMe && packet->header.hopCount > 0) {
    Serial.printf("[REPEAT] Fwd ID:%d from %d\n", packet->header.packetId,
                  packet->header.senderId);

    TxItem repeatItem;
    // Copy the ENTIRE packet structure
    memcpy(&repeatItem.packet, packet, sizeof(MeshPacket));

    // CRITICAL: Decrement Hop Count
    repeatItem.packet.header.hopCount--;

    // Calculate Size
    // Note: We use the received size, but header.payloadLen is safer for logic
    // We need to re-calculate total packet size based on header info
    uint8_t encLen = (packet->header.payloadLen % 16 == 0)
                         ? packet->header.payloadLen
                         : ((packet->header.payloadLen / 16) + 1) * 16;
    repeatItem.packetSize = sizeof(MeshHeader) + encLen;

    // Config for Repeater
    repeatItem.retries = 0;
    repeatItem.requireAck =
        false; // Repeaters don't wait for ACKs, they just flood

    // RANDOM DELAY (Collision Avoidance)
    // Add 20ms - 100ms delay to avoid all nodes repeating at exact same
    // millisecond
    repeatItem.lastSent = millis() + (esp_random() % 80) + 20;

    txQueue.push_back(repeatItem);
  }

  Radio.Rx(0);
}

void OnTxDone() {
  lora_idle = true;
  delay(10); // Stabilize before RX
  Radio.Rx(0);
}

void encryptPayload(uint8_t *in, uint8_t *out, uint8_t len) {
  mbedtls_aes_context aes;
  mbedtls_aes_init(&aes);
  mbedtls_aes_setkey_enc(&aes, AES_KEY, 128);
  for (int i = 0; i < len; i += 16) {
    uint8_t blk[16] = {0};
    int cp = (len - i < 16) ? (len - i) : 16;
    memcpy(blk, in + i, cp);
    mbedtls_aes_crypt_ecb(&aes, MBEDTLS_AES_ENCRYPT, blk, out + i);
  }
  mbedtls_aes_free(&aes);
}

void decryptPayload(uint8_t *in, uint8_t *out, uint8_t len) {
  mbedtls_aes_context aes;
  mbedtls_aes_init(&aes);
  mbedtls_aes_setkey_dec(&aes, AES_KEY, 128);
  for (int i = 0; i < len; i += 16) {
    mbedtls_aes_crypt_ecb(&aes, MBEDTLS_AES_DECRYPT, in + i, out + i);
  }
  mbedtls_aes_free(&aes);
}
