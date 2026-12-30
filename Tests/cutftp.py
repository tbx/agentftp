# FTP upload over a connection that breaks twice, then a server that is away for 6 seconds.
# Usage: uv run --no-project --python 3.12 --with pyftpdlib python Tests/cutftp.py <new empty folder>
import json, os, subprocess, sys, threading, time, uuid
from pyftpdlib.authorizers import DummyAuthorizer
from pyftpdlib.handlers import FTPHandler
from pyftpdlib.servers import FTPServer
base = os.path.abspath(sys.argv[1]); root, home, photos = (f"{base}/{n}" for n in ("server", "home", "Fotos"))
for d in (root, home, photos): os.makedirs(d)
names = [f"IMG_{i} ü.jpg" for i in range(60)]
for n in names: open(f"{photos}/{n}", "wb").write(os.urandom(1 << 20) * 4)
away = 0
class H(FTPHandler):
    def on_connect(self):
        if time.time() < away: self.close()
a = DummyAuthorizer(); a.add_anonymous(root, perm="elradfmwMT"); H.authorizer = a; H.banner = "test"
s = FTPServer(("127.0.0.1", 0), H); port = s.address[1]
threading.Thread(target=s.serve_forever, daemon=True).start()
def cut():
    def now():
        for h in list(s.ioloop.socket_map.values()):
            if h is not s and hasattr(h, "close"): h.close()
    s.ioloop.call_later(0, now)
json.dump([dict(id=str(uuid.uuid4()), name="Test", proto="ftp", host="127.0.0.1", port=port, user="", keyPath="", startPath="", claude=2, color="green")], open(f"{home}/servers.json", "w"))
p = subprocess.Popen([".build/debug/FTPApp", "--mcp"], stdin=-1, stdout=-1, env={**os.environ, "FTPTOOL_HOME": home})
def ask(i, method, params):
    p.stdin.write((json.dumps(dict(jsonrpc="2.0", id=i, method=method, params=params)) + "\n").encode()); p.stdin.flush()
    while True:
        m = json.loads(p.stdout.readline())
        if m.get("method") == "elicitation/create": p.stdin.write((json.dumps(dict(jsonrpc="2.0", id=m["id"], result=dict(action="accept", content={}))) + "\n").encode()); p.stdin.flush()
        if m.get("id") == i: return m
ask(1, "initialize", dict(protocolVersion="2025-06-18", capabilities=dict(elicitation={}), clientInfo=dict(name="t", version="1")))
def there(): return [f for _, _, fs in os.walk(root) for f in fs]
def breaker():
    global away
    for n in (10, 30):
        while len(there()) < n: time.sleep(0.005)
        if n == 30: away = time.time() + 6
        cut(); print("cut at", len(there()))
threading.Thread(target=breaker, daemon=True).start()
t = time.time(); r = ask(2, "tools/call", dict(name="upload", arguments=dict(server="Test", local_paths=[photos])))["result"]["content"][0]["text"]
print(r[:160], "...", r[-120:], f"{time.time()-t:.1f} s")
wrong = [n for n in names if not os.path.exists(f"{root}/Fotos/{n}") or open(f"{root}/Fotos/{n}", "rb").read() != open(f"{photos}/{n}", "rb").read()]
print("missing or damaged:", wrong, "leftovers:", [f for f in there() if f not in names])
p.stdin.close(); p.wait()
