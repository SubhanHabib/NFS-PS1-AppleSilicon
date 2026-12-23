"""Retail discs whose code is lifted from the disc alone, with no recording.

code: (file on the disc, its SHA-256, load address). A PS-X EXE and a CodeWarrior
overlay (MWo1) carry their own load address.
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
    'need-for-speed-iii': {
        'boot': 'SLES_011.54',
        'code': [('SLES_011.54', 'f7cc694a087de4bf55180e2c90e1251687c8d2bdaf97d638d90dea5b070861b7', None),
                 ('FRONT.BIN', '0fb0c95a553e3843c73b6aa71745ed6260ec77269bbee667f2639d84a33ac5cb', 0x80010008)],
    },
    # Everything but the core is in overlays: the race, the menus, the loader and one per game mode.
    'porsche-unleashed': {
        'boot': 'SLUS_011.04',
        'code': [('SLUS_011.04', '4ad96e4f78f4f8e3eb885b0b751cfdf21f36a8c54fab48d767b4f892a6b3b7aa', None),
                 ('CDEURO/BIN/INGAME.BIN', '677686f3b352a5223dd3c800523b329c988d05c3a2bb7ed270aa0515cc86c5d8', None),
                 ('CDEURO/BIN/OUTGAME.BIN', '8c9fe411a43716c2fe637ca9b294f97b1c6f766fa5e4d487c1bbed9d8ee293e1', None),
                 ('CDEURO/BIN/GAMEINIT.BIN', '6eb380ff9828b3fe35337e848f2f8cb458d15c2d878d555e20b17e5189df0c6e', None),
                 ('CDEURO/BIN/TRY.BIN', '8d3a790301e0e9e622ffa1d39ff35bc1b2247669cd16825538e1db6145b154de', None),
                 ('CDEURO/BIN/RACE.BIN', 'f091298c7325cf792dcc2ac870215652f03d456e86d5fd479761d603a9162817', None),
                 ('CDEURO/BIN/CTF.BIN', '029dcd50156b67bc3f61e5c93ccabe80de6754391e8d3cd0a32fc2e4cb0579ea', None),
                 ('CDEURO/BIN/DRACE.BIN', 'b78e91f78bfd1aa256f5e885979c9dea9d133e68a36de4852140ca35a36d12f2', None),
                 ('CDEURO/BIN/PEVT.BIN', '4d407867efd95477ee24c080d6f7a46253ebbdef88210245572411779b4965fd', None),
                 ('CDEURO/BIN/CR.BIN', '23c4fde350383332dd117444341d1a31ec962b8cf238eca44203559a91e2e1a1', None),
                 ('CDEURO/BIN/WE.BIN', 'b57fbfc9237fcf98d830289a735d25945dfe28dae6061852ab31f90fc2e6b473', None),
                 ('CDEURO/BIN/ETT.BIN', '0e0ab945c0d157ace9f6f86bbac23d4511ccc1663b6ffe6160f858205a4c6975', None),
                 ('CDEURO/BIN/CHASE.BIN', 'bf528d7d756337f89275ea00e507fe61ecb45ee013c26f585a8df7df71c66646', None),
                 ('CDEURO/BIN/TDRIVER.BIN', '4d1bae21481e3ce8bf08edc2ee3ae458217e0bd347880c016b786893c0e28f15', None),
                 ('CDEURO/BIN/DEMOS.BIN', 'ba304289726c5931c41896eda85a8da6bdee321ffecc99f2739f2fee200b9599', None),
                 ('CDEURO/BIN/MPEV.BIN', '1d99691d5069d6ee3b4387cee2b4e72f6575a173c2f5e7ed78bdc00272fb97d3', None),
                 ('CDEURO/BIN/MTDRIVER.BIN', 'ce3e8d9eb3b49f8838fd40c647634d284d9a70afdd65ddf3898ad89d658426cb', None),
                 ('CDEURO/BIN/MQRACE.BIN', '903441416f185eb5fea1fa40dbff73d811a339507c632fb2708b54534ad8f967', None)],
    },
}
