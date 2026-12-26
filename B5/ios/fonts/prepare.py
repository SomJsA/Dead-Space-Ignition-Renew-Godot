from pathlib import Path
from hashlib import sha256
from fontTools import subset
from fontTools.ttLib import TTFont
from io import BytesIO
import sys
PIN_FONT="df140c929d10307ca270de1161134d20bf1cc3b12aaee7b6df50ebfb4b8ceb2d"
FONT=Path(sys.argv[1])
def digest(path):return sha256(path.read_bytes()).hexdigest()

def font_for(script):
    assert digest(FONT)==PIN_FONT
    font=TTFont(FONT,recalcTimestamp=False)
    table=font["name"]
    licence=table.getDebugName(13)
    assert licence and "SIL Open Font License, Version 1.1" in licence and "Reserved Font Name Untitled6" in licence
    assert licence.rstrip().endswith("OTHER DEALINGS IN THE FONT SOFTWARE.")
    copyright_line=table.getDebugName(0)
    authority=(copyright_line+"\n\n"+licence.rstrip()+"\n").encode()
    required={ord(c) for c in script if ord(c)>127}
    glyphs=font.getBestCmap()
    missing=required-set(glyphs)
    assert missing=={0x00b7} and 0x30fb in glyphs
    for subtable in font["cmap"].tables:
        if subtable.isUnicode() and hasattr(subtable,"cmap") and 0x30fb in subtable.cmap:
            subtable.cmap[0x00b7]=subtable.cmap[0x30fb]
    selected=set(range(0x20,0x7f))|required
    options=subset.Options()
    options.name_IDs=["*"]
    options.name_languages=["*"]
    options.name_legacy=True
    options.layout_features=[]
    options.hinting=False
    options.recalc_timestamp=False
    sub=subset.Subsetter(options=options)
    sub.populate(unicodes=selected)
    sub.subset(font)
    names={1:"HLEIG Lobby Han",2:"Regular",3:"HLEIG Lobby Han Regular 1.0",
           4:"HLEIG Lobby Han Regular",6:"HLEIGLobbyHan-Regular",16:"HLEIG Lobby Han",
           17:"Regular",18:"HLEIG Lobby Han Regular",21:"HLEIG Lobby Han",22:"Regular"}
    for item in font["name"].names:
        if item.nameID in names:
            item.string=names[item.nameID].encode(item.getEncoding())
    font["name"].names=[n for n in font["name"].names if n.nameID not in (20,25)]
    f=BytesIO()
    font.save(f)
    blob=f.getvalue()
    result=TTFont(BytesIO(blob))
    cmap=result.getBestCmap()
    assert selected<=set(cmap) and result["name"].getDebugName(13)==licence
    assert result["name"].getDebugName(1)=="HLEIG Lobby Han"
    assert "Untitled6" not in result["name"].getDebugName(6)
    return blob,authority,selected


if __name__=="__main__":
    blob,licence,selected=font_for(Path(sys.argv[2]).read_text(encoding="utf8"))
    assert sha256(blob).hexdigest()=="5dee62af52713a884279ed4d42dfa47082fe838975f1c64ecffccacb1611f7dd"
    assert sha256(licence).hexdigest()=="d1faab3ad3911591401f97ab7b78f9612858d5244121395b76c3cb1c0ccd12d8"
    target=Path(sys.argv[3])
    target.mkdir(parents=True,exist_ok=False)
    (target/"HLEIG-Lobby-Han.ttf").write_bytes(blob)
    (target/"OFL.txt").write_bytes(licence)
