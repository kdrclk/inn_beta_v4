/*
 * Custom Industrial Mesh Gateway Firmware (HYBRID EDITION)
 * Platform: Heltec WiFi LoRa 32 V3
 * Features: Mesh Root, AES Decryption, MQTT Bridge, Self-Reporting (Dynamic),
 * Async Buffer
 */

#include "Arduino.h"
#include "LoRaWan_APP.h"
#include "heltec.h"
#include "mesh_protocol.h"
#include <Preferences.h>
#include <PubSubClient.h>
#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <Wire.h>
#include <mbedtls/aes.h>
#include <vector>

// --- Configuration ---
#define DEVICE_ID GATEWAY_ADDR // 0x00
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

// --- Credentials ---
const char *ssid = "SUPERONLINE_WiFi_1AAB";
const char *password = "FEHCTKXY9XPT";
const char *mqtt_server = "ea1e6dd1ad7243e19048dd1d61caf72b.s2.eu.hivemq.cloud";
const int mqtt_port = 8883;
const char *mqtt_user = "mqtt_usr1";
const char *mqtt_pass = "WGFqFL4MtQnX5";
const char *mqtt_topic_uplink = "inn/uplink";
const char *mqtt_topic_downlink = "inn/downlink";

// --- Security ---
const uint8_t AES_KEY[16] = {0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07,
                             0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F};

// --- Dynamic Config Structure ---
struct SensorConfig {
  uint8_t channel;
  uint8_t type;
  uint8_t pin;
  uint8_t pinModeVal;
  uint8_t state; // Last Known State (0/1) for Actuators
  // Tracking
  uint8_t lastReportedState;
  uint32_t lastReportTime;
};
std::vector<SensorConfig> activeSensors;

// --- Globals ---
uint32_t GATEWAY_ID = 0;
SSD1306Wire display(0x3c, OLED_SDA, OLED_SCL, OLED_RST, GEOMETRY_128_64);
static RadioEvents_t RadioEvents;
volatile bool lora_idle = true;
WiFiClientSecure espClient;
PubSubClient client(espClient);

// --- Downlink Queue (Buffer for Fast Commands) ---
struct DownlinkItem {
  MeshPacket packet;
  size_t size;
  uint8_t retries;
};
std::vector<DownlinkItem> downlinkQueue;
unsigned long lastDownlinkTime = 0;
bool repeatingTestMode = false; // Toggle via CMD 0xF3
uint8_t myMaxHops = 5;          // Default Hops

// --- Packet Buffer ---
std::vector<String> txQueue;

// --- Prototypes ---
void OnRxDone(uint8_t *payload, uint16_t size, int16_t rssi, int8_t snr);
void OnTxDone();
void decryptPayload(uint8_t *input, uint8_t *output, uint8_t len);
void encryptPayload(uint8_t *input, uint8_t *output, uint8_t len);
void saveConfigs();
void loadConfigs();
void processLocalCommand(uint8_t *payload, uint8_t len);

// --- Storage Helper ---
void loadConfigs() {
  Preferences prefs;
  prefs.begin("gw_sensors", false);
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
    s.lastReportedState = 0xFF;
    s.lastReportTime = 0;

    activeSensors.push_back(s);
  }
  prefs.end();
}

void saveConfigs() {
  Preferences prefs;
  prefs.begin("gw_sensors", false);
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
  prefs.end();
}

// --- Helper: Byte to Hex String ---
String bufferToHex(uint8_t *data, uint8_t len) {
  String hexStr = "";
  for (int i = 0; i < len; i++) {
    if (data[i] < 16)
      hexStr += "0";
    hexStr += String(data[i], HEX);
  }
  hexStr.toUpperCase();
  return hexStr;
}

// --- Helper: Hex Char to Byte ---
uint8_t hexCharToByte(char c) {
  if (c >= '0' && c <= '9')
    return c - '0';
  if (c >= 'A' && c <= 'F')
    return c - 'A' + 10;
  if (c >= 'a' && c <= 'f')
    return c - 'a' + 10;
  return 0;
}

void processLocalCommand(uint8_t *payload, uint8_t len) {
  if (len < 1)
    return;
  uint8_t cmd_type = payload[0];

  // F1: CONFIG (ADD/UPDATE/DELETE)
  if (cmd_type == 0xF1 && len >= 5) {
    SensorConfig s;
    s.channel = payload[1];
    s.type = payload[2];
    s.pin = payload[3];
    s.pinModeVal = payload[4];
    s.state = 0; // Default off

    // DELETION LOGIC
    if (s.type == 0) {
      bool erased = false;
      for (auto it = activeSensors.begin(); it != activeSensors.end();) {
        if (it->channel == s.channel) {
          it = activeSensors.erase(it);
          erased = true;
          Serial.printf("[GW-CMD] DELETED Ch%d\n", s.channel);
        } else {
          ++it;
        }
      }
      saveConfigs();
      // Send ACK (F1)
      // Correct: [Ch] [F1] [01]
      char json[128];
      sprintf(json, "{\"id\":\"%08X\",\"raw\":\"%02XF101\",\"rssi\":0}",
              GATEWAY_ID, s.channel);
      txQueue.push_back(String(json));
      return;
    }

    // ADD / UPDATE LOGIC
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
    saveConfigs();

    Serial.printf("[GW-CMD] ConfigCh%d Pin%d Mode%d\n", s.channel, s.pin,
                  s.pinModeVal);
    if (s.pinModeVal == 1)
      pinMode(s.pin, OUTPUT);
    else if (s.pinModeVal == 2)
      pinMode(s.pin, INPUT_PULLUP);
    else
      pinMode(s.pin, INPUT);

    // Send ACK (F1)
    // Correct: [Ch] [F1] [01]
    char json[128];
    sprintf(json, "{\"id\":\"%08X\",\"raw\":\"%02XF101\",\"rssi\":0}",
            GATEWAY_ID, s.channel);
    txQueue.push_back(String(json));
  }

  // F2: SET ACTUATOR
  else if (cmd_type == 0xF2 && len >= 3) {
    uint8_t targetCh = payload[1];
    uint8_t targetVal = payload[2];
    Serial.printf("[GW-CMD] SET Ch%d -> %d\n", targetCh, targetVal);
    for (auto &s : activeSensors) {
      if (s.channel == targetCh) {
        if (s.pinModeVal == 1) {
          digitalWrite(s.pin, targetVal);
          delay(10);

          // --- CLOSED LOOP VERIFICATION ---
          int v = digitalRead(s.pin);
          Serial.printf("[GW-CMD] Verified: %d. Pub ACK...\n", v);

          if (s.state != v) {
            s.state = v;
            saveConfigs(); // Sync state to NVS
          }

          // PREVENT DOUBLE REPORTING
          s.lastReportedState = v;
          s.lastReportTime = millis();

          // ACK Format: [Ch] [02] [Val]
          uint8_t ackLoad[3] = {targetCh, 0x02, (uint8_t)v};
          String hexAck = bufferToHex(ackLoad, 3);

          char json[128];
          sprintf(json, "{\"id\":\"%08X\",\"raw\":\"%s\",\"rssi\":0}",
                  GATEWAY_ID, hexAck.c_str());
          txQueue.push_back(String(json));
        }
        break;
      }
    }
  }

  // F3: SYSTEM CONFIG (Repeating Test Mode)
  // F3: SYSTEM CONFIG (Repeating Test Mode / HOPS)
  else if (cmd_type == 0xF3 && len >= 3) {
    uint8_t subCmd = payload[2];
    // Correction: Bridge sends F3 [Sub] [Val]
    // payload[0]=F3, payload[1]=Sub, payload[2]=Val
    // Wait, let's verify Bridge encoding.
    // Bridge: F3 {sub:02X} {val:02X}
    // Hex String: "F30105" -> Byte Array: [F3, 01, 05]
    // payload[0]=F3, payload[1]=01, payload[2]=05
    subCmd = payload[1];
    uint8_t val = payload[2];

    if (subCmd == 0x00) { // Repeater Mode
      if (val == 0x01) {
        repeatingTestMode = true;
        Serial.println("[GW-CMD] Repeating Test Mode: ON");
      } else {
        repeatingTestMode = false;
        Serial.println("[GW-CMD] Repeating Test Mode: OFF");
      }
    } else if (subCmd == 0x01) { // Set Hops
      if (val > 0 && val <= 10) {
        myMaxHops = val;
        Preferences p;
        p.begin("gateway_config", false);
        p.putUChar("hops", myMaxHops);
        p.end();
        Serial.printf("[GW-CMD] Hops Updated: %d\n", myMaxHops);
      }
    }

    // Send ACK (F3) via Serial Queue for Bridge to pick up
    // Bridge expects: {"id":"GATEWAYID", "raw":"00F3Val", "rssi":0}
    // We should echo back the subcmd. -> "01F305"
    // payload[1]=F3, payload[0]=Sub ?? No.
    // Let's stick to standard internal ACK format if possible,
    // OR just send what Bridge expects.
    // Bridge parses RAW.
    // Let's send Raw: [Sub] [F3] [Val]
    char json[128];
    sprintf(json, "{\"id\":\"%08X\",\"raw\":\"%02XF3%02X\",\"rssi\":0}",
            GATEWAY_ID, subCmd, val);
    txQueue.push_back(String(json));
  }

  // FF: REBOOT
  else if (cmd_type == 0xFF) {
    Serial.println("[GW-CMD] Reboot Requested...");
    // Send ACK First: [FF] [02] [01] (Actuator ON simulation)
    char json[128];
    sprintf(json, "{\"id\":\"%08X\",\"raw\":\"FF0201\",\"rssi\":0}",
            GATEWAY_ID);
    txQueue.push_back(String(json));

    delay(500);
    delay(500);
    ESP.restart();
  }
  // F3: TEST MODE
  else if (cmd_type == 0xF3 && len >= 2) {
    if (payload[1] == 1)
      repeatingTestMode = true;
    else
      repeatingTestMode = false;
    Serial.printf("[GW-CMD] TestMode: %d\n", repeatingTestMode);
    // ACK
    char json[128];
    sprintf(json, "{\"id\":\"%08X\",\"raw\":\"FF03%02X\",\"rssi\":0}",
            GATEWAY_ID, payload[1]);
    txQueue.push_back(String(json));
  }
}

// --- MQTT Callback (Downlink) ---
void mqttCallback(char *topic, byte *payload, unsigned int length) {
  String msg = "";
  for (int i = 0; i < length; i++)
    msg += (char)payload[i];
  Serial.println("[MQTT] Downlink: " + msg);

  int targetIdx = msg.indexOf("\"target\":\"");
  int dataIdx = msg.indexOf("\"data\":\"");
  if (targetIdx == -1 || dataIdx == -1)
    return;

  String targetStr =
      msg.substring(targetIdx + 10, msg.indexOf("\"", targetIdx + 10));
  String dataStr = msg.substring(dataIdx + 8, msg.indexOf("\"", dataIdx + 8));

  uint32_t targetId = strtoul(targetStr.c_str(), NULL, 16);

  // Hex -> Byte
  uint8_t rawData[MAX_PAYLOAD_SIZE];
  memset(rawData, 0, MAX_PAYLOAD_SIZE); // Safety Clear
  int rawLen = 0;
  for (int i = 0; i < dataStr.length() && i < MAX_PAYLOAD_SIZE * 2; i += 2) {
    rawData[rawLen++] =
        (hexCharToByte(dataStr[i]) << 4) | hexCharToByte(dataStr[i + 1]);
  }
  Serial.printf("[GW-DEBUG] Parsed Raw: %02X %02X %02X\n", rawData[0],
                rawData[1], rawData[2]);

  // --- HYBRID LOGIC ---
  if (targetId == GATEWAY_ID) {
    Serial.println("[GW] Command is for ME.");
    processLocalCommand(rawData, rawLen);
  } else {
    Serial.printf("[GW] Forwarding to %08X\n", targetId);
    MeshPacket packet;
    packet.header.senderId = GATEWAY_ID;
    packet.header.targetId = targetId;
    packet.header.type = TYPE_CMD;
    packet.header.packetId = random(0xFFFF);
    packet.header.packetId = random(0xFFFF);
    packet.header.hopCount = myMaxHops; // Dynamic Hops
    packet.header.payloadLen = rawLen;
    packet.header.payloadLen = rawLen;
    packet.header.iv = millis();
    packet.header.crc = 0;
    encryptPayload(rawData, packet.payload, rawLen);
    uint8_t paddedLen = (rawLen % 16 == 0) ? rawLen : ((rawLen / 16) + 1) * 16;

    // --- QUEUE IT instead of sending immediately ---
    // This allows handling 'Rapid Fire' commands without dropping them
    DownlinkItem item;
    memcpy(&item.packet, &packet, sizeof(MeshPacket));
    item.size = sizeof(MeshHeader) + paddedLen;
    item.retries = 0;

    // --- SMART QUEUE (LAST-WIN) ---
    // User requested "Only last command matters".
    // We remove ANY pending packet for this TargetID before adding the new one.
    // This prevents lag during rapid switching.
    for (auto it = downlinkQueue.begin(); it != downlinkQueue.end();) {
      if (it->packet.header.targetId == targetId) {
        Serial.printf("[Q-DROP] Overwriting old cmd for %08X\n", targetId);
        it = downlinkQueue.erase(it);
      } else {
        ++it;
      }
    }

    downlinkQueue.push_back(item);
    Serial.printf("[Q] Enqueue ID:%d Size:%d Pending:%d\n",
                  packet.header.packetId, item.size, downlinkQueue.size());

    /* DIRECT SEND REMOVED
    // --- LBT (Listen Before Talk) ---
    for (int i = 0; i < 10; i++) {
      int16_t rssi = Radio.Rssi(MODEM_LORA);
      // Fixed: Relaxed threshold. > -10 is busy.
      if (rssi < -10 || rssi > -20 || rssi == 0)
        break;
      // Removed Print to speed up loop
      delay(2);
    }

    Radio.Send((uint8_t *)&packet, sizeof(MeshHeader) + paddedLen);
    lora_idle = false;
    Serial.println("[TX] Finished (ACK or Fwd)");
    */

    // Safety: Cap queue size
    if (downlinkQueue.size() > 10)
      downlinkQueue.erase(downlinkQueue.begin());
  }
}

void setup() {
  Serial.begin(115200);
  while (!Serial && millis() < 3000)
    ;

  Serial.println("\n--- GATEWAY STARTUP (HYBRID) ---");

  // 1. Gateway Identity
  Preferences prefs;
  prefs.begin("gateway_config", false);
  GATEWAY_ID = prefs.getUInt("gw_id", 0);
  if (GATEWAY_ID == 0) {
    uint64_t chipid = ESP.getEfuseMac();
    GATEWAY_ID = (uint32_t)(chipid >> 32);
    prefs.putUInt("gw_id", GATEWAY_ID);
  }
  myMaxHops = prefs.getUChar("hops", 5);
  Serial.printf("Gateway ID: %08X Hops: %d\n", GATEWAY_ID, myMaxHops);
  prefs.end();

  // 2. Power on Vext
  pinMode(VEXT_PIN, OUTPUT);
  digitalWrite(VEXT_PIN, LOW);
  delay(50);
  pinMode(OLED_RST, OUTPUT);
  digitalWrite(OLED_RST, LOW);
  delay(20);
  digitalWrite(OLED_RST, HIGH);
  delay(50);

  loadConfigs(); // Load GW Sensors
  Serial.printf("Active GW Sensors: %d\n", activeSensors.size());
  for (auto &s : activeSensors) {
    if (s.pinModeVal == 1) {
      pinMode(s.pin, OUTPUT);
      // RESTORE STATE
      digitalWrite(s.pin, s.state);
    } else if (s.pinModeVal == 2)
      pinMode(s.pin, INPUT_PULLUP);
    else
      pinMode(s.pin, INPUT);
  }

  // 3. Display Init
  Wire.begin(OLED_SDA, OLED_SCL);
  Heltec.begin(true, false, false);
  if (Heltec.display) {
    Heltec.display->setFont(ArialMT_Plain_10);
    Heltec.display->drawString(0, 0, "Hybrid Gateway");
    Heltec.display->display();
  }

  Mcu.begin();

  // 4. LoRa Init
  RadioEvents.RxDone = OnRxDone;
  RadioEvents.TxDone = OnTxDone;
  Radio.Init(&RadioEvents);
  Radio.SetChannel(RF_FREQUENCY);
  Radio.SetTxConfig(MODEM_LORA, TX_OUTPUT_POWER, 0, LORA_BANDWIDTH,
                    LORA_SPREADING_FACTOR, LORA_CODINGRATE,
                    LORA_PREAMBLE_LENGTH, false, true, 0, 0, false, 3000);
  Radio.SetRxConfig(MODEM_LORA, LORA_BANDWIDTH, LORA_SPREADING_FACTOR,
                    LORA_CODINGRATE, 0, LORA_PREAMBLE_LENGTH, 0, false, 0, true,
                    0, 0, false, true);
  Radio.Rx(0);

  // 5. WiFi Init
  WiFi.begin(ssid, password);
  while (WiFi.status() != WL_CONNECTED) {
    delay(500);
    Serial.print(".");
  }
  Serial.println(" Connected.");

  // 6. MQTT Init
  espClient.setInsecure();
  client.setServer(mqtt_server, mqtt_port);
  client.setCallback(mqttCallback);
  client.setBufferSize(512);
}

void loop() {
  if (!client.connected()) {
    String clientId = "HeltecGW-" + String(random(0xffff), HEX);
    Serial.print("[MQTT] Connecting to ");
    Serial.print(mqtt_server);
    if (client.connect(clientId.c_str(), mqtt_user, mqtt_pass)) {
      Serial.println(" -> OK");
      if (client.subscribe(mqtt_topic_downlink)) {
        Serial.printf("[MQTT] Subscribed to %s\n", mqtt_topic_downlink);
      } else {
        Serial.println("[MQTT] Subscribe FAILED!");
      }
    } else {
      Serial.print(" -> Fail rc=");
      Serial.println(client.state());
      delay(5000);
      return;
    }
  }
  client.loop();

  // --- DOWNLINK QUEUE PROCESSOR ---
  // Send 1 packet every 100ms (User Requested Test Value) to respect Airtime
  if (!downlinkQueue.empty() && lora_idle &&
      millis() - lastDownlinkTime > 100) {
    DownlinkItem &item = downlinkQueue.front();

    Serial.printf("[TX-Q] Sending ID:%d\n", item.packet.header.packetId);

    // Simple LBT
    bool busy = false;
    for (int i = 0; i < 5; i++) {
      int16_t rssi = Radio.Rssi(MODEM_LORA);
      if (rssi > -10 && rssi < -20 && rssi != 0) {
        busy = true;
        delay(2);
      } else {
        busy = false;
        break;
      }
    }

    if (!busy) {
      Radio.Send((uint8_t *)&item.packet, item.size);
      lora_idle = false;
      lastDownlinkTime = millis();
      downlinkQueue.erase(downlinkQueue.begin());
    } else {
      // Retry later? Or Force logic? For now we retry next loop
      // If stuck busy, we might need force logic
    }
  }
  Radio.IrqProcess();

  if (!txQueue.empty()) {
    if (client.publish(mqtt_topic_uplink, txQueue.front().c_str())) {
      Serial.print("[Q] Pub: ");
      Serial.println(txQueue.front().substring(0, 30));
      txQueue.erase(txQueue.begin());
    }
  }

  // --- DYNAMIC GW SENSOR LOOP ---
  static uint32_t lastLoop = 0;
  static size_t sensorIdx = 0;

  if (millis() - lastLoop >
      1000) { // Check frequently (1s), report only if needed
    if (activeSensors.empty())
      return;
    lastLoop = millis();

    // Round Robin one sensor per second to avoid flooding
    if (sensorIdx >= activeSensors.size())
      sensorIdx = 0;
    auto &sensor = activeSensors[sensorIdx];

    uint8_t payload[8];
    uint8_t len = 0;
    payload[0] = sensor.channel;

    if (sensor.type == SENS_ANALOG) {
      int val = analogRead(sensor.pin);
      // Analog: Report always? Or threshold? Node reports always.
      payload[1] = SENS_GPIO_IN; // Use Generic
      memcpy(&payload[2], &val, 2);
      memset(&payload[4], 0, 3);
      payload[7] = 100; // Fake Bat
      len = 8;
    } else if (sensor.type == SENS_GPIO_OUT || sensor.type == SENS_GPIO_IN) {
      // SMART REPORTING: Only on Change OR Heartbeat (60s)
      int val = digitalRead(sensor.pin);

      bool shouldReport = false;
      if (val != sensor.lastReportedState)
        shouldReport = true;
      if (millis() - sensor.lastReportTime > 60000)
        shouldReport = true;

      if (shouldReport) {
        payload[1] =
            (sensor.type == SENS_GPIO_OUT) ? 0x02 : 0x01; // Actuator vs Sensor
        payload[2] = val;
        len = 3;
        Serial.printf("[GW-READ] Ch%d Val:%d (Change/HB)\n", sensor.channel,
                      val);

        sensor.lastReportedState = val;
        sensor.lastReportTime = millis();
      }
    }

    // Construct & Send JSON
    if (len > 0) {
      String hexPayload = bufferToHex(payload, len);
      char json[128];
      sprintf(json, "{\"id\":\"%08X\",\"raw\":\"%s\",\"rssi\":0}", GATEWAY_ID,
              hexPayload.c_str());
      txQueue.push_back(String(json));
    }

    sensorIdx++;
  }
}

void OnTxDone() {
  Serial.println("[TX] Finished (ACK or Fwd)");
  lora_idle = true; // Unlock the State Machine
  Radio.Rx(0);
}

void sendAck(uint32_t target, uint16_t packetId) {
  // FIX: RX Delay Removed (User Request)
  // delay(150);

  // LBT (Listen Before Talk) - Max 100ms
  for (int i = 0; i < 10; i++) {
    int16_t rssi = Radio.Rssi(MODEM_LORA);
    // Fix for Desk Testing: Allow if < -10 (Empty) OR > -20 (Saturation)
    if (rssi < -10 || rssi > -20 || rssi == 0)
      break; // Channel is free (or saturated by us)
    delay(2);
  }
  MeshPacket ackPkt;
  ackPkt.header.senderId = GATEWAY_ID;
  ackPkt.header.targetId = target;
  ackPkt.header.type = TYPE_ACK;
  ackPkt.header.packetId = packetId; // Echo Correlation ID
  ackPkt.header.hopCount = MAX_HOPS;
  ackPkt.header.payloadLen = 0;
  ackPkt.header.crc = 0;

  Serial.printf("[TX-ACK] To:%08X RefID:%d\n", target, packetId);
  Radio.Send((uint8_t *)&ackPkt, sizeof(MeshHeader));
}

void OnRxDone(uint8_t *p, uint16_t s, int16_t r, int8_t snr) {
  if (s < sizeof(MeshHeader)) {
    Radio.Rx(0);
    return;
  }

  MeshPacket *pkt = (MeshPacket *)p;

  // --- DUPLICATE CHECK (Managed Flood) ---
  static std::vector<uint32_t> gwPacketHistory;
  uint32_t hash = (pkt->header.senderId << 16) | pkt->header.packetId;
  for (uint32_t h : gwPacketHistory) {
    if (h == hash) {
      Serial.printf("[RX-DUP] ID:%d from %08X\n", pkt->header.packetId,
                    pkt->header.senderId);

      // CRITICAL FIX: If it's a re-transmission, we MUST Ack again!
      if (pkt->header.targetId == GATEWAY_ID ||
          pkt->header.targetId == GATEWAY_ADDR) {
        if (pkt->header.type == TYPE_DATA || pkt->header.type == TYPE_CMD) {
          Serial.println("[RX-DUP] Re-Acking...");
          sendAck(pkt->header.senderId, pkt->header.packetId);
        }
      }
      Radio.Rx(0);
      return;
    }
  }
  gwPacketHistory.push_back(hash);
  if (gwPacketHistory.size() > 50)
    gwPacketHistory.erase(gwPacketHistory.begin());

  Serial.printf("[RX-RAW] Sender:%08X Target:%08X Type:%02X Size:%d RSSI:%d\n",
                pkt->header.senderId, pkt->header.targetId, pkt->header.type, s,
                r);

  bool shouldAck = false;

  if (pkt->header.targetId == GATEWAY_ID ||
      pkt->header.targetId == GATEWAY_ADDR) {
    // Process DATA
    if (pkt->header.type == TYPE_DATA) {
      shouldAck = true;

      uint8_t dec[MAX_PAYLOAD_SIZE];
      memset(dec, 0, MAX_PAYLOAD_SIZE); // Safety Clear
      decryptPayload(pkt->payload, dec, pkt->header.payloadLen);
      char buf[128];
      sprintf(buf, "{\"id\":\"%08X\",\"raw\":\"%s\",\"rssi\":%d}",
              pkt->header.senderId,
              bufferToHex(dec, pkt->header.payloadLen).c_str(), r);
      txQueue.push_back(String(buf));
      Serial.printf("[RX-DATA] %s\n", buf);
    }
    // Process ACK (Gateway shouldn't usually get ACKs unless it sent a command)
    else if (pkt->header.type == TYPE_ACK) {
      Serial.printf("[RX-ACK] From %08X for Msg %d\n", pkt->header.senderId,
                    pkt->header.packetId);
    }
  }

  if (shouldAck) {
    sendAck(pkt->header.senderId, pkt->header.packetId);
    // Do NOT call Rx(0) here. OnTxDone will handle it.
  } else {
    Radio.Rx(0);
  }
}

void encryptPayload(uint8_t *in, uint8_t *out, uint8_t len) {
  mbedtls_aes_context aes;
  mbedtls_aes_init(&aes);
  mbedtls_aes_setkey_enc(&aes, AES_KEY, 128);
  for (int i = 0; i < len; i += 16) {
    uint8_t blk[16] = {0};
    memcpy(blk, in + i, (len - i < 16) ? (len - i) : 16);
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
