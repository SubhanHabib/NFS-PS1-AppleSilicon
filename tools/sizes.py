"""Measure archive deltas by relinking the same device launcher with each group of titles."""
import argparse, json, os, shutil
from pathlib import Path
from homebrew import ROOT, external
from build_core import flags, run
from package import build

def measure(work, output):
    root=work/'measurement'; root.mkdir(exist_ok=True)
    core=work/'iphoneos/core-arm64'
    if not (root/'reference-core').exists(): (root/'reference-core').symlink_to(work/'reference-core',target_is_directory=True)
    ids=json.loads((work/'iphoneos/modules.json').read_text())
    ios=root/'iphoneos';ios.mkdir(exist_ok=True)
    sizes={}
    # Independently link each title against the empty baseline and also link the full set.
    for label,titles in [('shared',[])]+[(s,[s]) for s in ids]+[('all',ids)]:
        names=['ps_'+s.replace('-','_')+'_module' for s in titles]
        registry=ios/'registry.c'
        registry.write_text('#include "Dispatch.h"\n'+'\n'.join('extern const Module '+n+';' for n in names)+'\nconst Module *const modules[]={'+','.join(['&'+n for n in names]+['0'])+'};\nconst unsigned moduleCount='+str(len(names))+';\n')
        run(['xcrun','clang',*flags('iphoneos'),'-I'+str(ROOT/'native'),'-O2','-c',registry,'-o',ios/'registry.o'])
        objects=work/'iphoneos/objects'
        files=[objects/'Player.o',objects/'Dispatch.o',ios/'registry.o']
        for s in titles: files.extend(sorted(objects.glob(s+'_*.o')))
        run(['xcrun','libtool','-static','-o',ios/'libPS1.a',core/'hardware.a',*files])
        (ios/'modules.json').write_text(json.dumps(titles))
        into=root/'artifacts'/label
        build(root,'iphoneos',titles,into)
        sizes[label]=(into/'NFS-PS1-unsigned.ipa').stat().st_size
    results={'compressedIPABytes':sizes,'incrementOverSharedBytes':{s:sizes[s]-sizes['shared'] for s in ids}}
    output.write_text(json.dumps(results,indent=2)+'\n')
    print(results)

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('private');p.add_argument('output',type=Path);a=p.parse_args();measure(external(a.private),a.output)
