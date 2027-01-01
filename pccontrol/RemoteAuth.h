#ifndef REMOTE_AUTH_H
#define REMOTE_AUTH_H

// Password check for clients on other devices. Plain C so tests/ can build it.
//
//   client: 33\r\n
//   server: 0;;challenge;;<nonce>\r\n     or 0;;ready\r\n when no password is set
//   client: 33<hmac>\r\n
//   server: 0\r\n                         or -1;;<message>\r\n, then it closes
//
// hmac is lowercase hex HMAC-SHA256, keyed with the UTF-8 password, over
// "zxtouch-auth:" followed by the nonce. The password itself is never sent.

#include <CommonCrypto/CommonHMAC.h>
#include <arpa/inet.h>
#include <netinet/in.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>

#define ZX_AUTH_NONCE_HEX 32
#define ZX_AUTH_PROOF_HEX (CC_SHA256_DIGEST_LENGTH * 2)

static inline void zxAuthMakeNonce(char out[ZX_AUTH_NONCE_HEX + 1])
{
    uint8_t raw[ZX_AUTH_NONCE_HEX / 2];
    arc4random_buf(raw, sizeof(raw));
    for (size_t i = 0; i < sizeof(raw); i++) snprintf(out + i * 2, 3, "%02x", raw[i]);
}

static inline void zxAuthMakeProof(const char *password, const char *nonce, char out[ZX_AUTH_PROOF_HEX + 1])
{
    char message[sizeof("zxtouch-auth:") + ZX_AUTH_NONCE_HEX];
    snprintf(message, sizeof(message), "zxtouch-auth:%s", nonce);
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CCHmac(kCCHmacAlgSHA256, password, strlen(password), message, strlen(message), digest);
    for (size_t i = 0; i < sizeof(digest); i++) snprintf(out + i * 2, 3, "%02x", digest[i]);
}

static inline bool zxAuthProofMatches(const char *password, const char *nonce, const uint8_t *proof, size_t length)
{
    if (length != ZX_AUTH_PROOF_HEX) return false;
    char expected[ZX_AUTH_PROOF_HEX + 1];
    zxAuthMakeProof(password, nonce, expected);
    uint8_t difference = 0;
    for (size_t i = 0; i < ZX_AUTH_PROOF_HEX; i++) difference |= (uint8_t)expected[i] ^ proof[i];
    return difference == 0;
}

// Every command starts with a two digit task id. An HTTP request does not, so
// checking the first line stops a web page from posting commands to this port.
static inline bool zxAuthIsCommand(const uint8_t *line, size_t length)
{
    return length >= 2 && line[0] >= '0' && line[0] <= '9' && line[1] >= '0' && line[1] <= '9';
}

// Seconds an address must wait after this many wrong passwords in a row.
static inline int zxAuthDelaySeconds(unsigned failures)
{
    if (failures < 3) return 0;
    return failures >= 9 ? 60 : 1 << (failures - 3);
}

// True for 127.x and for a script on the phone that connects to the phone's own
// Wi-Fi address. Another device cannot complete a connection from that address.
static inline bool zxAuthPeerIsThisDevice(int fd, const struct sockaddr_in *peer)
{
    if ((ntohl(peer->sin_addr.s_addr) >> 24) == 127) return true;
    struct sockaddr_in local;
    socklen_t length = sizeof(local);
    memset(&local, 0, sizeof(local));
    if (getsockname(fd, (struct sockaddr *)&local, &length) != 0 || local.sin_family != AF_INET) return false;
    return local.sin_addr.s_addr == peer->sin_addr.s_addr;
}

#endif
