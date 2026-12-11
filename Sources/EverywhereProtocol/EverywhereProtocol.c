#include "EverywhereProtocol.h"

#include <CommonCrypto/CommonHMAC.h>

void UAEAnswerChallenge(const uint8_t *key, const uint8_t *challenge, uint16_t port, uint8_t *result) {
    const uint8_t portBytes[2] = {(uint8_t)(port >> 8), (uint8_t)port};
    CCHmacContext context;
    CCHmacInit(&context, kCCHmacAlgSHA256, key, UAE_KEY_SIZE);
    CCHmacUpdate(&context, challenge, 32);
    CCHmacUpdate(&context, portBytes, sizeof(portBytes));
    CCHmacFinal(&context, result);
}

int UAEIsEqual(const uint8_t *first, const uint8_t *second) {
    uint8_t difference = 0;
    for (int index = 0; index < 32; index++) difference |= first[index] ^ second[index];
    return difference == 0;
}
