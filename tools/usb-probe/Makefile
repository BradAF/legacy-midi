# Builds the libusb probe tools. Requires libusb: brew install libusb
LIBUSB_CFLAGS := $(shell pkg-config --cflags libusb-1.0 2>/dev/null || echo -I/opt/homebrew/include/libusb-1.0)
LIBUSB_LIBS   := $(shell pkg-config --libs libusb-1.0 2>/dev/null || echo -L/opt/homebrew/lib -lusb-1.0)
CFLAGS := -Wall -Wextra -O2 $(LIBUSB_CFLAGS)

all: dump-descriptors listen
%: %.c
	$(CC) $(CFLAGS) $< $(LIBUSB_LIBS) -o $@
clean:
	rm -f dump-descriptors listen
.PHONY: all clean
