# labels + pcm -> one npz per clip with L (float16), beat/down frames, quality, vocal target
import sys,numpy as np; from pathlib import Path; from multiprocessing import Pool
from feat import *; import bt
S,V,O=map(Path,sys.argv[1:4])
def f(q):
    o=O/(q.stem+'.npz')
    if o.exists(): return
    z=np.load(q); B,D=bt.picks(z['b'].astype(np.float32),z['d'].astype(np.float32))
    pcm=np.fromfile(S/(q.stem+'.s16'),np.int16)
    if len(pcm)<SR*10: return
    L=logspec(pcm); n=len(L); qual=0.
    if len(B)>12 and len(D)>3:
        iv=np.diff(B); med=np.median(iv); st=np.mean(abs(iv-med)<.06*med)
        c=np.diff(np.searchsorted(B,D-1e-3)); k=np.bincount(c,minlength=5); bar=max(k[3],k[4])/max(1,len(c)); qual=st*bar
    v=np.full(n,-1,np.float32); vp=V/(q.stem+'.voc.npy')
    if vp.exists():
        a=np.load(vp); tt=(np.arange(a.shape[1])+.5)*5*1024/44100
        v=np.interp(f2t(np.arange(n)),tt,a[0]); l=np.interp(f2t(np.arange(n)),tt,a[1]); v=np.clip(v/.4,0,1); v[l<1e-4]=0
    np.savez(o,L=L.astype(np.float16),b=t2f(B),d=t2f(D),q=qual,v=v.astype(np.float16))
if __name__=='__main__':
    O.mkdir(parents=True,exist_ok=True)
    with Pool(3) as P: P.map(f,list(S.glob('*.npz')),chunksize=20)
    print(len(list(O.glob('*.npz'))))
