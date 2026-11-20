"""Master two deterministic, original mixed-mode test discs outside the checkout."""
import array
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
TITLES = {
    "vector-run": ("Vector Run", "VECT_000.01", 1, 0x02252117, 0x0281e7ff, 2),
    "signal-grid": ("Signal Grid", "GRID_000.02", 2, 0x02352a19, 0x02ccff64, 5),
}


def external(path):
    path = Path(path).resolve()
    if path == ROOT or ROOT in path.parents or path in ROOT.parents:
        raise ValueError("Private output must be outside the source checkout")
    return path


def lebe(n, width):
    return n.to_bytes(width, 'little') + n.to_bytes(width, 'big')


def record(name, sector, size, flags=0):
    body = (b'\0\0' + lebe(sector, 4) + lebe(size, 4) + bytes([126, 1, 1, 0, 0, 0, 0, flags, 0, 0])
            + lebe(1, 2) + bytes([len(name)]) + name)
    body += bytes(len(body) % 2)
    return bytes([len(body)]) + body[1:]


def filesystem(serial, exe):
    total = 300
    sectors = [bytearray(2048) for _ in range(total)]
    cnf = f'BOOT = cdrom:\\{serial};1\r\nTCB = 4\r\nEVENT = 16\r\nSTACK = 801FFF00\r\n'.encode()
    root = record(b'\0', 20, 2048, 2)
    records = root + record(b'\1', 20, 2048, 2) + record(b'SYSTEM.CNF;1', 21, len(cnf)) + record((serial+';1').encode(), 22, len(exe))
    sectors[20][:len(records)] = records
    sectors[21][:len(cnf)] = cnf
    for i in range(0, len(exe), 2048):
        sectors[22+i//2048][:2048] = exe[i:i+2048]
    pvd = sectors[16]
    pvd[:7] = b'\1CD001\1'
    pvd[8:40] = b'PLAYSTATION'.ljust(32)
    pvd[40:72] = serial.encode().ljust(32)
    pvd[80:88] = lebe(total, 4)
    pvd[120:132] = lebe(1, 2) + lebe(1, 2) + lebe(2048, 2)
    pvd[132:140] = lebe(10, 4)
    pvd[140:144] = struct.pack('<I', 18)
    pvd[148:152] = struct.pack('>I', 19)
    pvd[156:190] = root
    pvd[881] = 1
    sectors[17][:7] = b'\xffCD001\1'
    for i, endian in ((18,'<'), (19,'>')):
        sectors[i][:10] = b'\1\0' + struct.pack(endian+'IH', 20, 1) + b'\0\0'
    return sectors


def tables():
    edc, forward, back = [], [], [0]*256
    for n in range(256):
        x = n
        for _ in range(8):
            x = (x >> 1) ^ (0xd8018001 if x & 1 else 0)
        edc.append(x)
        y = (n << 1) ^ (0x11d if n & 128 else 0)
        forward.append(y)
        back[n ^ y] = n
    return edc, forward, back


EDC, FORWARD, BACK = tables()


def parity(src, major, minor, mult, inc):
    result = bytearray(2*major)
    for i in range(major):
        index = (i >> 1)*mult + (i & 1)
        a = b = 0
        for _ in range(minor):
            v = src[index]
            index = (index+inc) % (major*minor)
            a, b = FORWARD[a ^ v], b ^ v
        a = BACK[FORWARD[a] ^ b]
        result[i], result[i+major] = a, a ^ b
    return result


def bcd(n):
    return (n//10)*16 + n%10


def raw_sector(lba, data):
    body = bytearray(2352)
    body[:12] = b'\0' + b'\xff'*10 + b'\0'
    body[16:24] = bytes([0,0,8,0])*2
    body[24:2072] = data
    crc = 0
    for v in body[16:2072]:
        crc = (crc >> 8) ^ EDC[(crc ^ v) & 255]
    struct.pack_into('<I', body, 2072, crc)
    body[2076:2248] = parity(memoryview(body)[12:], 86, 24, 2, 86)
    body[2248:] = parity(memoryview(body)[12:], 52, 43, 86, 88)
    msf = lba + 150
    body[12:16] = bytes((bcd(msf//4500), bcd(msf//75%60), bcd(msf%75), 2))
    return body


def master(out, slug):
    out = external(out)
    title, serial, style, bg, ink, step = TITLES[slug]
    out.mkdir(parents=True, exist_ok=True)
    llvm = Path(os.environ.get('LLVM_BIN', '/opt/homebrew/opt/llvm/bin'))
    obj = out / (slug+'.o')
    code = out / (slug+'.text')
    flags = [f'--defsym={k}={v}' for k,v in [('STYLE',style),('BACKGROUND',bg),('MARKER',ink),('STEP_SIZE',step)]]
    subprocess.run([llvm/'llvm-mc', '-triple=mipsel-none-elf','-mcpu=mips1','-filetype=obj', *flags, ROOT/'homebrew/pad.s','-o',obj],check=True)
    subprocess.run([llvm/'llvm-objcopy','-O','binary','--only-section=.text',obj,code],check=True)
    payload = code.read_bytes()
    payload += bytes(-len(payload)%2048)
    header = bytearray(2048)
    header[:8] = b'PS-X EXE'
    struct.pack_into('<IIII',header,16,0x80010000,0,0x80010000,len(payload))
    struct.pack_into('<I',header,48,0x801fff00)
    folder = out/title
    folder.mkdir(exist_ok=True)
    with (folder/'Data.bin').open('wb') as track:
        for i, sector in enumerate(filesystem(serial,header+payload)):
            track.write(raw_sector(i,sector))
    # Original stereo PCM melody. CD image format uses little-endian samples.
    samples = array.array('h')
    for i in range(44100*4):
        period = (168,150,126,112)[(i//22050+style)%4]
        value = (abs(i%period-period//2)*4-period)*45
        samples.extend((value,value))
    if sys.byteorder != 'little':
        samples.byteswap()
    (folder/'Music.bin').write_bytes(samples.tobytes())
    (folder/'Disc.cue').write_text('FILE "Data.bin" BINARY\n  TRACK 01 MODE2/2352\n    INDEX 01 00:00:00\nFILE "Music.bin" BINARY\n  TRACK 02 AUDIO\n    PREGAP 00:02:00\n    INDEX 01 00:00:00\n')
    return folder, code.stat().st_size


if __name__ == '__main__':
    for key in TITLES:
        print(master(sys.argv[1], key))
