"""Read-only access to a raw PS1 disc image: list files, read them, find MIPS code."""
import argparse, hashlib, re, struct
from pathlib import Path


def cue_of(folder):
    cues = [c for c in Path(folder).glob('*.cue') if not c.name.startswith('._')]  # skip exFAT AppleDouble files
    if len(cues) != 1: raise ValueError(f'One retail CUE is required in {folder}')
    return cues[0]


class Disc:
    def __init__(self, folder):
        self.cue = cue_of(folder)
        name = re.search(r'FILE\s+"([^"]+)"\s+BINARY', self.cue.read_text(errors='replace'), re.I).group(1)
        self.image = (self.cue.parent/name).open('rb')
        root = self.data(16, 2048)
        if root[:6] != b'\1CD001': raise ValueError('Not an ISO9660 MODE2/2352 disc')
        self.files = {}
        self._walk(*self._extent(root[156:190]), '')

    def data(self, sector, size):
        self.image.seek(sector*2352)
        raw = self.image.read((size+2047)//2048*2352)
        return b''.join(raw[i+24:i+2072] for i in range(0, len(raw), 2352))[:size]

    @staticmethod
    def _extent(record):
        return struct.unpack_from('<I', record, 2)[0], struct.unpack_from('<I', record, 10)[0]

    def _walk(self, sector, size, prefix):
        directory, offset = self.data(sector, size), 0
        while offset < len(directory):
            length = directory[offset]
            if not length:
                offset += 2048-offset % 2048
                continue
            record = directory[offset:offset+length]
            offset += length
            name = record[33:33+record[32]]
            if name in (b'\0', b'\1'): continue
            path = prefix+name.decode('ascii', 'replace').split(';')[0]
            if record[25] & 2: self._walk(*self._extent(record), path+'/')
            else: self.files[path] = self._extent(record)

    def read(self, name):
        return self.data(*self.files[name])

    def boot(self):
        text = self.read('SYSTEM.CNF').decode('ascii', 'replace')
        return re.search(r'BOOT\s*=\s*cdrom:[\\/]*([^;\s]+)', text, re.I).group(1).replace('\\', '/')


def code_score(data):
    """How many function returns and stack frames a block holds, at word alignment."""
    n = len(data)//4
    words = struct.unpack(f'<{n}I', data[:n*4])
    return sum(w == 0x03e00008 for w in words), sum(w >> 16 == 0x27bd and w & 0x8000 != 0 for w in words)


def report(folder):
    disc = Disc(folder)
    print('boot', disc.boot(), '|', len(disc.files), 'files')
    for name, (sector, size) in sorted(disc.files.items(), key=lambda f: f[1][0]):
        if size > 32 << 20: print(f'{name} {size} (skipped, large)'); continue
        data = disc.read(name)
        returns, frames = code_score(data)
        if data[:8] == b'PS-X EXE':
            pc, _, load, length = struct.unpack_from('<IIII', data, 16)
            print(f'{name} {size} PS-X EXE pc={pc:08x} load={load:08x} size={length:x} returns={returns} frames={frames} sha256={hashlib.sha256(data).hexdigest()}')
        elif data[:4] == b'MWo1':  # CodeWarrior overlay, loaded whole, header included
            print(f'{name} {size} overlay load={struct.unpack_from("<I", data, 8)[0]:08x} returns={returns} frames={frames} sha256={hashlib.sha256(data).hexdigest()}')
        elif returns >= 8 and frames >= 8:
            print(f'{name} {size} code? returns={returns} frames={frames} head={data[:16].hex()}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('disc', type=Path)
    parser.add_argument('--files', action='store_true')
    args = parser.parse_args()
    if args.files:
        for name, (sector, size) in Disc(args.disc).files.items(): print(sector, size, name)
    else: report(args.disc)
