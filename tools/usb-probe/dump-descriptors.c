// SPDX-License-Identifier: MIT
#include <libusb.h>
#include <stdio.h>
static void hex(const unsigned char*p,int n){for(int i=0;i<n;i++)printf("%02x ",p[i]);printf("\n");}
int main(void){
  libusb_context*c; libusb_init(&c);
  libusb_device_handle*h=libusb_open_device_with_vid_pid(c,0x0499,0x1031);
  if(!h){printf("open failed\n");return 1;}
  libusb_device*d=libusb_get_device(h);
  struct libusb_device_descriptor dd; libusb_get_device_descriptor(d,&dd);
  printf("device: bcdUSB=%04x class=%d maxpkt0=%d vid=%04x pid=%04x bcdDevice=%04x nconf=%d\n",dd.bcdUSB,dd.bDeviceClass,dd.bMaxPacketSize0,dd.idVendor,dd.idProduct,dd.bcdDevice,dd.bNumConfigurations);
  unsigned char s[256];
  if(dd.iManufacturer&&libusb_get_string_descriptor_ascii(h,dd.iManufacturer,s,sizeof s)>0)printf("manufacturer: %s\n",s);
  if(dd.iProduct&&libusb_get_string_descriptor_ascii(h,dd.iProduct,s,sizeof s)>0)printf("product: %s\n",s);
  struct libusb_config_descriptor*cfg; libusb_get_active_config_descriptor(d,&cfg);
  printf("config: value=%d attrs=%02x maxpower=%dmA ninterfaces=%d\n",cfg->bConfigurationValue,cfg->bmAttributes,cfg->MaxPower*2,cfg->bNumInterfaces);
  for(int i=0;i<cfg->bNumInterfaces;i++)for(int a=0;a<cfg->interface[i].num_altsetting;a++){
    const struct libusb_interface_descriptor*id=&cfg->interface[i].altsetting[a];
    printf(" iface %d alt %d class=%02x sub=%02x proto=%02x neps=%d\n",id->bInterfaceNumber,id->bAlternateSetting,id->bInterfaceClass,id->bInterfaceSubClass,id->bInterfaceProtocol,id->bNumEndpoints);
    if(id->extra_length){printf("  iface extra (%d bytes): ",id->extra_length);hex(id->extra,id->extra_length);}
    for(int e=0;e<id->bNumEndpoints;e++){const struct libusb_endpoint_descriptor*ep=&id->endpoint[e];
      printf("  ep 0x%02x %s type=%d maxpkt=%d interval=%d\n",ep->bEndpointAddress,(ep->bEndpointAddress&0x80)?"IN ":"OUT",ep->bmAttributes&3,ep->wMaxPacketSize,ep->bInterval);
      if(ep->extra_length){printf("   ep extra (%d bytes): ",ep->extra_length);hex(ep->extra,ep->extra_length);}}
  }
  unsigned char raw[512]; int n=libusb_get_descriptor(h,LIBUSB_DT_CONFIG,0,raw,sizeof raw);
  printf("raw config (%d bytes): ",n); if(n>0)hex(raw,n);
  libusb_free_config_descriptor(cfg); libusb_close(h); libusb_exit(c); return 0;}
