"""Lift offline code ranges and observed dynamic targets to fixed native call sites."""
from collections import defaultdict
import json, hashlib, struct
from pathlib import Path
from homebrew import TITLES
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
    for trace in traces:
        for pc,word in struct.iter_unpack('<II',trace.read_bytes()):
            sites.setdefault((pc&0x1fffffff,word),0)
    if not traces: raise ValueError('Record HLE and relocated sites on the reference build first')
    return sites


def write_module(out,slug,sites,decode):
    prefix=slug.replace('-','_')
    words=sorted({w for _,w in sites})
    ids={w:i for i,w in enumerate(words)}
    name=lambda i:f'ps_{prefix}_{i}'
    out.mkdir(parents=True,exist_ok=True)
    def store(file, content):
        if not file.exists() or file.read_text()!=content: file.write_text(content)
    for old in out.glob('ops_*.c'):
        if int(old.stem[4:])*1000 >= len(words): old.unlink()
    for start in range(0,len(words),1000):
        lines=['#include "native_semantics.h"']
        for i in range(start,min(start+1000,len(words))):
            word=words[i]
            fn=decode(word)
            call=f'{fn}(r,0x{word:08x}u);'
            if fn=='psxCOP2_stall': call='if (!(r->CP0.n.SR & (1u<<30))) psxCOPd(r,0x%08xu); else '%word+call
            lines.append(f'void {name(i)}(psxRegisters *r) {{ {call} }}')
        store(out/f'ops_{start//1000:03}.c','\n'.join(lines)+'\n')
    lines=['#include "Dispatch.h"']+[f'extern void {name(i)}(struct psxRegisters *);' for i in range(len(words))]
    lines+=['static const NativeOp routines[]={',','.join(name(i) for i in range(len(words))),'};',
            'static const uint32_t signatures[]={',','.join(f'0x{~w & 0xffffffff:x}' for w in words),'};',
            'static const Site sites[]={']
    lines += [f'{{0x{pc:x},{ids[w]},{layer}}},' for (pc,w),layer in sorted(sites.items())]
    lines += ['};',f'const Module ps_{prefix}_module={{"{slug}",sites,{len(sites)},signatures,routines}};']
    store(out/'map.c','\n'.join(lines)+'\n')
    print(f'{slug}: {len(sites)} address/word pairs, {len(words)} specialized native routines',flush=True)
