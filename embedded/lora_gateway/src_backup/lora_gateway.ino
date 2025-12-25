/*
 * Custom Industrial Mesh Gateway Firmware
 * Platform: Heltec WiFi LoRa 32 V3
 * Features: Mesh Root, AES Decryption, MQTT Bridge
 */

#include "../../mesh_protocol.h"
#include "Arduino.h"
#include "heltec.h"
#include "LoRaWan_APP.h"
#include <PubSubClient.h>
#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <mbedtls/aes.h>

// --- Configuration ---
#define DEVICE_ID GATEWAY_ADDR // 0x00
#define RF_FREQUENCY 868000000
#define TX_OUTPUT_POWER 14
#define LORA_BANDWIDTH 0
#define LORA_SPREADING_FACTOR 7
#define LORA_CODINGRATE 1
#define LORA_PREAMBLE_LENGTH 8

// --- WiFi & MQTT ---
const char *ssid = "SUPERONLINE_WiFi_1AAB";
const char *password = "FEHCTKXY9XPT";
const char *mqtt_server = "ea1e6dd1ad7243e19048dd1d61caf72b.s2.eu.hivemq.cloud";
const int mqtt_port = 8883;
const char *mqtt_user = "mqtt_usr1";
const char *mqtt_pass = "WGFqFL4MtQnX5";
const char *mqtt_topic_uplink = "inn/uplink";

// --- Security ---
const uint8_t AES_KEY[16] = {0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07,
                             0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F};

// --- Globals ---
static RadioEvents_t RadioEvents;
WiFiClientSecure espClient;
PubSubClient client(espClient);

void OnRxDone(uint8_t *payload, uint16_t size, int16_t rssi, int8_t snr);
void decryptPayload(uint8_t *input, uint8_t *output, uint8_t len);

void setup() {
  Serial.begin(115200);
  Mcu.begin(HELTEC_BOARD, SLOW_CLK_TPYE);

  // LoRa Init
  RadioEvents.RxDone = OnRxDone;
  Radio.Init(&RadioEvents);
  Radio.SetChannel(RF_FREQUENCY);
  Radio.SetRxConfig(MODEM_LORA, LORA_BANDWIDTH, LORA_SPREADING_FACTOR,
                    LORA_CODINGRATE, 0, LORA_PREAMBLE_LENGTH, 0, false, 0, true,
                    0, 0, false, true);
  Radio.Rx(0);

  // WiFi Init
  WiFi.begin(ssid, password);
  while (WiFi.status() != WL_CONNECTED)
    delay(500);
  Serial.println("WiFi Connected.");

  // MQTT Init
  espClient.setInsecure();
  client.setServer(mqtt_server, mqtt_port);
}

void loop() {
  if (!client.connected()) {
    if (client.connect("HeltecGW", mqtt_user, mqtt_pass)) {
      Serial.println("MQTT Connected");
    } else {
      delay(5000);
    }
  }
  client.loop();
  Radio.IrqProcess();
}

void OnRxDone(uint8_t *payload, uint16_t size, int16_t rssi, int8_t snr) {
  if (size < sizeof(MeshHeader))
    return;

  MeshPacket *packet = (MeshPacket *)payload;

  // Only process data packets destined for Gateway
  if (packet->header.targetId == GATEWAY_ADDR &&
      packet->header.type == TYPE_DATA) {
    Serial.printf("RX Data from %02X\n", packet->header.senderId);

    // Decrypt
    uint8_t decrypted[MAX_PAYLOAD_SIZE];
    decryptPayload(packet->payload, decrypted, packet->header.payloadLen);

    // Convert to JSON for MQTT
    // Protocol: [Temp(2)][Hum(2)][Bat(1)]
    int16_t tempRaw, humRaw;
    memcpy(&tempRaw, &decrypted[0], 2);
    memcpy(&humRaw, &decrypted[2], 2);
    uint8_t bat = decrypted[4];

    float temp = tempRaw / 100.0;
    float hum = humRaw / 100.0;

    char json[128];
    sprintf(
        json,
        "{\"id\":\"%02X\",\"temp\":%.2f,\"hum\":%.2f,\"bat\":%d,\"rssi\":%d}",
        packet->header.senderId, temp, hum, bat, rssi);

    client.publish(mqtt_topic_uplink, json);
    Serial.println(json);

    // Send ACK (Optional: Implement sendMeshPacket here if needed)
  }

  Radio.Rx(0);
}

void decryptPayload(uint8_t *input, uint8_t *output, uint8_t len) {
  mbedtls_aes_context aes;
  mbedtls_aes_init(&aes);
  mbedtls_aes_setkey_dec(&aes, AES_KEY, 128);
  for (int i = 0; i < len; i += 16) {
    mbedtls_aes_crypt_ecb(&aes, MBEDTLS_AES_DECRYPT, input + i, output + i);
  }
  mbedtls_aes_free(&aes);
}
