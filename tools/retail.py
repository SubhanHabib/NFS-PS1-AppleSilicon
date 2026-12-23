"""Retail discs whose code is lifted from the disc alone, with no recording.

code: (file on the disc, its SHA-256, load address). A PS-X EXE carries its own load address.
"""
RETAIL = {
    'need-for-speed': {
        'boot': 'SLES_002.23',
        'code': [('SLES_002.23', '2dc64e5dff334f06e46963cb54b06e2c780d6a9d2f2d8a2c0a2a0def6349e2fb', None)],
    },
    # The menus. The program leaves room for them at the start of its own memory.
    'need-for-speed-ii': {
        'boot': 'SLES_006.58',
        'code': [('SLES_006.58', '316de785230406f44418b8b476b4e17dc16ca223336f0071eaf3fba5de667d52', None),
                 ('FRONT.BIN', '312939d5584987a82315819bac602f7c5dbd70e0e78b13e46eca90cbf426c6c0', 0x80010008)],
    },
}
