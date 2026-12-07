// listen: reads a few transfers from a USB-MIDI style bulk IN endpoint and prints the raw
// 4-byte USB-MIDI packets. Useful for capturing test data from a new keyboard.
//
//   tools/usb-probe/listen 0x1031                 # interface 0, endpoint 0x82
//   tools/usb-probe/listen 0x1031 0 0x81          # explicit interface and endpoint
//
// Claims the interface, so it only works while no driver owns it: remove the Legacy MIDI
// driver (or switch the keyboard off and on with the driver disabled) first.
//
// SPDX-License-Identifier: GPL-3.0-or-later

#include <libusb.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

int main(int argc, char** argv)
{
    if (argc < 2) {
        fprintf(stderr, "usage: %s <product id> [interface, default 0] [endpoint, default 0x82]\n", argv[0]);
        return 2;
    }
    const unsigned pid = (unsigned)strtoul(argv[1], NULL, 0);
    const int iface = argc > 2 ? atoi(argv[2]) : 0;
    const unsigned char ep = argc > 3 ? (unsigned char)strtoul(argv[3], NULL, 0) : 0x82;

    libusb_context* ctx = NULL;
    if (libusb_init(&ctx) != 0) { fprintf(stderr, "libusb_init failed\n"); return 1; }
    libusb_device_handle* h = libusb_open_device_with_vid_pid(ctx, 0x0499, (uint16_t)pid);
    if (h == NULL) { fprintf(stderr, "device 0499:%04x not found\n", pid); libusb_exit(ctx); return 1; }

    int r = libusb_claim_interface(h, iface);
    if (r != 0) {
        fprintf(stderr, "could not claim interface %d (%s); is a driver using it?\n", iface, libusb_error_name(r));
        libusb_close(h);
        libusb_exit(ctx);
        return 1;
    }

    printf("listening on endpoint 0x%02x for 5 seconds; play some keys\n", ep);
    unsigned char buf[512];
    int transfers = 0;
    const time_t end = time(NULL) + 5;
    while (time(NULL) < end && transfers < 50) {
        int got = 0;
        r = libusb_bulk_transfer(h, ep, buf, sizeof buf, &got, 500);
        if (r == 0 && got > 0) {
            transfers++;
            printf("IN %3d bytes:", got);
            for (int i = 0; i + 3 < got; i += 4) {
                if (buf[i] == 0 && buf[i + 1] == 0 && buf[i + 2] == 0 && buf[i + 3] == 0) continue;  // padding
                printf("  %02x %02x %02x %02x", buf[i], buf[i + 1], buf[i + 2], buf[i + 3]);
            }
            printf("\n");
        } else if (r != LIBUSB_ERROR_TIMEOUT) {
            fprintf(stderr, "read failed: %s\n", libusb_error_name(r));
            break;
        }
    }
    printf("%d transfer(s) received\n", transfers);
    libusb_release_interface(h, iface);
    libusb_close(h);
    libusb_exit(ctx);
    return 0;
}
