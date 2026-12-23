"""Find R3000 code in a loaded program without running it.

Two passes: follow the control flow from the entry point, every call target and
every pointer into the program, then take each unbroken run of valid instructions
that returns or jumps. A data word taken for code only costs a table entry. A
missed instruction stops the game, so the sweep errs towards too much.
"""
import struct

SPECIAL = {0,2,3,4,6,7,8,9,12,13,16,17,18,19,24,25,26,27,32,33,34,35,36,37,38,39,42,43}
PLAIN = {2,3,4,5,6,7,8,9,10,11,12,13,14,15,32,33,34,35,36,37,38,40,41,42,43,46,50,58}


def valid(word):
    op, fn = word >> 26, word & 63
    rs, rt, rd, sa = word >> 21 & 31, word >> 16 & 31, word >> 11 & 31, word >> 6 & 31
    if op == 0:
        if fn not in SPECIAL: return False
        if fn in (0, 2, 3): return rs == 0
        if fn in (12, 13): return True
        if fn == 8: return not (rt or rd or sa)
        if fn == 9: return not (rt or sa)
        if fn in (16, 18): return not (rs or rt or sa)
        if fn in (17, 19): return not (rt or rd or sa)
        if fn in (24, 25, 26, 27): return not (rd or sa)
        return sa == 0
    if op == 1: return rt in (0, 1, 16, 17)
    if op in (6, 7): return rt == 0
    if op == 15: return rs == 0
    if op == 16: return (rs in (0, 4) and not word & 0x7ff) or word == 0x42000010
    if op == 18: return bool(rs & 16) or (rs in (0, 2, 4, 6) and not word & 0x7ff)
    return op in PLAIN


def is_branch(word):
    op, fn = word >> 26, word & 63
    return op in (1, 2, 3, 4, 5, 6, 7) or (op == 0 and fn in (8, 9))


def sweep(base, payload, entries=()):
    """Return {address: word} for the code in payload loaded at base."""
    n = len(payload)//4
    words = struct.unpack(f'<{n}I', payload[:n*4])
    ok = [valid(w) for w in words]
    index = lambda a: ((a & 0x1fffffff)-(base & 0x1fffffff))//4 if not a & 3 else -1
    # Long zero fills decode as nops. They are padding, not code.
    i = 0
    while i < n:
        if words[i]: i += 1; continue
        j = i
        while j < n and not words[j]: j += 1
        if j-i > 16:
            for k in range(i+2, j): ok[k] = False
        i = j
    todo = [index(a) for a in entries]
    for i, w in enumerate(words):
        if ok[i] and w >> 26 == 3: todo.append(index((w & 0x3ffffff) << 2))
        if w >> 24 in (0x80, 0xa0): todo.append(index(w))
        if w == 0x03e00008: todo += [i, i+2]
    seen = set()
    while todo:
        i = todo.pop()
        while 0 <= i < n and i not in seen and ok[i]:
            seen.add(i); w = words[i]; op = w >> 26
            if is_branch(w):
                if i+1 < n: seen.add(i+1)
                if op in (2, 3): todo.append(index((w & 0x3ffffff) << 2))
                elif op: todo.append(i+1+((w & 0xffff ^ 0x8000)-0x8000))
                if op == 2 or (op == 0 and w & 63 == 8) or (op == 4 and not w >> 16 & 0x3ff): break
                i += 2
            else: i += 1
    start = 0
    while start < n:
        if not ok[start]: start += 1; continue
        end = start
        while end < n and ok[end]: end += 1
        if end-start >= 8 and any(is_branch(w) for w in words[start:end]): seen.update(range(start, end))
        start = end
    return {base+4*i: words[i] for i in seen if ok[i]}


def kernel_sites():
    """{address: word} that PCSX-ReARMed's HLE BIOS writes to low RAM and ROM (psxBiosInit at the core pin)."""
    sites = {}
    hle = lambda op, *at: sites.update((a, 0xec000000 | op) for a in at)
    hle(0, 0x1fc00000, 0x1fc00180, 0x1fc3fffc, 0x1fc65ffc, 0x1fc7ff2c, 0x100c, 0x200c, 0x300c, 0x7ffc)
    for op, at in enumerate((0xa0, 0xb0, 0xc0), 1): hle(op, at)
    hle(5, 0x8000); hle(6, 0xd30)
    chains = (0x1fc050a4, 0x1fc04fbc, 0x1fc0506c, 0x1fc04dec, 0x1a00, 0x19c8, 0x18bc, 0x1990, 0x1858,
              0x1958, 0x17f4, 0x1920, 0x1794, 0x2458, 0x49bc, 0x4a4c)
    for op, at in enumerate(chains, 8): hle(op, at)
    hle(24, *range(0x1010, 0x1410, 4))
    hle(25, *range(0x2010, 0x2410, 4), 0x43d0)
    hle(26, *range(0x3010, 0x3210, 4))
    code = {0x80: (0x3c1a0000, 0x275a0c80, 0x03400008, 0),
            0x650: (0x0000000c, 0x03e00008, 0),
            0xc80: (0,)*4+(0x8c1a0108, 0, 0x8f5a0000, 0, 0x275a0008, 0xaf5f007c, 0xaf410004, 0xaf420008, 0xaf43000c)
                   +(0,)*11+(0x40037000, 0x40026800, 0, 0xaf430080)+(0,)*16,
            0x4b70: (0x03e00008, 0), 0x4c54: (0x240e0001, 0x03e00008, 0xac0e74b8), 0x4c64: (0x03e00008, 0xac0074b8)}
    for at, words in code.items(): sites.update((at+4*i, w) for i, w in enumerate(words))
    return sites


# Sony's geometry library copies these 14 words over the start of the exception handler (two nops first).
HANDLER_PATCH = struct.pack('<14I', 0, 0, 0x241a0100, 0x8f5a0008, 0, 0x8f5a0000, 0, 0x235a0008,
                            0xaf410004, 0xaf420008, 0xaf43000c, 0xaf5f007c, 0x40026800, 0)


def patch_sites(content):
    """{address: word} a program's own library writes over the exception handler, if it holds that library."""
    if HANDLER_PATCH not in content: return {}
    return {0xc80+4*i: word for i, (word,) in enumerate(struct.iter_unpack('<I', HANDLER_PATCH))}


def patched_constants(base, payload, targets):
    """Addresses of constants the program rewrites in its own code (Porsche Unleashed sets its clip window this way).

    The pattern is lui, addiu and sh, a few instructions apart, into the low half of an
    instruction that loads a constant.
    """
    words = struct.unpack(f'<{len(payload)//4}I', payload[:len(payload)//4*4])
    found, held = set(), {}
    for i, w in enumerate(words):
        op, rs, rt, low = w >> 26, w >> 21 & 31, w >> 16 & 31, (w & 0xffff ^ 0x8000)-0x8000
        value, since = held.get(rs, (0, -9))
        if op == 15: held[rt] = ((w & 0xffff) << 16, i)
        elif op == 9 and i-since <= 8: held[rt] = (value+low, i)
        elif op == 41 and i-since <= 8:
            at = value+low & 0x1fffffff
            word = targets.get(at)
            if word is not None and word >> 26 in (8, 9, 13) and not word >> 21 & 31: found.add(at)
        elif op in (8, 9, 12, 13, 14, 32, 33, 34, 35, 36, 37, 38): held.pop(rt, None)
        elif op == 0: held.pop(w >> 11 & 31, None)
    return found


def paired_branches(sites):
    """Branches that sit in another branch's delay slot. The core pairs these up when it runs them."""
    return [a for a, w in sites.items() if is_branch(w) and is_branch(sites.get(a-4, 0))]
