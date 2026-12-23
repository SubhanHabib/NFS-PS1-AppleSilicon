"""Build a selectable multi-revision Apple app and unsigned device IPA."""
import argparse, json, os, plistlib, shutil, subprocess, zipfile
from pathlib import Path
from homebrew import ROOT, external
from build_core import TRIPLES, run
from retail import RETAIL

def project(work):
    proj=work/'xcode'; proj.mkdir(exist_ok=True)
    artwork=ROOT/'apple/Assets.xcassets/AppIcon.appiconset/TwinRings.png'
    icon=proj/'TwinRings.icns'
    if not icon.exists():
        run(['xcrun','--sdk','macosx','swift',ROOT/'tools/make_mac_icon.swift',artwork,proj/'TwinRings.iconset'])
        run(['xcrun','iconutil','-c','icns','-o',icon,proj/'TwinRings.iconset'])
    common={'PRODUCT_BUNDLE_IDENTIFIER':'org.nfsrecomp.ps1','PRODUCT_NAME':'NFSPS1','SWIFT_VERSION':'5.0','ARCHS':'arm64','ENABLE_USER_SCRIPT_SANDBOXING':'YES','SWIFT_OBJC_BRIDGING_HEADER':str(ROOT/'apple/Bridge.h'),'HEADER_SEARCH_PATHS':str(ROOT/'native'),'SWIFT_OPTIMIZATION_LEVEL':'-O','ENABLE_DEBUG_DYLIB':'NO','CLANG_ENABLE_OBJC_ARC':'YES'}
    base={'CFBundleDisplayName':'NFS PS1','CFBundleShortVersionString':'0.1','CFBundleVersion':'18','GCSupportsGameMode':True,'CFBundleIdentifier':'$(PRODUCT_BUNDLE_IDENTIFIER)','CFBundleName':'NFSPS1','CFBundlePackageType':'APPL','CFBundleExecutable':'$(EXECUTABLE_NAME)','CFBundleInfoDictionaryVersion':'6.0','LSApplicationCategoryType':'public.app-category.racing-games'}
    targets={}
    for target,mobile in [('Mobile',True),('Desktop',False),('TV',True)]:
        tv=target=='TV'
        info=dict(base)
        # Apple TV: no Files app, no orientations, no touch. Controllers drive the menus.
        if tv: info.update({'UILaunchScreen':{},'UIApplicationSceneManifest':{'UIApplicationSupportsMultipleScenes':False},'GCSupportsControllerUserInteraction':True})
        elif mobile: info.update({'UIFileSharingEnabled':True,'LSSupportsOpeningDocumentsInPlace':True,'UILaunchScreen':{},'UISupportedInterfaceOrientations~ipad':['UIInterfaceOrientationPortrait','UIInterfaceOrientationPortraitUpsideDown','UIInterfaceOrientationLandscapeLeft','UIInterfaceOrientationLandscapeRight'],'UISupportedInterfaceOrientations':['UIInterfaceOrientationPortrait','UIInterfaceOrientationLandscapeLeft','UIInterfaceOrientationLandscapeRight'],'UIApplicationSceneManifest':{'UIApplicationSupportsMultipleScenes':False}})
        else: info['CFBundleIconFile']='TwinRings'
        # An iPhone can be the Apple TV's controller (PSTouch-iOS PhonePad): Bonjour and UDP on the local network.
        if mobile: info.update({'NSLocalNetworkUsageDescription':'Connects an iPhone and an Apple TV on this network, so the phone can be the controller.','NSBonjourServices':['_nfspad._udp'],'NSBluetoothAlwaysUsageDescription':'Connects an iPhone and an Apple TV over Bluetooth, so the phone can be the controller.'})
        plist=proj/(target+'.plist'); plist.write_bytes(plistlib.dumps(info))
        settings={'INFOPLIST_FILE':str(plist)}
        for sdk in (['appletvos','appletvsimulator'] if tv else ['iphoneos','iphonesimulator'] if mobile else ['macosx']):
            settings[f'OTHER_LDFLAGS[sdk={sdk}*]']=f'$(inherited) "{work/sdk/"libPS1.a"}" -lz -framework AudioToolbox'
        sources=[{'path':str(p)} for p in [*sorted((ROOT/'apple').glob('*.swift')),ROOT/'apple/Temporal.metal',ROOT/'apple/Sound.c',ROOT/'tests/SimulatorDrive.c',proj/'Catalog.json',proj/'THIRD_PARTY_NOTICES.txt',*([] if tv else [ROOT/'apple/Assets.xcassets' if mobile else icon])]]
        # The iOS icon set is not a tvOS layered icon, so the Apple TV build has none yet.
        if tv: settings.update({'TARGETED_DEVICE_FAMILY':'3'})
        elif mobile: settings.update({'TARGETED_DEVICE_FAMILY':'1,2','ASSETCATALOG_COMPILER_APPICON_NAME':'AppIcon'})
        targets[target]={'dependencies':[*({'package':'PSTouch-iOS','product':p} for p in ['PSTouchUI','PSTouchCore','PSTouchLauncher']),{'package':'PSTouch-iOS','product':'PSTouchSaves'},{'package':'PSTouch-iOS','product':'PSTouchSavesUI'}],'type':'application','platform':'tvOS' if tv else 'iOS' if mobile else 'macOS','deploymentTarget':'27.1' if tv else '16.0' if mobile else '13.0','sources':sources,'settings':{'base':dict(common,**settings)}}
    targets['LauncherTests']={'type':'bundle.ui-testing','platform':'iOS','deploymentTarget':'16.0','sources':[{'path':str(ROOT/'tests/ui')}],'dependencies':[{'target':'Mobile'}],'settings':{'base':{'PRODUCT_BUNDLE_IDENTIFIER':'org.nfsrecomp.ps1.uitests','GENERATE_INFOPLIST_FILE':'YES','ARCHS':'arm64','TEST_TARGET_NAME':'Mobile','SWIFT_VERSION':'5.0'}}}
    spec={'name':'PS1','packages':{'PSTouch-iOS':{'path':str(ROOT.parent/'PSTouch-iOS')}},'targets':targets,'schemes':{'Mobile':{'build':{'targets':{'Mobile':'all'}},'test':{'targets':['LauncherTests']}},'Desktop':{'build':{'targets':{'Desktop':'all'}}},'TV':{'build':{'targets':{'TV':'all'}}}}}
    fp=proj/'project.json';fp.write_text(json.dumps(spec,indent=2));run(['xcodegen','generate','--spec',fp,'--project',proj])
    return proj/'PS1.xcodeproj'

def build(work,sdk,titles,out):
    proj=work/'xcode';proj.mkdir(exist_ok=True)
    stamp=work/sdk/'modules.json'
    if not stamp.exists() or json.loads(stamp.read_text())!=[s for s in titles if s]: raise ValueError('Selected catalog does not match the linked modules')
    catalog=json.loads((ROOT/'catalog.json').read_text())
    (proj/'Catalog.json').write_text(json.dumps([r for r in catalog if r['id'] in titles]))
    notices=ROOT/'THIRD_PARTY_NOTICES.md'
    core=work/'reference-core'
    (proj/'THIRD_PARTY_NOTICES.txt').write_text(notices.read_text()+'\n'+(ROOT.parent/'PSTouch-iOS/THIRD_PARTY_NOTICES.md').read_text()+'\n'+(core/'COPYING').read_text())
    xcode=project(work)
    scheme='Desktop' if sdk=='macosx' else 'TV' if sdk.startswith('appletv') else 'Mobile'
    destination={'macosx':'platform=macOS,arch=arm64','iphoneos':'generic/platform=iOS','iphonesimulator':'generic/platform=iOS Simulator','appletvos':'generic/platform=tvOS','appletvsimulator':'generic/platform=tvOS Simulator'}[sdk]
    args=['xcodebuild','-quiet','-project',xcode,'-scheme',scheme,'-configuration','Release','-destination',destination,'-derivedDataPath',work/'Derived',*(['-jobs',os.environ['PS1_JOBS']] if os.environ.get('PS1_JOBS') else []),'CODE_SIGNING_ALLOWED=NO','build']
    run(args)
    suffix='' if sdk=='macosx' else '-'+sdk
    bundle=work/'Derived/Build/Products'/('Release'+suffix)/'NFSPS1.app'
    out.mkdir(parents=True,exist_ok=True)
    if sdk=='iphoneos':
        ipa=out/'NFS-PS1-unsigned.ipa'
        from tempfile import TemporaryDirectory
        with TemporaryDirectory(dir=work) as temporary:
            app=Path(temporary)/'Payload/NFSPS1.app';shutil.copytree(bundle,app)
            if subprocess.run(['codesign','-d',app/'NFSPS1'],capture_output=True).returncode==0: run(['codesign','--remove-signature',app/'NFSPS1'])
            if subprocess.run(['codesign','-d',app/'NFSPS1'],capture_output=True).returncode==0: raise ValueError('IPA binary still signed')
            with zipfile.ZipFile(ipa,'w',zipfile.ZIP_DEFLATED,compresslevel=6) as z:
                for file in sorted(app.rglob('*')):
                    if file.is_file():
                        entry=zipfile.ZipInfo(str(file.relative_to(temporary)),date_time=(2000,1,1,0,0,0))
                        entry.create_system=3
                        entry.external_attr=(0o100755 if file.name=='NFSPS1' else 0o100644)<<16
                        z.writestr(entry,file.read_bytes(),compress_type=zipfile.ZIP_DEFLATED,compresslevel=6)
        print(ipa,ipa.stat().st_size,flush=True)
    else:
        run(['codesign','--force','--sign','-','--timestamp=none',bundle])
        if sdk=='macosx':
            run(['ditto',bundle,out/'NFSPS1.app'])
        print(bundle,flush=True)

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('private');p.add_argument('--sdk',required=True,choices=TRIPLES)
    p.add_argument('--output',required=True);p.add_argument('--titles',default=','.join(['high-stakes',*RETAIL,'vector-run','signal-grid']));a=p.parse_args()
    build(external(a.private),a.sdk,a.titles.split(','),external(a.output))
