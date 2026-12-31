import statistics,subprocess,sys,time
for name in ("yt_dlp","requests","libtorrent"):
    samples=[]
    for i in range(5):
        start=time.monotonic()
        subprocess.run([sys.executable,"-IB","-c","import "+name],check=True)
        samples.append(time.monotonic()-start)
    print(name,round(statistics.median(samples)*1000,2),"ms",flush=True)
