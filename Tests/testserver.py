"""Local test servers for the app. Listens on 127.0.0.1 only. Usage: testserver.py <work folder>"""
import asyncio, json, os, signal, socket, subprocess, sys, threading

import asyncssh
from OpenSSL import crypto
from pyftpdlib.authorizers import DummyAuthorizer
from pyftpdlib.handlers import FTPHandler, TLS_FTPHandler
from pyftpdlib.servers import FTPServer

work = os.path.realpath(sys.argv[1])
USER, PASSWORD = "test", "t#st pä$$ 1"
ports = {}


def folder(name):
    path = os.path.join(work, "server-" + name)
    os.makedirs(path)
    return path


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def certificate(name):
    key = crypto.PKey()
    key.generate_key(crypto.TYPE_RSA, 2048)
    cert = crypto.X509()
    cert.get_subject().CN = "ftp-tool-test"
    cert.set_serial_number(1)
    cert.gmtime_adj_notBefore(0)
    cert.gmtime_adj_notAfter(86400)
    cert.set_issuer(cert.get_subject())
    cert.set_pubkey(key)
    cert.sign(key, "sha256")
    path = os.path.join(work, name)
    with open(path, "wb") as f:
        f.write(crypto.dump_certificate(crypto.FILETYPE_PEM, cert))
        f.write(crypto.dump_privatekey(crypto.FILETYPE_PEM, key))
    return path


def ftp(name, base, **extra):
    auth = DummyAuthorizer()
    auth.add_user(USER, PASSWORD, folder(name), perm="elradfmwMT")
    handler = type("Handler", (base,), {"authorizer": auth, "use_sendfile": False, **extra})
    server = FTPServer(("127.0.0.1", 0), handler)
    ports[name] = server.address[1]
    return server


no_mlsd = {k: v for k, v in FTPHandler.proto_cmds.items() if k not in ("MLSD", "MLST")}
servers = [
    ftp("ftp", FTPHandler),
    ftp("ftp-old", FTPHandler, proto_cmds=no_mlsd),
    ftp("ftps", TLS_FTPHandler, certfile=certificate("a.pem"), tls_control_required=True, tls_data_required=True),
    ftp("ftps-other", TLS_FTPHandler, certfile=certificate("b.pem"), tls_control_required=True, tls_data_required=True),
]

# The real OpenSSH server, sign-in with a key that has a passphrase.
def keygen(name, phrase=""):
    path = os.path.join(work, name)
    subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", phrase, "-f", path], check=True)
    return path

host_key, user_key = keygen("host"), keygen("user", "phrase 1")
ports["sshd"] = free_port()
config = os.path.join(work, "sshd_config")
with open(config, "w") as f:
    f.write(f"""ListenAddress 127.0.0.1
Port {ports['sshd']}
HostKey {host_key}
AuthorizedKeysFile {user_key}.pub
PasswordAuthentication no
KbdInteractiveAuthentication no
UsePAM no
StrictModes no
PidFile none
Subsystem sftp internal-sftp
""")
folder("sshd")
sshd = subprocess.Popen(["/usr/sbin/sshd", "-D", "-e", "-f", config], stderr=open(os.path.join(work, "sshd.log"), "w"))


class SSH(asyncssh.SSHServer):
    def begin_auth(self, username): return True
    def password_auth_supported(self): return True
    def validate_password(self, username, password): return username == USER and password == PASSWORD


async def ssh():
    for name in ("sftp", "sftp-other"):
        root = folder(name)
        server = await asyncssh.create_server(
            SSH, "127.0.0.1", 0, server_host_keys=[asyncssh.generate_private_key("ssh-ed25519")],
            sftp_factory=lambda chan, root=root: asyncssh.SFTPServer(chan, chroot=root))
        ports[name] = server.sockets[0].getsockname()[1]
    ready = os.path.join(work, "ready.json")
    with open(ready + ".tmp", "w") as f:
        json.dump({"ports": ports, "user": USER, "password": PASSWORD, "work": work, "key": user_key, "phrase": "phrase 1"}, f)
    os.rename(ready + ".tmp", ready)
    await asyncio.Event().wait()


signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))  # so that sshd is stopped too
threading.Thread(target=servers[0].serve_forever, daemon=True).start()  # one loop serves all FTP servers
try:
    asyncio.run(ssh())
finally:
    sshd.terminate()
