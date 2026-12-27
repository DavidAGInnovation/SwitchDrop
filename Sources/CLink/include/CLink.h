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
