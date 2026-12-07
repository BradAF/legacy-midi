// dump-descriptors: prints a USB device's descriptors, including the raw configuration
// descriptor (the same bytes as in Legacy MIDI's "Copy Diagnostic Info").
//
//   make -C tools/usb-probe
//   tools/usb-probe/dump-descriptors 0x1031            # Yamaha product ID
//   tools/usb-probe/dump-descriptors 0x1031 0x0499     # explicit vendor ID
//
// Reading descriptors works even while a driver owns the device.
//
// SPDX-License-Identifier: GPL-3.0-or-later

#include <libusb.h>
#include <stdio.h>
#include <stdlib.h>

static void PrintHex(const unsigned char* p, int n)
{
    for (int i = 0; i < n; i++) printf("%02x ", p[i]);
    printf("\n");
}

int main(int argc, char** argv)
{
    if (argc < 2) {
        fprintf(stderr, "usage: %s <product id> [vendor id, default 0x0499]\n", argv[0]);
        return 2;
    }
    const unsigned pid = (unsigned)strtoul(argv[1], NULL, 0);
    const unsigned vid = argc > 2 ? (unsigned)strtoul(argv[2], NULL, 0) : 0x0499;

    libusb_context* ctx = NULL;
    if (libusb_init(&ctx) != 0) { fprintf(stderr, "libusb_init failed\n"); return 1; }
    libusb_device_handle* h = libusb_open_device_with_vid_pid(ctx, (uint16_t)vid, (uint16_t)pid);
    if (h == NULL) { fprintf(stderr, "device %04x:%04x not found\n", vid, pid); libusb_exit(ctx); return 1; }
    libusb_device* dev = libusb_get_device(h);

    struct libusb_device_descriptor dd;
    libusb_get_device_descriptor(dev, &dd);
    printf("device: bcdUSB=%04x class=%02x vendor=%04x product=%04x bcdDevice=%04x configurations=%d\n",
           dd.bcdUSB, dd.bDeviceClass, dd.idVendor, dd.idProduct, dd.bcdDevice, dd.bNumConfigurations);

    unsigned char s[256];
    if (dd.iManufacturer && libusb_get_string_descriptor_ascii(h, dd.iManufacturer, s, sizeof s) > 0) printf("manufacturer: %s\n", s);
    if (dd.iProduct && libusb_get_string_descriptor_ascii(h, dd.iProduct, s, sizeof s) > 0) printf("product: %s\n", s);

    struct libusb_config_descriptor* cfg = NULL;
    if (libusb_get_active_config_descriptor(dev, &cfg) == 0) {
        printf("configuration %d: %d interface(s), max power %d mA\n",
               cfg->bConfigurationValue, cfg->bNumInterfaces, cfg->MaxPower * 2);
        for (int i = 0; i < cfg->bNumInterfaces; i++) {
            for (int a = 0; a < cfg->interface[i].num_altsetting; a++) {
                const struct libusb_interface_descriptor* id = &cfg->interface[i].altsetting[a];
                printf("  interface %d alt %d: class=%02x subclass=%02x protocol=%02x endpoints=%d\n",
                       id->bInterfaceNumber, id->bAlternateSetting, id->bInterfaceClass,
                       id->bInterfaceSubClass, id->bInterfaceProtocol, id->bNumEndpoints);
                if (id->extra_length) { printf("    class-specific (%d bytes): ", id->extra_length); PrintHex(id->extra, id->extra_length); }
                for (int e = 0; e < id->bNumEndpoints; e++) {
                    const struct libusb_endpoint_descriptor* ep = &id->endpoint[e];
                    static const char* types[] = { "control", "isochronous", "bulk", "interrupt" };
                    printf("    endpoint 0x%02x %s %s, max packet %d\n", ep->bEndpointAddress,
                           (ep->bEndpointAddress & 0x80) ? "IN " : "OUT", types[ep->bmAttributes & 3], ep->wMaxPacketSize);
                    if (ep->extra_length) { printf("      class-specific (%d bytes): ", ep->extra_length); PrintHex(ep->extra, ep->extra_length); }
                }
            }
        }
        libusb_free_config_descriptor(cfg);
    }

    unsigned char raw[1024];
    const int n = libusb_get_descriptor(h, LIBUSB_DT_CONFIG, 0, raw, sizeof raw);
    if (n > 0) { printf("raw configuration descriptor (%d bytes): ", n); PrintHex(raw, n); }

    libusb_close(h);
    libusb_exit(ctx);
    return 0;
}
