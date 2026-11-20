#include "Player.h"
#include <stdio.h>
#include <string.h>
// A,B,A exercises reset of both the module table and console state in one process.
int main(int argc,char **argv) {
    if(argc!=7)return 2;
    for(int pass=0;pass<3;pass++) {
        int i=1+3*(pass%2);
        if(!ps_start(argv[i],argv[i+1],argv[i+2],NULL))goto fail;
        for(unsigned j=0;j<150;j++)if(!ps_frame(j>=70 && j<85 ? 0x81 : j>=94 && j<100 ? 8 : 0))goto fail;
        if(!ps_width()||!ps_height())goto fail;
        printf("%s %ux%u\n",argv[i],ps_width(),ps_height());
        ps_end();
    }
    return 0;
fail:fprintf(stderr,"%s\n",ps_error());return 1;
}
