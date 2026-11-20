"""Exercise the shipping Swift disc reader and its exact-revision check."""
import hashlib, json, os, shutil, subprocess, sys, tempfile, time
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'tools'))
from homebrew import external
work=external(sys.argv[1])
probe=work/'probe'
def run(path,ok=True):
    r=subprocess.run([probe,path],capture_output=True,text=True)
    assert (r.returncode==0)==ok,(r.stderr,path)
    return json.loads(r.stdout) if ok else r.stderr.strip()
def matches(info):
    return any(all(info[k]==entry[k] for k in ('boot','layout','executable')) for entry in json.loads((ROOT/'catalog.json').read_text()))
with tempfile.TemporaryDirectory(dir=work) as tmp:
    fixture=Path(tmp)/'Renamed disc';shutil.copytree(work/'fixtures/Vector Run',fixture)
    original=run(fixture);assert matches(original)
    (fixture/'Data.bin').rename(fixture/'A renamed track.bin')
    (fixture/'Disc.cue').rename(fixture/'new.cue')
    cue=fixture/'new.cue'
    cue.write_text(cue.read_text().replace('Data.bin','A renamed track.bin'))
    assert matches(run(fixture))
    music=fixture/'Music.bin';music.rename(fixture/'absent')
    assert 'Missing track' in run(fixture,False)
    (fixture/'absent').rename(music)
    with music.open('r+b') as f: f.write(b'Q')
    mutated=run(fixture);assert not matches(mutated) and mutated['executable']==original['executable']
    shutil.copy2(work/'fixtures/Vector Run/Music.bin',music)
    content=cue.read_text()
    cue.write_text(content.replace('PREGAP 00:02:00','PREGAP 00:01:74'))
    assert not matches(run(fixture))
    cue.write_text(content)
    d=fixture/'A renamed track.bin'
    with d.open('r+b') as f:
        f.seek(23*2352+24);f.write(b'D')
    mutated=run(fixture);assert not matches(mutated) and mutated['executable']!=original['executable']
    cue.write_text(content.replace('Music.bin','../Music.bin'))
    assert 'Unsupported' in run(fixture,False)
print('Passed renamed CUE/BIN, missing track, altered audio, altered index layout, different executable, and parent path rejection.')
