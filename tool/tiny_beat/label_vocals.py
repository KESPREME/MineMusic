# vocal activity teacher: Open-Unmix umxhq (MIT). share of vocal power per 100 ms -> <stem>.voc.npy (0..1)
import sys,numpy as np,subprocess
from pathlib import Path
from multiprocessing import Pool
O=Path(sys.argv[2])
def init():

    import torch; torch.set_num_threads(1)
    global M,torch_,win
    torch_=torch
    from openunmix.model import OpenUnmix
    st=torch.load('models/vocals.pth',map_location='cpu')
    M=OpenUnmix(nb_bins=2049,nb_channels=2,hidden_size=512,max_bin=1487); M.load_state_dict(st,strict=False); M.eval(); win=torch.hann_window(4096)
def f(p):
    p=p.strip(); s=Path(p).stem; q=O/(s+'.voc.npy')
    if q.exists(): return
    import os,time
    for _ in range(600):
        if os.path.exists(p): break
        time.sleep(2)
    try:
        r=subprocess.run(['ffmpeg','-v','quiet','-i',p,'-ac','2','-ar','44100','-f','f32le','-'],capture_output=True)
        x=torch_.from_numpy(np.frombuffer(r.stdout,np.float32).copy()).reshape(-1,2).T
        S=torch_.stft(x,4096,1024,window=win,return_complex=True).abs()
        with torch_.no_grad(): V=M(S[None])[0]
        # 150 Hz .. 8 kHz power, vocal estimate against mix
        a,b=14,743; v=(V[:,a:b]**2).sum((0,1)); m=(S[:,a:b]**2).sum((0,1))
        k=5; n=len(v)//k*k
        v=v[:n].reshape(-1,k).sum(1); m=m[:n].reshape(-1,k).sum(1)   # ~116 ms
        loud=m/(m.max()+1e-9)
        np.save(q,np.stack([(v/(m+1e-6)).clamp(0,1).numpy(),loud.numpy()]).astype(np.float32))
    except Exception as e: print(p,e,flush=True)
if __name__=='__main__':
    O.mkdir(parents=True,exist_ok=True)
    L=[l for l in open(sys.argv[1]).read().split('\n') if l]
    with Pool(int(sys.argv[3]),init) as P:
        for i,_ in enumerate(P.imap_unordered(f,L)):
            if i%100==0: print(i,flush=True)
    print('DONE')
