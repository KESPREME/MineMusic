# teacher beat labels on the GPU (DirectML): args listfile outdir decode_threads
import sys,time,os,subprocess
import numpy as np, onnxruntime as ort, bt
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
o=ort.SessionOptions(); o.enable_mem_pattern=False; o.log_severity_level=3
g=ort.InferenceSession(str(bt.M/'beat_this_small0.onnx'),o,providers=['DmlExecutionProvider','CPUExecutionProvider'])
mel=bt.sess('logmel.onnx')
O=Path(sys.argv[2]); O.mkdir(parents=True,exist_ok=True)
class M:                       # caches the mel computed by the worker thread
    def __init__(s,m): s.m=m
    def run(s,*a): return [s.m]
def dec(p):
    s=Path(p).stem
    try:
        r=subprocess.run(['ffmpeg','-v','quiet','-y','-threads','1','-i',p,'-ac','1','-ar','11025','-f','s16le',str(O/(s+'.s16')),'-ac','1','-ar','22050','-f','f32le','-'],capture_output=True)
        x=np.frombuffer(r.stdout,np.float32)
        if len(x)<22050*10: return s,None
        return s,mel.run(None,{'audio':x[None]})[0]
    except Exception as e: print(p,e,flush=True); return s,None
L=[l.strip() for l in open(sys.argv[1]) if l.strip()]
L=[l for l in L if os.path.exists(l) and not (O/(Path(l).stem+'.npz')).exists()]
t=time.time(); n=0; lim=float(sys.argv[4]) if len(sys.argv)>4 else 1e9
with ThreadPoolExecutor(int(sys.argv[3])) as P:
    for i in range(0,len(L),16):
        for s,m in P.map(dec,L[i:i+16]):
            if m is None: continue
            bt._s['logmel.onnx']=M(m); bt._s['beat_this_small0.onnx']=g
            b,d=bt.logits(np.zeros(1,np.float32)); np.savez(O/(s+'.npz'),b=b.astype(np.float16),d=d.astype(np.float16)); n+=1
        if i%160==0: print(i,len(L),round(time.time()-t),flush=True)
        if time.time()-t>lim: break
print('DONE',n,round(time.time()-t))
