// Simulator acceptance driver for the US High Stakes single-race course.
// Reads the player's position and the road center from guest RAM and presses
// ordinary pad buttons and briefly exercises both DualShock sticks.
#include <TargetConditionals.h>
#if 1 // Used by simulator acceptance and by PS1_BENCH runs on any platform.
#include "../native/Player.h"
#include <stdint.h>
#include <string.h>
#include <math.h>
extern const void *retro_get_memory_data(unsigned);
static int32_t word(const uint8_t *ram,unsigned address) {
    int32_t value; memcpy(&value,ram+(address&0x1ffffc),sizeof(value)); return value;
}
static int inSecondLap, finished, lastSlice, stationary;
void ps_test_reset(void) {inSecondLap=finished=stationary=0; lastSlice=-1;}
int ps_test_finished(void) {return finished;}
uint16_t ps_test_steer(unsigned frame) {
    if(frame > 8200 && frame < 8400) ps_set_sticks(16000,0,-18000,30000);
    if(frame == 8400) ps_set_sticks(0,0,0,0);
    if(finished) return 0;
    const uint8_t *ram=retro_get_memory_data(2);
    unsigned car=word(ram,0x110ca0)&0x1fffff, road=word(ram,0x13dab4)&0x1fffff;
    int count=word(ram,0x13dabc);
    if(!car || !road || count<10 || count>6000 || car+1800>=0x200000 || road+count*32>=0x200000)return 1;
    int16_t slice; memcpy(&slice,ram+car+8,2);
    if(slice<0 || slice>=count)return 1;
    stationary=slice==lastSlice ? stationary+1 : 0;
    lastSlice=slice;
    // Select is the retail game's recover-car button. Use it when wedged on the scenery.
    if(stationary>440) {stationary=0;return 4;}
    int lap=word(ram,car+612);
    if(lap==1) inSecondLap=1;
    if(lap==2 && inSecondLap) {finished=1;return 0;}
    unsigned next=road+32*((slice+6)%count);
    double dx=(double)word(ram,next)-word(ram,car+160), dz=(double)word(ram,next+8)-word(ram,car+168);
    double fx=word(ram,car+264), fz=word(ram,car+272);
    double angle=atan2(fz*dx-fx*dz,fx*dx+fz*dz),speed=fabs(word(ram,car+192)/65536.0);
    uint16_t mask=fabs(angle)>0.065 ? (angle>0 ? 128 : 64) : 0;
    double target=fabs(angle)>0.23 ? 22 : 30;
    return mask | (speed<target ? 1 : speed>target+(target==22?1:2) ? 2 : 0);
}
#endif
