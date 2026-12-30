# 1 GB of photos through the MCP server to a local SFTP server, with the connection cut in the middle.
# Usage: uv run --no-project --python 3.12 --with asyncssh python Tests/bigupload.py <new empty folder>
import asyncio, asyncssh, hashlib, json, os, sys, time, uuid
base = os.path.abspath(sys.argv[1]); root, home, photos = (f"{base}/{n}" for n in ("server", "home", "Fotos Sommer"))
for d in (root, home, photos): os.makedirs(d)
COUNT, SIZE = 250, 4_100_000
names = [f"IMG_{4000+i} ü.jpg" for i in range(COUNT)]
for i, n in enumerate(names): open(f"{photos}/{n}", "wb").write(os.urandom(1 << 16) * (SIZE >> 16) + bytes([i % 256]) * 77)
open(f"{photos}/.DS_Store", "wb").write(b"x")
connections = []
class S(asyncssh.SSHServer):
    def connection_made(self, c): connections.append(c)
    def begin_auth(self, u): return False
def digest(p): return hashlib.sha256(open(p, "rb").read()).hexdigest()
async def main():
    k = asyncssh.generate_private_key("ssh-ed25519")
    s = await asyncssh.create_server(S, "127.0.0.1", 0, server_host_keys=[k], sftp_factory=lambda c: asyncssh.SFTPServer(c, chroot=root))
    port = s.sockets[0].getsockname()[1]
    open(f"{home}/known_hosts", "w").write(f"[127.0.0.1]:{port} {k.export_public_key().decode().strip()}\n")
    json.dump([dict(id=str(uuid.uuid4()), name="Test", proto="sftp", host="127.0.0.1", port=port, user="", keyPath="", startPath="", claude=2, color="green")], open(f"{home}/servers.json", "w"))
    p = await asyncio.create_subprocess_exec(".build/debug/FTPApp", "--mcp", stdin=-1, stdout=-1, limit=1 << 24, env={**os.environ, "FTPTOOL_HOME": home})
    number = 0
    async def ask(method, params):
        nonlocal number; number += 1
        p.stdin.write((json.dumps(dict(jsonrpc="2.0", id=number, method=method, params=params)) + "\n").encode())
        while True:
            m = json.loads(await p.stdout.readline())
            if m.get("method") == "elicitation/create": p.stdin.write((json.dumps(dict(jsonrpc="2.0", id=m["id"], result=dict(action="accept", content={}))) + "\n").encode())
            if m.get("id") == number: return m
    async def tool(name, **a):
        r = (await ask("tools/call", dict(name=name, arguments=a)))["result"]; t = r["content"][0]["text"]
        try: return json.loads(t)
        except ValueError: return dict(status="error", text=t)
    await ask("initialize", dict(protocolVersion="2025-06-18", capabilities=dict(elicitation={}), clientInfo=dict(name="t", version="1")))
    def there(): return [f for d, _, fs in os.walk(root) for f in fs]
    async def run(cut):
        start = time.time(); job = asyncio.create_task(tool("upload", server="Test", local_paths=[photos]))
        if cut:
            while len(there()) < COUNT // 3: await asyncio.sleep(0.02)
            for c in connections: c.abort()
            for _ in range(2):
                await asyncio.sleep(0.4)
                for c in connections: c.abort()
            print("cut three times, first with", len(there()), "files on the server")
        r = await job
        while r.get("status") == "running": r = await tool("transfer_status", job_id=r["job_id"])
        t = time.time() - start
        print({x: (y["count"] if isinstance(y, dict) else len(y) if isinstance(y, list) else y) for x, y in r.items()}, f"{t:.1f} s", "first failure:", (r.get("failed") or [None])[0])
        print("on the server:", len(there()), "leftovers:", [f for f in there() if f not in names])
    await run(True); await run(False)
    target = f"{root}/Fotos Sommer"
    wrong = [n for n in names if not os.path.exists(f"{target}/{n}") or digest(f"{target}/{n}") != digest(f"{photos}/{n}")]
    print("missing or damaged:", wrong); p.stdin.close(); await p.wait()
asyncio.run(main())
