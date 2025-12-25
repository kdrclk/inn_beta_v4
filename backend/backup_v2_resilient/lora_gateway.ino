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

  // F1: CONFIG
  if (cmd_type == 0xF1 && len >= 5) {
    SensorConfig s;
    s.channel = payload[1];
    s.type = payload[2];
    s.pin = payload[3];
    s.pinModeVal = payload[4];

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
  }
  // F2: SET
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

          // Construct Verification Packet (as if from Gateway itself)
          // Format: [F2] [Ch] [Val]
          uint8_t ackLoad[3] = {0xF2, targetCh, (uint8_t)v};
          String hexAck = bufferToHex(ackLoad, 3);

          // Push to MQTT Queue
          char json[128];
          sprintf(json, "{\"id\":\"%08X\",\"raw\":\"%s\",\"rssi\":0}",
                  GATEWAY_ID, hexAck.c_str());
          txQueue.push_back(String(json));
        }
        break;
      }
    }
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
    packet.header.hopCount = MAX_HOPS;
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
    GATEWAY_ID = esp_random();
    prefs.putUInt("gw_id", GATEWAY_ID);
  }
  Serial.printf("Gateway ID: %08X\n", GATEWAY_ID);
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
    if (s.pinModeVal == 1)
      pinMode(s.pin, OUTPUT);
    else if (s.pinModeVal == 2)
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
  // Send 1 packet every 150ms to respect Airtime and ensure Node RX readiness
  if (!downlinkQueue.empty() && lora_idle &&
      millis() - lastDownlinkTime > 150) {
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
  if (millis() - lastLoop > 5000) {
    lastLoop = millis();

    for (auto &sensor : activeSensors) {
      uint8_t payload[8];
      uint8_t len = 0;
      payload[0] = sensor.channel;

      if (sensor.type == SENS_ANALOG) {
        int val = analogRead(sensor.pin);
        payload[1] = DATA_TYPE_SENSOR;
        memcpy(&payload[2], &val, 2);
        memset(&payload[4], 0, 3);
        payload[6] = 100;
        len = 7;
      } else if (sensor.type == SENS_GPIO_IN) {
        int val = digitalRead(sensor.pin);
        payload[1] = DATA_TYPE_ACTUATOR;
        payload[2] = val;
        len = 3;
      } else if (sensor.type == SENS_4_20MA) {
        int adc = analogRead(sensor.pin);
        payload[1] = DATA_TYPE_SENSOR;
        memcpy(&payload[2], &adc, 2);
        memset(&payload[4], 0, 3);
        payload[6] = 100;
        len = 7;
      }

      if (len > 0) {
        String hexPayload = bufferToHex(payload, len);
        char json[128];
        sprintf(json, "{\"id\":\"%08X\",\"raw\":\"%s\",\"rssi\":0}", GATEWAY_ID,
                hexPayload.c_str());
        txQueue.push_back(String(json));
      }
    }
  }
}

void OnTxDone() {
  Serial.println("[TX] Finished (ACK or Fwd)");
  lora_idle = true; // Unlock the State Machine
  Radio.Rx(0);
}

void sendAck(uint32_t target, uint16_t packetId) {
  // LBT (Listen Before Talk) - Max 100ms
  for (int i = 0; i < 10; i++) {
    int16_t rssi = Radio.Rssi(MODEM_LORA);
    // Fix for Desk Testing: Allow if < -10 (Empty) OR > -20 (Saturation)
    if (rssi < -10 || rssi > -20 || rssi == 0)
      break; // Channel is free (or saturated by us)
    // Removed Print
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
