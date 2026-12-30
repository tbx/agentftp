import asyncio,asyncssh,os,sys,time
root,home=sys.argv[1:3]
de=sys.argv[3:]==["de"]
T=lambda english,german: german if de else english
I=T("images","bilder")
base=time.mktime((2026,12,28,18,40,0,0,0,0))
def f(n,size,age):
    p=f"{root}/{n}"; os.makedirs(os.path.dirname(p),exist_ok=True); open(p,"wb").write(b"x"*size); os.utime(p,(base-age*3600,)*2)
for i,(n,s) in enumerate([("index.html",5200),(T("about.html","impressum.html"),3100),("favicon.ico",15000),(T("price-list.pdf","Preisliste.pdf"),840000),("css/a.css",10),(T("contact/a.html","kontakt/a.html"),10),(I+T("/cover.jpg","/titel.jpg"),2400000),(I+"/Winter/a.jpg",9),(I+T("/Summer/a.jpg","/Sommer/a.jpg"),9),(I+"/Making-of.mov",48200000)]): f(n,s,i*31)
for i in range(1,8): f(I+f"/IMG_{4210+i}.jpg",3100000+i*223456,i*2)
for i,d in enumerate([I+"/Winter",I+T("/Summer","/Sommer"),I,"css",T("contact","kontakt")]): os.utime(f"{root}/{d}",(base-i*50*3600,)*2)
class S(asyncssh.SSHServer):
    def begin_auth(self,u): return False
async def main():
    k=asyncssh.generate_private_key("ssh-ed25519")
    s=await asyncssh.create_server(S,"127.0.0.1",0,server_host_keys=[k],sftp_factory=lambda c:asyncssh.SFTPServer(c,chroot=root))
    port=s.sockets[0].getsockname()[1]
    open(f"{home}/known_hosts","w").write(f"[127.0.0.1]:{port} "+k.export_public_key().decode().strip()+"\n")
    import json,uuid
    mk=lambda n,h,p,c,a:dict(id=str(uuid.uuid4()),name=n,proto="sftp",host=h,port=p,user="",keyPath="",startPath="",claude=a,color=c)
    json.dump([mk(T("My Website","Meine Website"),"127.0.0.1",port,"green",2),mk(T("Photo Archive","Fotoarchiv"),"a.invalid",22,"teal",1),mk(T("Club Site","Vereinsseite"),"b.invalid",22,"pink",0),mk("Portfolio","c.invalid",22,"violet",0)],open(f"{home}/servers.json","w"))
    await asyncio.Event().wait()
asyncio.run(main())
