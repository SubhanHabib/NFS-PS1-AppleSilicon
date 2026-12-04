"""Record HLE and relocated code in the development reference core for the private build."""
import argparse, os, subprocess, shutil, tempfile
from pathlib import Path
from homebrew import external, master, TITLES
from reference import build

TEST_DRIVE='210:220:8 440:450:8 680:690:1 1000:1015:1 1250:1260:1 1600:1610:1 1960:1970:1 2200:2210:1 2440:2450:1 2700:2720:1 3000:3350:1 3600:15999:1'
SINGLE='210:220:8 440:450:8 680:690:1 1000:1015:1 1250:1260:1 1600:1610:1 1750:1760:20 1960:1970:1 2200:2210:1 2440:2450:1 2700:2720:1 3000:3010:1 3340:3350:1 3600:3610:1 3850:3860:1 4000:4700:1 4780:4788:20 4850:4858:20 4940:4948:1 5140:5148:1 5380:5388:20 5480:5488:20 5590:5598:1 5730:5738:40 5800:5808:1 6050:6058:200 6230:6238:200 6420:6428:10 6550:6558:10 6700:6708:1 6950:6958:1 7200:7208:1 7500:7510:1 7770:7780:1'

# From Race Statistics back to the main menu, then Game Options > Memory Card > Save.
# The DualShock acceptance drive reaches the results screen before this sequence.
SAVE_RESULTS='65358:65366:1 66497:66505:20 66607:66615:20 66737:66745:1 67017:67025:20 67147:67155:20 67277:67285:20 67417:67425:1 67797:67805:1 68217:68225:1'
RACE_END=70000
# At a fresh boot, explicitly select Load and confirm Yes on the game prompt.
LOAD='210:220:8 440:450:8 680:690:1 1000:1015:1 1250:1260:1 3000:3008:20 3100:3108:20 3250:3258:1 3500:3508:20 3600:3608:20 3700:3708:20 3850:3858:1 4150:4158:10 4300:4308:1 4650:4658:40 4800:4808:1'


def record(work,disc):
    build(work)
    def trace(slug,name,cue,count,actions,drive=False,card=None):
        out=work/'trace'/name
        out.mkdir(parents=True,exist_ok=True)
        with tempfile.TemporaryDirectory(dir=out.parent) as folder:
            trial=Path(folder)
            if card: shutil.copy2(card,trial/card.name)
            env=dict(os.environ,PS_TRACE=str(trial/'sites'))
            env.pop('PS1_DRIVE',None)
            if drive: env['PS1_DRIVE']='1'
            subprocess.run([work/'reference',slug,cue,trial,str(count),'0',*actions.split()],env=env,check=True)
            for result in trial.iterdir(): os.replace(result,out/result.name)
    for slug in TITLES:
        folder,_=master(work/'fixtures',slug)
        trace(slug,slug,folder/'Disc.cue',150,'70:85:81 94:100:8')
    cues=[c for c in disc.glob('*.cue') if not c.name.startswith('._')]  # skip exFAT AppleDouble files
    if len(cues)!=1: raise ValueError('One retail CUE is required')
    trace('high-stakes','high-stakes',cues[0],3400,TEST_DRIVE)
    trace('high-stakes','race',cues[0],16000,TEST_DRIVE)
    trace('high-stakes','drive',cues[0],11500,SINGLE)
    trace('high-stakes','finish',cues[0],RACE_END,SINGLE+' '+SAVE_RESULTS,True)
    saved=next((work/'trace/finish').glob('*.mcd'))
    if b'BASLUS-00826NFS4' not in saved.read_bytes()[:2048]: raise ValueError('Retail game did not write its memory card')
    trace('high-stakes','reload',cues[0],5500,LOAD,card=saved)
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('private');p.add_argument('disc',type=Path);a=p.parse_args();record(external(a.private),a.disc.resolve())
