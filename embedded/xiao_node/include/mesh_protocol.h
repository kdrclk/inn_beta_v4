/*
 * Custom Industrial Mesh Protocol Header
 * Shared between Node and Gateway
 */

#ifndef MESH_PROTOCOL_H
#define MESH_PROTOCOL_H

#include <stdint.h>

// --- Network Config ---
#define GATEWAY_ADDR 0x00000000
#define BROADCAST_ADDR 0xFFFFFFFF
#define MAX_HOPS 5
#define MAX_PAYLOAD_SIZE 200

// --- Packet Types ---
#define TYPE_DATA 0x01
#define TYPE_ACK 0x02
#define TYPE_CMD 0x03
#define TYPE_BEACON 0x04
// --- Payload Data Types ---
#define DATA_TYPE_SENSOR 0x01   // [Temp][Hum][Bat]
#define DATA_TYPE_ACTUATOR 0x02 // [Status(0/1)]

// --- Packet Structure ---
#pragma pack(push, 1) // Ensure no padding bytes

struct MeshHeader {
  uint32_t senderId; // Changed to 32-bit for Unique ID
  uint32_t targetId; // Changed to 32-bit
  uint16_t packetId; // For duplicate detection / ACK
  uint8_t hopCount;  // TTL
  uint8_t type;
  uint8_t payloadLen;
  uint32_t iv;  // Initialization Vector (Nonce) for AES
  uint32_t crc; // Integrity Check
};

struct MeshPacket {
  MeshHeader header;
  uint8_t payload[MAX_PAYLOAD_SIZE];
};

#pragma pack(pop)

#endif
