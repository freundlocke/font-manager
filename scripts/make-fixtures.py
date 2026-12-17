#!/usr/bin/env python3
"""Erzeugt alle Testschriften. Es liegen nie echte Schriften im Repository."""
import json, os, shutil, sys
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.ttLib import TTFont
from fontTools.ttLib.tables.TupleVariation import TupleVariation

out = sys.argv[1]
shutil.rmtree(out, ignore_errors=True)
os.makedirs(out)


def box(w, h=700, x0=50):
    p = TTGlyphPen(None)
    p.moveTo((x0, 0)); p.lineTo((x0, h)); p.lineTo((w - 50, h)); p.lineTo((w - 50, 0)); p.closePath()
    return p.glyph()


def make(path, family, style="Regular", version="1.000", width=500, chars=None, extra=(), fea=None, axes=None,
         instances=None, weight=400):
    chars = chars if chars is not None else [chr(c) for c in range(0x21, 0x7F)] + list("ÄÖÜäöüß„“‚‘–…€→")
    name = lambda c: "uni%04X" % ord(c)
    order = [".notdef", "space"] + [name(c) for c in chars] + list(extra)
    fb = FontBuilder(1000, isTTF=True)
    fb.setupGlyphOrder(order)
    fb.setupCharacterMap({32: "space", **{ord(c): name(c) for c in chars}})
    empty = TTGlyphPen(None).glyph()
    glyphs = {g: (empty if g == "space" else box(width + (200 if g in extra else 0), 500 if g[3:].isalnum() and g.startswith("uni") and chr(int(g[3:], 16)).islower() else 700)) for g in order}
    fb.setupGlyf(glyphs)
    fb.setupHorizontalMetrics({g: (width + (200 if g in extra else 0), 50) for g in order})
    fb.setupHorizontalHeader(ascent=800, descent=-200)
    ps = family.replace(" ", "") + "-" + style.replace(" ", "")
    fb.setupNameTable(dict(familyName=family, styleName=style, uniqueFontIdentifier=ps + version,
                           fullName=f"{family} {style}", psName=ps, version="Version " + version))
    fb.setupOS2(sTypoAscender=800, usWinAscent=800, usWinDescent=200, sxHeight=500, sCapHeight=700, usWeightClass=weight)
    fb.setupPost()
    if axes:
        fb.setupFvar(axes, instances or [])
        var = {}
        for g in order:
            n = len(fb.font["glyf"][g].getCoordinates(fb.font["glyf"])[0]) + 4
            c = [(0, 0)] * n
            if n == 8: c = [(0, 0), (0, 0), (200, 0), (200, 0), (0, 0), (200, 0), (0, 0), (0, 0)]
            var[g] = [TupleVariation({axes[0][0]: (0, 1.0, 1.0)}, c)]
        fb.setupGvar(var)
    if fea:
        addOpenTypeFeaturesFromString(fb.font, fea)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    fb.save(path)
    return path


lib = f"{out}/lib"
make(f"{lib}/ZZ Alpha/ZZAlpha-Regular.ttf", "ZZ Alpha")
make(f"{lib}/ZZ Alpha/ZZAlpha-Bold.ttf", "ZZ Alpha", "Bold", width=650, weight=700)
make(f"{lib}/ZZ Beta/ZZBeta-Regular.ttf", "ZZ Beta")
make(f"{lib}/ZZ Beta Trial/ZZBetaTrial-Regular.ttf", "ZZ Beta Trial")
# gleiche Schrift in zwei Versionen: nur „verwandt“
make(f"{lib}/versions/v1/ZZGamma-Regular.ttf", "ZZ Gamma", version="1.000", width=400)
make(f"{lib}/versions/v2/ZZGamma-Regular.ttf", "ZZ Gamma", version="2.000", width=800)
# bitgleich, dreimal
d = make(f"{lib}/dup/a/ZZDelta-Regular.ttf", "ZZ Delta")
for x in ("b", "c"):
    os.makedirs(f"{lib}/dup/{x}"); shutil.copy2(d, f"{lib}/dup/{x}/ZZDelta-Regular.ttf")
# Link auf dieselbe Datei und auf einen Ordner: kein Duplikat
os.makedirs(f"{lib}/links")
os.symlink("../ZZ Alpha/ZZAlpha-Regular.ttf", f"{lib}/links/ZZAlpha-Link.ttf")
os.symlink("../ZZ Beta", f"{lib}/links/ZZ Beta")
os.symlink("..", f"{lib}/links/kreis")
# ohne ß, mit OpenType-Funktionen
make(f"{lib}/ZZNoEszett-Regular.ttf", "ZZ NoEszett", chars=[chr(c) for c in range(0x21, 0x7F)] + list("ÄÖÜäöü„“"))
make(f"{lib}/ZZFeature-Regular.ttf", "ZZ Feature", extra=("one.onum", "a.sc", "f_i", "a.ss01"), fea="""
languagesystem DFLT dflt; languagesystem latn dflt;
feature onum { sub uni0031 by one.onum; } onum;
feature smcp { sub uni0061 by a.sc; } smcp;
feature liga { sub uni0066 uni0069 by f_i; } liga;
feature ss01 { featureNames { name "Rundes a"; }; sub uni0061 by a.ss01; } ss01;
feature ss02 { sub uni0061 by a.ss01; } ss02;
feature kern { pos uni0041 uni0056 -80; } kern;
""")
make(f"{lib}/ZZVar.ttf", "ZZ Var", axes=[("wght", 400, 400, 900, "Weight")],
     instances=[dict(location=dict(wght=400), stylename="Regular"), dict(location=dict(wght=900), stylename="Black")])
TTFont(f"{lib}/ZZ Beta/ZZBeta-Regular.ttf").save(f"{out}/tmp.ttf")
w = TTFont(f"{out}/tmp.ttf"); w.flavor = "woff"; os.makedirs(f"{lib}/web"); w.save(f"{lib}/web/ZZBeta-Regular.woff"); os.remove(f"{out}/tmp.ttf")
open(f"{lib}/ZZKaputt.ttf", "wb").write(b"\0\1\0\0 das ist keine Schrift")
open(f"{lib}/liesmich.txt", "w").write("keine Schrift")
# für Aktivierungstests, getrennt von der Bibliothek; eigener Name je Lauf ist nicht nötig, wird immer abgemeldet
make(f"{out}/installed/ZZInstalled-Regular.ttf", "ZZ Installed")
for i in range(30):
    make(f"{out}/many/ZZMany{i:03d}-Regular.ttf", f"ZZ Many {i:03d}", chars=list("ABCabc"))
# 51 Schnitte: knapp über der Grenze für Claude (12.4)
for i in range(51):
    make(f"{out}/many51/ZZMore{i:03d}-Regular.ttf", f"ZZ More {i:03d}", chars=list("ABCabc"))

# unabhängige Messwerte für den Vergleich
ref = {}
for root, _, files in os.walk(lib):
    for f in files:
        p = os.path.join(root, f)
        if not f.endswith((".ttf", ".woff")) or f == "ZZKaputt.ttf" or os.path.islink(p): continue
        t = TTFont(p)
        tags = sorted({r.FeatureTag for k in ("GSUB", "GPOS") if k in t for r in t[k].table.FeatureList.FeatureRecord})
        ref[os.path.relpath(p, lib)] = dict(glyphs=t["maxp"].numGlyphs, features=tags, axes=[a.axisTag for a in t["fvar"].axes] if "fvar" in t else [])
json.dump(ref, open(f"{out}/reference.json", "w"), indent=1)
print(f"{len(ref)} Testschriften in {out}")
