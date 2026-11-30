// SPDX-License-Identifier: MIT
#include <libusb.h>
#include <stdio.h>
#include <time.h>
int main(void){
  libusb_context*c; libusb_init(&c);
  libusb_device_handle*h=libusb_open_device_with_vid_pid(c,0x0499,0x1031);
  if(!h){printf("open failed\n");return 1;}
  int r=libusb_claim_interface(h,0); printf("claim interface 0: %s\n",libusb_error_name(r)); if(r){libusb_close(h);return 1;}
  unsigned char buf[64]; int got,total=0; time_t end=time(NULL)+3;
  while(time(NULL)<end){ r=libusb_bulk_transfer(h,0x82,buf,64,&got,500);
    if(r==0&&got>0){ total++; printf("IN %d bytes: ",got); for(int i=0;i<got;i++)printf("%02x ",buf[i]); printf("\n"); if(total>12)break;}
    else if(r!=LIBUSB_ERROR_TIMEOUT){printf("read: %s\n",libusb_error_name(r));break;} }
  printf("transfers received: %d\n",total);
  libusb_release_interface(h,0); libusb_close(h); libusb_exit(c); return 0;}
