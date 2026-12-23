"""Lift offline code ranges and observed dynamic targets to fixed native call sites."""
from collections import defaultdict
import json, hashlib, struct
from pathlib import Path
from homebrew import TITLES
from iso import Disc
from retail import RETAIL
from sweep import sweep, kernel_sites, patch_sites, patched_constants
from reference import original
import re


def data_file(folder, name):
    """Read a known retail ISO9660 root file from the verified MODE2/2352 image."""
    path=next(folder.glob('*.bin'))
    with path.open('rb') as disc:
        def data(sector, n):
            disc.seek(sector*2352)
            raw=disc.read(((n+2047)//2048)*2352)
            return b''.join(raw[i+24:i+2072] for i in range(0,len(raw),2352))[:n]
        def extent(r):
            return data(struct.unpack_from('<I',r,2)[0],struct.unpack_from('<I',r,10)[0])
        directory=extent(data(16,2048)[156:190])
        off=0
        while off<len(directory):
            length=directory[off]
            if not length:
                off+=2048-off%2048
                continue
            rec=directory[off:off+length]
            if rec[33:33+rec[32]].decode('ascii').split(';')[0]==name: return extent(rec)
            off+=length
    raise ValueError(f'Missing {name}')


def ops(core):
    text=original(core,'libpcsxcore/psxinterpreter.c')
    def table(name):
        start=text.index('= {',text.index(f'*{name}[64])',text.index('OP(psxHLE)')))+3
        return re.findall(r'\w+',text[start:text.index('};',start)])
    main,special=table('psxBSC'),table('psxSPC')
    assert len(main)==len(special)==64
    def decode(word):
        op=word>>26
        fn=main[op] if op else special[word&63]
        if fn in ('psxMULT','psxMULTU','psxDIV','psxDIVU','psxMFHI','psxMFLO','gteLWC2','gteSWC2','psxCOP2'):
            fn+='_stall'
        return fn
    return decode


def lift_static(slug, disc):
    """Take a retail title's code from its disc alone. No recording needed."""
    sites={(pc,word):0 for pc,word in kernel_sites().items()}
    programs=[]
    for i,(file,digest,load) in enumerate(RETAIL[slug]['code'],1):
        content=disc.read(file)
        if hashlib.sha256(content).hexdigest()!=digest: raise ValueError(f'Different retail revision: {file}')
        entries=[]
        sites.update({(pc,word):0 for pc,word in patch_sites(content).items()})
        if content[:8]==b'PS-X EXE':
            entry,_,load,size=struct.unpack_from('<IIII',content,16)
            entries,content=[entry],content[2048:2048+size]
        elif content[:4]==b'MWo1': load,=struct.unpack_from('<I',content,8)
        code={pc&0x1fffffff:word for pc,word in sweep(load,content,entries).items()}
        programs.append((load,content,code))
        sites.update({(pc,word):i for pc,word in code.items()})
    # A constant that the program rewrites keeps its opcode; the routine reads the constant at run time.
    main=programs[0][2]
    for i,(load,content,code) in enumerate(programs,1):
        for pc in patched_constants(load,content,{**main,**code}):
            owner,word=(i,code[pc]) if pc in code else (1,main[pc])
            sites.pop((pc,word),None)
            sites[(pc,word&0xffff0000)]=owner|PATCHED
    return sites


PATCHED=1<<31  # Site.overlay flag, as in native/Dispatch.h


def add_traces(sites, traces):
    for trace in traces:
        for pc,word in struct.iter_unpack('<II',trace.read_bytes()):
            sites.setdefault((pc&0x1fffffff,word),0)


def lift(work, core, folder, slug, project):
    sites={}
    def span(base, payload, start, size, overlay):
        offset=start-base
        if offset<0 or size<0 or offset+size>len(payload): raise ValueError(f'Invalid code span {start:x}+{size:x}')
        for addr in range(start,start+size-3,4):
            word=struct.unpack_from('<I',payload,addr-base)[0]
            sites[(addr & 0x1fffffff,word)]=overlay
    if slug=='high-stakes':
        known={'SLUS_008.26':'66cff70e3cf9edcfd315b6f0ecacb32a9d9a8a2319181fcb4293649a2d9c7941',
               'FRONT.BIN':'5c7befacea6e7ca6e3cc22788558bd15293afa396e60baf0b782db2c82f40fcf',
               'NFS4.EXE':'4411443cdbd04cfa17c76a12d98d5bc9666497c22d44883c7d9696053d1e4311'}
        for i,(file,mapping) in enumerate(zip(known,('main','front','nfs4')),1):
            content=data_file(folder,file)
            if hashlib.sha256(content).hexdigest()!=known[file]: raise ValueError('Different retail revision')
            base=0x80010000 if i==2 else struct.unpack_from('<I',content,24)[0]
            payload=content if i==2 else content[2048:]
            maps=project/'config/funcmaps'
            for path in [maps/(mapping+'.json'),maps/'sweep'/(mapping+'.json')]:
                if not path.is_file(): continue
                entries=json.loads(path.read_text())['functions']
                for f in entries:
                    addr=int(f['address'],16); size=f.get('size',0)
                    if size: span(base,payload,addr,size,i)
    else:
        content=(work/'fixtures'/(slug+'.text')).read_bytes()
        span(0x80010000,content,0x80010000,len(content),1)
    traces=list((work/'trace'/slug).glob('sites*'))
    if slug=='high-stakes':
        for session in ('race','drive','finish','reload'):
            traces+=list((work/'trace'/session).glob('sites*'))
    add_traces(sites,traces)
    if not traces: raise ValueError('Record HLE and relocated sites on the reference build first')
    return sites


M=0xffffffff


def word_check(word,seed):
    """16 bits of a word, as native/Dispatch.h ps_word_check() computes them."""
    return ((word*((0x9e3779b1+2*seed)&M))&M)>>16


def dispatch_slot(physical):
    """native/Dispatch.c slot(): RAM mirrors share a slot."""
    p=physical&0x1fffffff
    if p&3: raise ValueError(f'Unaligned site {p:x}')
    if p<0x800000: return (p&0x1fffff)//4
    if 0x1f800000<=p<0x1f800400: return (0x200000+p-0x1f800000)//4
    if 0x1fc00000<=p<0x1fc80000: return (0x200400+p-0x1fc00000)//4
    raise ValueError(f'Site outside RAM, scratchpad and ROM: {p:x}')


def layers(slug):
    """Names for each site's layer, shown when native code is missing."""
    if slug=='high-stakes': return ['system / relocated code','boot','FRONT.BIN','NFS4.EXE']
    if slug in RETAIL: return ['system / relocated code']+[file for file,_,_ in RETAIL[slug]['code']]
    return ['system / relocated code','boot']


def write_module(out,slug,sites,decode):
    prefix=slug.replace('-','_')
    # The app keeps no instruction words. Each routine gets a 16-bit check of
    # its word. Words that share a dispatch slot must have distinct checks.
    shared=defaultdict(set)
    for pc,w in sites: shared[dispatch_slot(pc)].add(w)
    # A patched site compares the top half of the word only, and is tried first.
    for (pc,_),layer in sites.items():
        if layer&PATCHED: shared[dispatch_slot(pc)]|={w&0xffff0000 for w in shared[dispatch_slot(pc)]}
    shared=[ws for ws in shared.values() if len(ws)>1]
    seed=next(s for s in range(1<<16) if all(len({word_check(w,s) for w in ws})==len(ws) for ws in shared))
    # Routine numbers follow the address of first use, not the word's value.
    order=sorted(sites.items(),key=lambda item:(item[0][0],item[1]&PATCHED,item[1],word_check(item[0][1],seed),item[0][1]))
    # A patched constant needs a routine of its own, apart from the same word elsewhere.
    words=list(dict.fromkeys((w,layer&PATCHED) for (_,w),layer in order))
    ids={w:i for i,w in enumerate(words)}
    # Check every site the way ps_select_module() and ps_dispatch() walk them.
    first,chain={},[0]
    for i,((pc,_),_) in enumerate(order,1):
        s=dispatch_slot(pc); chain.append(first.get(s,0)); first[s]=i
    for (pc,w),layer in order:
        j=first[dispatch_slot(pc)]
        def match(site,flags): return word_check(site[1],seed)==word_check(w&0xffff0000 if flags&PATCHED else w,seed)
        while not match(*order[j-1]): j=chain[j]
        (_,got),flags=order[j-1]
        assert got==(w&0xffff0000 if flags&PATCHED else w),(slug,hex(pc))
    name=lambda i:f'ps_{prefix}_{i}'
    out.mkdir(parents=True,exist_ok=True)
    def store(file, content):
        if not file.exists() or file.read_text()!=content: file.write_text(content)
    for old in out.glob('ops_*.c'):
        if int(old.stem[4:])*1000 >= len(words): old.unlink()
    for start in range(0,len(words),1000):
        lines=['#include "native_semantics.h"']
        for i in range(start,min(start+1000,len(words))):
            word,patched=words[i]
            fn=decode(word)
            # GTE commands and HLE calls hand the whole word to a shared PCSX
            # function, so the constant would stay in the app. ps_dispatch()
            # runs a routine only for the word in r->code, so pass that.
            code='r->code' if patched or fn=='psxHLE' or (fn=='psxCOP2_stall' and word>>25&1) else f'0x{word:08x}u'
            call=f'{fn}(r,{code});'
            if fn=='psxCOP2_stall': call=f'if (!(r->CP0.n.SR & (1u<<30))) psxCOPd(r,{code}); else '+call
            lines.append(f'void {name(i)}(psxRegisters *r) {{ {call} }}')
        store(out/f'ops_{start//1000:03}.c','\n'.join(lines)+'\n')
    lines=['#include "Dispatch.h"']+[f'extern void {name(i)}(struct psxRegisters *);' for i in range(len(words))]
    lines+=['static const NativeOp routines[]={',','.join(name(i) for i in range(len(words))),'};',
            'static const uint16_t checks[]={',','.join(str(word_check(w,seed)) for w,_ in words),'};',
            'static const Site sites[]={']
    lines += [f'{{0x{pc:x},{ids[w,layer&PATCHED]},{layer}u}},' for (pc,w),layer in order]
    lines += ['};','static const char *const layers[]={'+','.join(f'"{n}"' for n in layers(slug))+'};',f'const Module ps_{prefix}_module={{"{slug}",sites,{len(sites)},checks,routines,{seed},layers}};']
    store(out/'map.c','\n'.join(lines)+'\n')
    print(f'{slug}: {len(sites)} address/word pairs, {len(words)} specialized native routines, check seed {seed}',flush=True)
