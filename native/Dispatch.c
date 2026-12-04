#include "Dispatch.h"
#include <stdlib.h>
#include <string.h>
void ps_missing(const char *,const char *,unsigned,unsigned);
static const Module *active;
static int *first, *next;
static unsigned lastOverlay;
static const char *const names[]={"system / relocated code","boot","FRONT.BIN","NFS4.EXE"};
enum { RAM=0x200000, SCRATCH=0x400, ROM=0x80000, SLOTS=(RAM+SCRATCH+ROM)/4 };
static unsigned slot(unsigned pc) {
    unsigned p=pc&0x1fffffff;
    if(p&3) return SLOTS;
    if(p<0x800000) return (p&(RAM-1))/4;
    if(p>=0x1f800000 && p<0x1f800000+SCRATCH) return (RAM+p-0x1f800000)/4;
    if(p>=0x1fc00000 && p<0x1fc00000+ROM) return (RAM+SCRATCH+p-0x1fc00000)/4;
    return SLOTS;
}
void ps_clear_module(void) {
    free(first); free(next); first=next=NULL; active=NULL; lastOverlay=0;
}
int ps_select_module(const char *id) {
    ps_clear_module();
    for(unsigned i=0;i<moduleCount;i++) if(!strcmp(modules[i]->id,id)) active=modules[i];
    if(!active) return 0;
    first=calloc(SLOTS,sizeof(*first)); next=calloc(active->count+1,sizeof(*next));
    if(!first || !next) { ps_clear_module(); return 0; }
    for(unsigned i=0;i<active->count;i++) {
        unsigned s=slot(active->sites[i].physical);
        if(s>=SLOTS) {ps_clear_module(); return 0;}
        next[i+1]=first[s]; first[s]=i+1;
    }
    return 1;
}
void ps_delay_fault(unsigned pc,unsigned word) { ps_missing(active->id,names[lastOverlay],pc,word); }
void ps_dispatch(struct psxRegisters *r,unsigned pc,unsigned word) {
    unsigned s=slot(pc);
    if(s<SLOTS && first[s]) {
        unsigned check=ps_word_check(word,active->seed);
        for(int j=first[s];j;j=next[j]) {
            const Site *site=&active->sites[j-1];
            if(active->checks[site->routine] == check) {
                if(site->overlay) lastOverlay=site->overlay;
                active->routines[site->routine](r);
                return;
            }
        }
    }
    ps_delay_fault(pc,word);
}
