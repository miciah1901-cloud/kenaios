"""Tests for the confirm screens: Linux countdown logic, kenai-switch wiring,
Windows XAML well-formedness, icon sizes. Run: python3 tests/test-confirm.py"""
import importlib.machinery, importlib.util, os, pathlib, re, subprocess, sys, tempfile
import xml.etree.ElementTree as ET

ROOT = pathlib.Path(__file__).resolve().parent.parent
passed = failed = 0
def check(name, got, want):
    global passed, failed
    ok = got == want; passed += ok; failed += not ok
    print(("PASS  " if ok else "FAIL  ") + name + ("" if ok else f" (got {got!r}, want {want!r})"))

# 1) Linux countdown/decision logic (no Qt needed)
ld = importlib.machinery.SourceFileLoader("kc", str(ROOT / "files/system/usr/libexec/kenai/kenai-confirm"))
spec = importlib.util.spec_from_loader("kc", ld); kc = importlib.util.module_from_spec(spec); ld.exec_module(kc)
d = kc.Decision(5)
check("starts at 5, ring full", (d.shown, d.progress), (5, 1.0))
for _ in range(21): d.tick(0.05)
check("after ~1 s shows 4", d.shown, 4)
d2 = kc.Decision(5)
for _ in range(99): d2.tick(0.05)
check("still waiting just before 5 s", d2.result, None)
for _ in range(2): d2.tick(0.05)
check("countdown runs out -> confirm", d2.result, "confirm")
d3 = kc.Decision(5); d3.tick(1); d3.press("cancel")
check("B cancels", d3.result, "cancel")
d3.press("confirm"); d3.tick(10)
check("decision is final (no flip after cancel)", d3.result, "cancel")
d4 = kc.Decision(5); d4.press("confirm")
check("A confirms immediately", d4.result, "confirm")
check("windows screen uses blue, kenai uses ember",
      (kc.DEST["windows"]["accent"], kc.DEST["kenai"]["accent"]), ("#4C8DFF", "#E8432A"))

# 2) kenai-switch wiring with mocked confirm / pkexec / systemctl
with tempfile.TemporaryDirectory() as t:
    t = pathlib.Path(t); lib = t / "libexec"; lib.mkdir(); bin_ = t / "bin"; bin_.mkdir(); log = t / "log"
    def stub(path, body): path.write_text("#!/usr/bin/bash\n" + body + "\n"); path.chmod(0o755)
    stub(lib / "kenai-bootctl", f'echo "bootctl $*" >> {log}; [[ -z $BOOTCTL_FAIL ]] || {{ echo "no Windows boot entry" >&2; exit 1; }}')
    stub(bin_ / "kdialog", f'echo "kdialog $*" >> {log}')
    stub(lib / "kenai-confirm", f'echo "confirm $*" >> {log}; exit ${{CONFIRM_RC:-0}}')
    stub(lib / "kenai-steam-art", f'echo art >> {log}')
    stub(bin_ / "pkexec", '"$@"'); stub(bin_ / "systemctl", f'echo "systemctl $*" >> {log}')
    stub(bin_ / "notify-send", "true")
    src = (ROOT / "files/system/usr/bin/kenai-switch").read_text().replace("LIBEXEC=/usr/libexec/kenai", f"LIBEXEC={lib}")
    sw = t / "kenai-switch"; sw.write_text(src); sw.chmod(0o755)
    env = dict(os.environ, PATH=f"{bin_}:{os.environ['PATH']}")
    def run(*args, rc=0, **extra):
        log.write_text("")
        subprocess.run([str(sw), *args], env={**env, "CONFIRM_RC": str(rc), "BOOTCTL_FAIL": "", **extra}, capture_output=True)
        return log.read_text().split("\n")[:-1]
    check("A on confirm -> set Windows default + reboot",
          run("windows"), ["confirm --to windows", "bootctl to-windows", "systemctl reboot"])
    check("B on confirm -> nothing changes, no reboot", run("windows", rc=1), ["confirm --to windows"])
    check("--no-reboot sets Windows default but does NOT reboot",
          run("windows", "--yes", "--no-reboot"), ["bootctl to-windows"])
    r = run("windows", "--yes", BOOTCTL_FAIL="1")
    check("switch fails -> error shown on screen, NO reboot",
          (r[0], r[1].startswith("kdialog --title Kenai --error Couldn't switch to Windows: no Windows boot entry"), len(r)),
          ("bootctl to-windows", True, 2))
    check("Undo update: A -> rollback + reboot", run("undo-update"), ["confirm --to rollback", "bootctl rollback", "systemctl reboot"])
    check("Undo update: B -> nothing", run("undo-update", rc=1), ["confirm --to rollback"])
    check("--yes skips the screen", run("windows", "--yes"), ["bootctl to-windows", "systemctl reboot"])

# 2b) controller mapping, no-controller safety, fallback dialog (bug found in review)
class Ev:
    def __init__(s, type, code, value): s.type, s.code, s.value = type, code, value
got = []
for ev in [Ev(1, 304, 1), Ev(1, 305, 1), Ev(1, 304, 0), Ev(1, 307, 1), Ev(3, 304, 1)]:
    kc.handle_event(ev, got.append)
check("controller: A=restart, B=cancel; releases/other buttons/axes ignored", got, ["confirm", "cancel"])
check("no readable controller -> countdown can't auto-restart",
      kc.safe_for_pads(kc.screen_spec("windows"), [])["timeout"], "cancel")
n = kc.screen_spec("kenai", 0, title="Kenai undid an update", body="b", primary="Ask Assistant", secondary="Dismiss")
check("notice screen: no countdown, custom buttons", (n["seconds"], n["title"], n["primary"], n["secondary"]), (0, "Kenai undid an update", "Ask Assistant", "Dismiss"))
d0 = kc.Decision(0)
for _ in range(500): d0.tick(0.05)
check("notice never auto-acts (waits for a press)", d0.result, None)
check("undo screen is amber, not Windows-blue", kc.screen_spec("rollback")["accent"], "#FFB13D")
check("dark button text on light amber, white on the others",
      (kc.screen_spec("rollback")["on_accent"], kc.screen_spec("windows")["on_accent"]), ("#2A1600", "#FFFFFF"))
check("controller present -> countdown restarts as designed",
      kc.safe_for_pads(kc.screen_spec("windows"), ["pad"])["timeout"], "confirm")
with tempfile.TemporaryDirectory() as t:
    kd = pathlib.Path(t) / "kdialog"; kd.write_text(f"#!/usr/bin/bash\necho \"$@\" > {t}/args\nexit 0\n"); kd.chmod(0o755)
    old = os.environ["PATH"]; os.environ["PATH"] = f"{t}:{old}"
    try:
        rc = kc.fallback_dialog(kc.screen_spec("windows"))
        args = (pathlib.Path(t) / "args").read_text()
    except Exception as e:
        rc, args = repr(e), ""
    finally:
        os.environ["PATH"] = old
    check("fallback dialog (no Qt) works and offers Restart/Cancel",
          (rc, "--yes-label Restart now --no-label Cancel" in args), (0, True))

# 2c) static safety checks
import glob
alltext = "\n".join(pathlib.Path(f).read_text(errors="ignore") for f in glob.glob(str(ROOT / "**/*"), recursive=True)
                    if pathlib.Path(f).is_file() and "/tests/" not in f and not f.endswith((".png", ".ico", ".efi")))
check("nothing anywhere disables Secure Boot (req 5)",
      [w for w in ("mokutil --disable-validation", "sbctl reset", "sbctl remove-keys", "Secure Boot = Disabled",
                  "--disable-sb", "SecureBoot=0", "efi-updatevar -d") if w in alltext], [])
rule = (ROOT / "files/system/etc/polkit-1/rules.d/49-kenai-bootctl.rules").read_text()
check("polkit: no-password only for active local wheel user, only kenai-bootctl",
      all(x in rule for x in ("subject.local", "subject.active", 'isInGroup("wheel")', "org.freedesktop.policykit.exec", "/kenai-bootctl")), True)
fps = (ROOT / "files/system/usr/lib/environment.d/60-kenai-fps.conf").read_text()
check("60 fps cap uses current DXVK 3 option (not removed DXVK_FRAME_RATE)",
      ("DXVK_CONFIG=dxvk.maxFrameRate=60" in fps, "VKD3D_FRAME_RATE=60" in fps, "\nDXVK_FRAME_RATE" in fps), (True, True, False))
unit = (ROOT / "files/system/usr/lib/systemd/user/kenai-steam-tile.service").read_text()
recipe = (ROOT / "recipes/recipe.yml").read_text()
check("Steam tile set up by a user unit enabled in the image (works in Gaming Mode)",
      ("WantedBy=default.target" in unit, "kenai-steam-tile.service" in recipe), (True, True))

# 2d) release gating can't be silently undone
import yaml
wf = yaml.safe_load((ROOT / ".github/workflows/build.yml").read_text())["jobs"]
rc = yaml.safe_load((ROOT / "recipes/recipe.yml").read_text())
check("builds publish only to :testing (never straight to :latest)", rc.get("alt-tags"), ["testing"])
check("promotion to :latest requires the Secure Boot rehearsal AND Windows tests",
      sorted(wf["promote"]["needs"]), ["rehearsal", "tests", "windows"])
check("rehearsal tests the :testing build", "kenai-os:testing" in str(wf["rehearsal"]["steps"]), True)
check("rehearsal includes the must-FAIL control run", "test-rehearsal-qemu.sh kenai-rehearsal.img control" in str(wf["rehearsal"]["steps"]), True)
check("ISO only after promotion", "promote" in wf["iso"]["needs"], True)
check("health timer + notice service enabled in the image",
      ("kenai-health.timer" in str(rc), "kenai-notice.service" in str(rc)), (True, True))

# 3) Windows XAML parses and has every named part the script uses
ps = (ROOT / "windows/kenai-confirm.ps1").read_text()
xaml = re.search(r'\[xml\]\$xaml = @"\n(.*?)\n"@', ps, re.S).group(1)
xaml = xaml.replace("$accent", "#E8432A").replace("$hot", "#FF7A3D").replace("$Seconds", "5")
try:
    root = ET.fromstring(xaml); names = {e.get("Name") for e in root.iter() if e.get("Name")}
    check("Windows XAML is well-formed", True, True)
    check("XAML has Ring/Count/Go/Stop/Mark", sorted(names), ["Count", "Go", "Mark", "Ring", "Stop"])
except ET.ParseError as e:
    check("Windows XAML is well-formed", str(e), True)
check("XInput A/B masks match spec (0x1000/0x2000)", ("$A = 0x1000" in ps, "$B = 0x2000" in ps), (True, True))
check("held launch button is ignored until released", "-bnot $script:held" in ps, True)

# 4) Icon
from PIL import Image
ico = Image.open(ROOT / "windows/assets/kenai.ico")
check("kenai.ico has 16..256 px sizes", sorted(ico.info["sizes"])[0] + sorted(ico.info["sizes"])[-1], (16, 16, 256, 256))

print(f"\n{passed} passed, {failed} failed"); sys.exit(failed > 0)
