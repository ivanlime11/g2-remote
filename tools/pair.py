"""Introduce the Flipper to the glasses again, with G2 Remote (or G2 Ring) left open.
Works without USB too, using the address saved last time. --flipper-only skips the glasses."""
import glob, os, re, subprocess, sys, threading, time
import serial

HERE = os.path.dirname(os.path.abspath(__file__))
FAP = "/ext/apps/Bluetooth/g2_remote.fap"
APPS = ("G2 Remote", "G2 Ring")          # both act as the same ring
SAVED = os.path.join(HERE, "flipper_address.txt")
HOLD = 40
flipper_only = "--flipper-only" in sys.argv

ports = [] if "--no-usb" in sys.argv else glob.glob("/dev/cu.usbmodemflip_*1")   # ...3 is a second port some apps add
s = None
if ports:
    try:
        s = serial.Serial(ports[0], 230400, timeout=0.3)
    except serial.SerialException as e:
        sys.exit(f"Can't open the Flipper (is qFlipper open?): {e}")

def cmd(c, wait=1.5):
    s.write(c.encode() + b"\r")
    time.sleep(wait)
    return s.read(65536).decode(errors="replace")

def running():
    m = re.search(r'Application "(.+?)" is running', cmd("loader info", 1))
    return m[1] if m else None

if s:
    s.write(b"\x03\r"); time.sleep(0.5); s.read(65536)
    app = running()
    if app and app not in APPS:
        sys.exit(f'The Flipper is busy running "{app}". Close that app first, then run this again.')
    for _ in range(3):
        reply = cmd("device_info", 2)
        m = re.search(r"radio_ble_mac\s*:\s*([0-9A-F]{12})", reply)
        if m:
            break
    else:
        sys.exit(f"Couldn't read the Flipper's address. It answered: {reply[-300:]!r}")
    mac = ":".join(reversed(re.findall("..", m[1])))   # reported low byte first
    with open(SAVED, "w") as f:
        f.write(mac + "\n")
    if not app:
        opened = cmd("loader open " + FAP, 2)
        app = running()
        if app not in APPS:
            sys.exit(f"G2 Remote didn't open. It answered: {opened[-300:]!r}")
    print(f"Flipper address: {mac} ({app} is open)")
    s.write(b"log debug\r")
elif os.path.exists(SAVED) and not flipper_only:
    mac = open(SAVED).read().strip()
    print(f"Flipper not on USB, using its saved address: {mac}\nMake sure G2 Remote is open on it.")
else:
    sys.exit("Flipper not found on USB. Plug it in and unlock it.")

if not flipper_only:
    print("Your phone's Bluetooth must be OFF for this, and the glasses awake.\n", flush=True)

log = open(os.path.join(HERE, "last_run.log"), "w")
lock = threading.Lock()
stop = threading.Event()
seen = {"conn": False, "sub": False, "touch": False, "found": False, "ring": False}

def out(tag, line, show):
    with lock:
        log.write(f"{time.strftime('%H:%M:%S')} {tag} {line}\n"); log.flush()
        if show:
            print(f"{tag} {line}", flush=True)

def flipper():
    buf = b""
    while not stop.is_set():
        buf += s.read(4096)
        *lines, buf = buf.split(b"\n")
        for raw in lines:
            line = re.sub(r"\x1b\[[0-9;]*m", "", raw.decode(errors="replace")).strip()
            if not line:
                continue
            if "HCI LE connect status 00" in line: seen["conn"] = True
            if "WR h=19" in line: seen["sub"] = True
            if "001A9401" in line: seen["ring"] = True   # check-in every 10 s while in use
            if re.search(r"WR h=\d+ len=\d+ 001A85", line): seen["touch"] = True
            out("[flipper]", line, "G2Ring" in line and "adv kick" not in line)

t = threading.Thread(target=flipper, daemon=True)
if s:
    t.start()
time.sleep(12 if flipper_only else 1)
rc = 0
try:
    if not flipper_only:
        p = subprocess.Popen([os.path.join(HERE, "pair_g2_ring"), "--pair", mac, "--rev", "--both",
                              "--hold", str(HOLD)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1)
        for line in p.stdout:
            out("[glasses]", line.rstrip(), not re.search(r" RX: ", line))
            if "FOUND" in line and "G2_" in line: seen["found"] = True
            r = re.search(r"\[(.)\] RX: .* 08 06 10 .*?2A 0[1-9] 08 01( 20 (..))?", line)
            if r:
                if not r[2]: seen["ring"] = True
                out("[status]", f"{r[1]} arm: ring " + (f"not connected (code {int(r[3], 16)})" if r[2] else "CONNECTED"), True)
            if (seen["touch"] or (not s and seen["ring"])) and p.poll() is None:
                time.sleep(3); p.terminate()   # success: no need to wait out the full time
        rc = p.wait()
        if rc and not (seen["touch"] or seen["ring"]):
            out("[glasses]", f"pairing tool exited with code {rc}", True)
finally:
    stop.set()
    if s:
        t.join(2); s.write(b"\x03"); s.close()

ok = seen["touch"] or seen["ring"]
if flipper_only:
    print("\nGlasses are using the Flipper now:", "YES" if ok else "no")
elif ok:
    print("\nDONE. Turn your phone's Bluetooth back on; G2 Remote reconnects within about a minute.")
elif not seen["found"]:
    print("\nThe glasses weren't found. Turn your phone's Bluetooth OFF, wake the glasses, and run this again.")
else:
    print("\nThe glasses were found but didn't connect to the Flipper. Is G2 Remote open? Then run this again.")
print("Full log:", os.path.join(HERE, "last_run.log"))
sys.exit(0 if ok else 1)
