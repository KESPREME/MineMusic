# Reference beats from Beat This! small0 (PC only)
import numpy as np, onnxruntime as ort, subprocess
from pathlib import Path
M=Path('models')
so=ort.SessionOptions(); so.intra_op_num_threads=1; so.inter_op_num_threads=1; so.enable_cpu_mem_arena=False; so.enable_mem_pattern=False
_s={}
def sess(n):
    if n not in _s: _s[n]=ort.InferenceSession(str(M/n),so,providers=['CPUExecutionProvider'])
    return _s[n]
def load(p,sr):
    r=subprocess.run(['ffmpeg','-v','error','-i',str(p),'-ac','1','-ar',str(sr),'-f','f32le','-'],capture_output=True)
    return np.frombuffer(r.stdout,np.float32)
def logits(x):
    mel=sess('logmel.onnx').run(None,{'audio':x[None]})[0]; N=len(mel); st=1500-12
    starts=[-6+k*st for k in range((N+st-1)//st)]
    if N>st: starts[-1]=N-1494
    b=np.full(N,-1000.,np.float32); d=b.copy()
    for s in reversed(starts):
        a=max(s,0); e=min(s+1500,N)
        c=np.pad(mel[a:e],((max(0,-s),max(0,min(6,s+1500-N))),(0,0)))
        o=sess('beat_this_small0.onnx').run(['beat_logits','downbeat_logits'],{'mel':c[None].astype(np.float32)})
        for dst,src in((b,o[0].ravel()),(d,o[1].ravel())):
            q=src[6:-6]; at=s+6; lo=max(0,-at); hi=min(len(q),N-at); dst[at+lo:at+hi]=q[lo:hi]
    return b,d
def picks(b,d):
    def pk(l):
        p=np.pad(l,3,constant_values=-np.inf); m=np.max([p[i:i+len(l)] for i in range(7)],0)
        f=np.nonzero((l==m)&(l>0))[0]; out=[]
        for v in f:
            if out and v-out[-1]<=1: continue
            out.append(v)
        return np.array(out)/50.
    B=pk(b);D=pk(d)
    if len(B): D=np.unique([B[np.argmin(abs(B-t))] for t in D])
    return B,D
if __name__=='__main__':
    import time,sys
    x=load(sys.argv[1],22050); t=time.time(); b,d=logits(x); print(len(x)/22050,'s in',time.time()-t); B,D=picks(b,d); print(len(B),len(D),60/np.median(np.diff(B)))
