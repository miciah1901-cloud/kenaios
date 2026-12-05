"""Tests kenai-steam-art against a synthetic binary shortcuts.vdf.
Run: python3 tests/test-steam-art.py"""
import importlib.machinery, importlib.util, pathlib, struct, sys, tempfile, binascii

ROOT = pathlib.Path(__file__).resolve().parent.parent
loader = importlib.machinery.SourceFileLoader("art", str(ROOT / "files/system/usr/libexec/kenai/kenai-steam-art"))
spec = importlib.util.spec_from_loader("art", loader); art = importlib.util.module_from_spec(spec); loader.exec_module(art)
art.ART = ROOT / "files/system/usr/share/kenai/art"

def s(k, v): return b"\x01" + k.encode() + b"\0" + v.encode() + b"\0"
def i32(k, v): return b"\x02" + k.encode() + b"\0" + struct.pack("<i", v)
def m(k, body): return b"\x00" + k.encode() + b"\0" + body + b"\x08"

passed = failed = 0
def check(name, got, want):
    global passed, failed
    ok = got == want; passed += ok; failed += not ok
    print(("PASS  " if ok else "FAIL  ") + name + ("" if ok else f" (got {got!r}, want {want!r})"))

with tempfile.TemporaryDirectory() as t:
    t = pathlib.Path(t)
    # modern Steam: explicit (signed) appid; another shortcut first
    vdf = m("shortcuts", m("0", i32("appid", -123456789) + s("AppName", "Some Game") + s("Exe", "/x"))
                         + m("1", i32("appid", -987654321) + s("AppName", "Boot to Windows") + s("Exe", "/usr/bin/kenai-switch"))
                         + m("2", i32("appid", -55555) + s("AppName", "Kenai Assistant") + s("Exe", "/usr/libexec/kenai/kenai-ai"))
                         + m("3", i32("appid", -66666) + s("AppName", "Undo Last Update") + s("Exe", "/usr/bin/kenai-switch"))) + b"\x08"
    cfg = t / "userdata/111/config"; cfg.mkdir(parents=True); (cfg / "shortcuts.vdf").write_bytes(vdf)
    # older Steam: lowercase keys, no appid
    old = m("shortcuts", m("0", s("appname", "Boot to Windows") + s("exe", '"/usr/bin/kenai-switch" '))
                       + m("1", s("appname", "Boot to Windows (old)") + s("exe", "/x"))) + b"\x08"
    cfg2 = t / "userdata/222/config"; cfg2.mkdir(parents=True); (cfg2 / "shortcuts.vdf").write_bytes(old)

    n = art.apply(t)
    want = (-987654321) & 0xFFFFFFFF
    check("finds Kenai shortcuts in both Steam users", n, 4)
    check("undo tile gets the UNDO art", (cfg / f"grid/{(-66666) & 0xFFFFFFFF}p.png").read_bytes() == (art.ART / "undo-portrait.png").read_bytes(), True)
    aid = (-55555) & 0xFFFFFFFF
    check("assistant tile gets the ASSISTANT art (not the Windows art)",
          (cfg / f"grid/{aid}p.png").read_bytes() == (art.ART / "assistant-portrait.png").read_bytes(), True)
    check("modern: portrait art at <appid>p.png", (cfg / f"grid/{want}p.png").exists(), True)
    check("modern: wide art at <appid>.png", (cfg / f"grid/{want}.png").exists(), True)
    check("modern: other game untouched", (cfg / f"grid/{(-123456789) & 0xFFFFFFFF}p.png").exists(), False)
    raw = binascii.crc32(b'"/usr/bin/kenai-switch" Boot to Windows')
    check("fixture really exercises the high bit (raw CRC < 2^31)", raw < 0x80000000, True)
    legacy = raw | 0x80000000
    check("legacy: art at crc-derived id", (cfg2 / f"grid/{legacy}p.png").exists(), True)
    old_id = binascii.crc32(b"/xBoot to Windows (old)") | 0x80000000
    check("similar-named shortcut NOT given the art", (cfg2 / f"grid/{old_id}p.png").exists(), False)
    check("art bytes are the Kenai tile", (cfg / f"grid/{want}p.png").read_bytes(),
          (art.ART / "boot-to-windows-portrait.png").read_bytes())
    check("second run idempotent", art.apply(t), 4)
    (cfg / "shortcuts.vdf").write_bytes(b"\x00shortcuts\0\x09garbage")
    check("corrupt vdf skipped, no crash", art.apply(t), 1)

print(f"\n{passed} passed, {failed} failed"); sys.exit(failed > 0)
