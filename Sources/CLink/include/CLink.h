#pragma once
#include <stdint.h>
#include <stddef.h>

typedef struct SDLink SDLink;
enum { SD_NONE, SD_READY, SD_CONTROL, SD_MTP, SD_MULTIPLE, SD_ERROR };
int sd_probe(void);
SDLink *sd_open(int *error);
void sd_close(SDLink *);
int sd_transfer(SDLink *, int input, void *data, int count, unsigned timeout);
const char *sd_error(int code);
uint32_t sd_crc(const void *data, size_t count);
int sd_read_signed_header(const uint8_t key[32], const uint8_t input[1024], uint8_t output[1024]);
