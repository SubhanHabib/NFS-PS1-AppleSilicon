"""Replay the native acceptance run on a simulator with the US disc already imported."""
import argparse
import os
from pathlib import Path
import subprocess
import time
from record import SINGLE, SAVE_RESULTS, LOAD, RACE_END

APP = 'org.nfsrecomp.ps1'

def sim(*args, **kwargs):
    return subprocess.run(['xcrun', 'simctl', *args], **kwargs)

def main(udid, mode):
    data = Path(sim('get_app_container', udid, APP, 'data', capture_output=True, text=True, check=True).stdout.strip())
    receipt = data / 'Library/Application Support/NFS PS1/high-stakes/receipt.json'
    if not receipt.exists():
        raise SystemExit('Import the complete High Stakes CUE/BIN folder through the launcher first.')
    sim('terminate', udid, APP, capture_output=True)
    proof = data / 'Library/Caches/PS1-Proof/high-stakes'
    proof.mkdir(parents=True, exist_ok=True)
    for name in ('frame', 'test-pad'):
        (proof / name).unlink(missing_ok=True)
    route = LOAD if mode == 'load' else SINGLE + ' ' + SAVE_RESULTS
    env = dict(os.environ, SIMCTL_CHILD_PS1_EVIDENCE='1', SIMCTL_CHILD_PS1_TEST_BATCH='12',
               SIMCTL_CHILD_PS1_TEST_DRIVE='0' if mode == 'load' else '1',
               SIMCTL_CHILD_PS1_TEST_LAUNCH='high-stakes', SIMCTL_CHILD_PS1_TEST_PAD=route.replace(' ', ','))
    sim('launch', udid, APP, env=env, check=True)
    end = 5500 if mode == 'load' else RACE_END
    deadline = time.monotonic() + 1200
    while time.monotonic() < deadline:
        try:
            if int((proof / 'frame').read_text()) >= end:
                break
        except (FileNotFoundError, ValueError):
            pass
        time.sleep(0.5)
    else:
        raise SystemExit('Native run did not reach its evidence frame. Inspect the launcher for its diagnostic.')
    if mode == 'race':
        card = receipt.parents[1] / 'Cards/high-stakes/SLUS-00826_1.mcd'
        if b'BASLUS-00826NFS4' not in card.read_bytes()[:2048]:
            raise SystemExit('The game did not create its save directory entry.')
    print(proof)

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('simulator_udid')
    parser.add_argument('mode', choices=('race', 'load'))
    args = parser.parse_args()
    main(args.simulator_udid, args.mode)
