#ifndef MESH_PROTOCOL_H
#define MESH_PROTOCOL_H

#include <Arduino.h>

// --- Configuration ---
#define MESH_NETWORK_ID 0x1234 // Unique Network ID to ignore other networks
#define MAX_HOPS 5             // Time To Live (TTL)
#define BROADCAST_ADDR 0xFF
#define GATEWAY_ADDR 0x00

// --- Packet Types ---
#define TYPE_DATA 0x01
#define TYPE_ACK 0x02
#define TYPE_CMD 0x03

// --- Binary Packet Structure (Byte-Aligned) ---
// Total Header Size: 1 + 1 + 1 + 2 + 1 + 1 + 4 = 11 Bytes
struct __attribute__((packed)) MeshHeader {
  uint8_t type;       // Msg Type (Data, Ack, Cmd)
  uint8_t senderId;   // Source Device ID
  uint8_t targetId;   // Destination Device ID
  uint16_t packetId;  // Unique Sequence Number
  uint8_t hopCount;   // Current Hop Count (TTL)
  uint8_t payloadLen; // Length of encrypted payload
  uint32_t iv;        // Initialization Vector for Encryption (Nonce)
  uint32_t crc;       // CRC32 Checksum of the Header + Payload
};

// Max LoRa Payload is 255. Header is ~15. Safe payload ~200.
#define MAX_PAYLOAD_SIZE 200

struct __attribute__((packed)) MeshPacket {
  MeshHeader header;
  uint8_t payload[MAX_PAYLOAD_SIZE];
};

#endif
