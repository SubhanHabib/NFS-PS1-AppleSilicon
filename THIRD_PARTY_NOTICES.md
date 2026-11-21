# Software included in the private build

PCSX-ReARMed and its built-in GPU, SPU, CD and HLE console services are built from libretro/pcsx_rearmed at 7b0e8f8fadfbce3d170d195b9d9eecaabfa08c8e. The PCSX core is GPL-2.0-or-later. Retain the source tree, copyright notices and licenses of its components, including the libretro-common utility files. The Apple build replaces the CPU execution entry points with revision-specific static native translations. The reference recorder is a separate development tool.

High Stakes function boundaries come from mayhemdotcpp/nfs4-recomp at ae8517ac3504aec781b6d55539e2cac046ad0b6c (GPLv3), credited upstream to NFSHS-PSX-decomp. Only the private generator reads these maps. The player does not link RecompOne, Roslyn, Silk.NET or PS1Recomp. The owner's Twin Rings icon and Mac icon conversion script come from their local PS3 launcher at 3be5283.

Original disc content belongs to its respective owners. The player imports its media locally.

PCSX-ReARMed's sjisfont.h credits the public-domain Shinonome font, including work by Yasuyuki Furukawa, Toshihiro Takada and the efont project. The console firmware used here is PCSX-ReARMed's own HLE. The private Apple packages include the core COPYING text. The pinned High Stakes project's RecompOne dependency has an MIT license. The inspected PS1Recomp alternative is GPL-3.0-or-later. The Apple Files picker is implemented in Swift. The shared RecompGamepad touch layout and floating-stick implementation are adapted from the owner's inFAMOUSreborn iOS touch_pad.mm at 7da6c1e, also used by NFSPS3Recomp. The package includes the PS1 controller mapping and AppKit support. The owner's Open-Unleashed ios-port checkout at 8f3d650 served as an additional platform reference.
