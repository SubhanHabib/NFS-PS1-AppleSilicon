"""Retail discs whose code is lifted from the disc alone, with no recording.

code: (file on the disc, its SHA-256, load address). A PS-X EXE carries its own load address.
"""
RETAIL = {
    'need-for-speed': {
        'boot': 'SLES_002.23',
        'code': [('SLES_002.23', '2dc64e5dff334f06e46963cb54b06e2c780d6a9d2f2d8a2c0a2a0def6349e2fb', None)],
    },
}
