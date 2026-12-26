"""Rebuild the B5 unsigned IPA using only verified, externally provided build outputs."""
from pathlib import Path
import argparse
import hashlib
import plistlib
import zipfile

BASE='56707c1c5cc5189ef5bf594c21f4c052816a0b9da3d211e7c56a4f42a916dc7e'
NATIVE='360bfd25702a5524a3854e84e3b01cd5cc8030a0867fd48cd04cd325a962a2d2'
PCK='89b2c8fb099b80d07667441bed42f17d79c4ebdce7c47b8bac9e4193ff6af441'
FINAL='dee06f5f9781409f195238af8d18a64159061253cacb6fa5df990b7519a78941'
PREFIX='Payload/HLEIG.app/'

def sha(path):
    h=hashlib.sha256()
    with path.open('rb') as source:
        for part in iter(lambda:source.read(1024*1024),b''):h.update(part)
    return h.hexdigest()

def main():
    parser=argparse.ArgumentParser()
    for key in ('base','native','pck','out'):parser.add_argument('--'+key,type=Path,required=True)
    args=parser.parse_args()
    for path,expected in ((args.base,BASE),(args.native,NATIVE),(args.pck,PCK)):
        if sha(path)!=expected:raise ValueError('Input SHA-256 '+path.name)
    replacements={PREFIX+'HLEIG':args.native,PREFIX+'HLEIG.pck':args.pck}
    with zipfile.ZipFile(args.base) as base:
        entries=base.namelist()
        if len(set(entries))!=len(entries) or len(entries)!=12 or base.testzip() is not None:
            raise ValueError('Invalid base')
        if any(not k.startswith(PREFIX) or '_CodeSignature' in k or 'mobileprovision' in k or '..' in k.split('/') for k in entries):
            raise ValueError('Unexpected IPA content')
        info=plistlib.loads(base.read(PREFIX+'Info.plist'))
        if info['CFBundleIdentifier']!='org.somjs.hleig.godot' or info['MinimumOSVersion']!='16.3':
            raise ValueError('Identity mismatch')
        with zipfile.ZipFile(args.out,'x',compression=zipfile.ZIP_DEFLATED,compresslevel=6) as output:
            for item in base.infolist():
                data=replacements[item.filename].read_bytes() if item.filename in replacements else base.read(item)
                output.writestr(item,data,compress_type=zipfile.ZIP_DEFLATED,compresslevel=6)
    with zipfile.ZipFile(args.out) as out:
        if out.testzip() is not None or out.namelist()!=entries:raise ValueError('Read-back failed')
    actual=sha(args.out)
    print('Unsigned IPA SHA-256',actual)
    if actual!=FINAL:raise ValueError('Archive encoding differs from the frozen package')

if __name__=='__main__':main()