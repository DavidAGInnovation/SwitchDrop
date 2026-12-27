#include "CLink.h"
#include <libusb-1.0/libusb.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#ifdef __ARM_FEATURE_CRC32
#include <arm_acle.h>
#endif

// On macOS, shutting down the last context while the hotplug thread is
// processing a detach can deadlock darwin_exit against darwin_devices_detached.
// Keep one context for the process. It owns discovery, never an interface.
// Only an active SDLink opens a device and claims its interface.
static pthread_once_t context_once = PTHREAD_ONCE_INIT;
static libusb_context *context;
static int context_result;

static void init_context(void) {
    context_result = libusb_init_context(&context, NULL, 0);
}

static int ensure_context(void) {
    if (pthread_once(&context_once, init_context)) return LIBUSB_ERROR_OTHER;
    return context_result;
}

struct SDLink {
    libusb_device_handle *handle;
    uint8_t in, out;
};

// Only the Sphaira vendor interface is eligible. Switch Control shares the VID/PID.
static int find(SDLink *link, int *error) {
    libusb_device **devices = NULL, *found = NULL;
    ssize_t n = libusb_get_device_list(context, &devices);
    if (n < 0) { if (error) *error = (int)n; return SD_ERROR; }
    int state = SD_NONE;
    for (ssize_t i = 0; i < n; i++) {
        struct libusb_device_descriptor d;
        if (libusb_get_device_descriptor(devices[i], &d) || d.idVendor != 0x057e) continue;
        if (d.idProduct == 0x201d && !found) state = SD_MTP;
        if (d.idProduct != 0x3000) continue;
        struct libusb_config_descriptor *cfg;
        if (libusb_get_config_descriptor(devices[i], 0, &cfg)) continue;
        for (int j = 0; j < cfg->bNumInterfaces; j++) {
            if (!cfg->interface[j].num_altsetting) continue;
            const struct libusb_interface_descriptor *a = cfg->interface[j].altsetting;
            if (a->bInterfaceNumber || a->bInterfaceClass != 0xff) continue;
            if (a->bInterfaceSubClass == 0x5a && !found) state = SD_CONTROL;
            if (a->bInterfaceSubClass != 0xff || a->bInterfaceProtocol != 0xff) continue;
            uint8_t in = 0, out = 0;
            for (int k = 0; k < a->bNumEndpoints; k++) {
                const struct libusb_endpoint_descriptor *ep = &a->endpoint[k];
                if ((ep->bmAttributes & 3) != LIBUSB_TRANSFER_TYPE_BULK) continue;
                if (ep->bEndpointAddress & 0x80) in = ep->bEndpointAddress;
                else out = ep->bEndpointAddress;
            }
            if (!in || !out) continue;
            state = found ? SD_MULTIPLE : SD_READY;
            found = devices[i];
            link->in = in; link->out = out;
        }
        libusb_free_config_descriptor(cfg);
    }
    if (state == SD_READY && error) {
        *error = libusb_open(found, &link->handle);
        if (!*error) {
            *error = libusb_claim_interface(link->handle, 0);
            if (*error) { libusb_close(link->handle); link->handle = NULL; }
        }
    }
    libusb_free_device_list(devices, 1);
    return state;
}

int sd_probe(void) {
    SDLink link = {0};
    if (ensure_context()) return SD_ERROR;
    // Drain queued hotplug events without waiting or retaining removed devices.
    struct timeval now = {0, 0};
    int rc = libusb_handle_events_timeout_completed(context, &now, NULL);
    if (rc < 0 && rc != LIBUSB_ERROR_INTERRUPTED) return SD_ERROR;
    return find(&link, NULL);
}
SDLink *sd_open(int *error) {
    SDLink *link = calloc(1, sizeof(*link));
    if (!link) { *error = LIBUSB_ERROR_NO_MEM; return NULL; }
    *error = ensure_context();
    if (*error) { free(link); return NULL; }
    if (find(link, error) != SD_READY && !*error) *error = LIBUSB_ERROR_NO_DEVICE;
    if (*error) { sd_close(link); return NULL; }
    return link;
}
void sd_close(SDLink *link) {
    if (link->handle) {
        libusb_release_interface(link->handle, 0);
        libusb_close(link->handle);
    }
    free(link);
}
int sd_transfer(SDLink *link, int input, void *data, int count, unsigned timeout) {
    int sent = 0;
    int rc = libusb_bulk_transfer(link->handle, input ? link->in : link->out, data, count, &sent, timeout);
    if (input && rc == LIBUSB_ERROR_TIMEOUT && !sent) return 0;
    if (rc) return rc;
    return sent == count ? sent : LIBUSB_ERROR_IO;
}
const char *sd_error(int code) { return libusb_strerror(code); }
uint32_t sd_crc(const void *data, size_t count) {
    const uint8_t *p = data;
    uint32_t v = UINT32_MAX;
#ifdef __ARM_FEATURE_CRC32
    while (count >= 8) {
        uint64_t word;
        memcpy(&word, p, 8);
        v = __crc32cd(v, word);
        p += 8; count -= 8;
    }
    while (count--) v = __crc32cb(v, *p++);
#else
    while (count--) {
        v ^= *p++;
        for (int i = 0; i < 8; i++) v = (v >> 1) ^ ((v & 1) ? 0x82f63b78 : 0);
    }
#endif
    return ~v;
}
