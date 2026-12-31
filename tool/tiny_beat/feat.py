import numpy as np
SR,N,H=11025,1024,256; FPS=SR/H; OFF=512
def edges():
    e=[3]
    while e[-1]<465: e.append(max(e[-1]+1,int(e[-1]*2**(1/6)+.5)))
    return e
E_=edges(); NB=len(E_)-1
W=0.5-0.5*np.cos(2*np.pi*np.arange(N)/(N-1))
def logspec(pcm):               # int16 -> [frames, NB]
    x=pcm.astype(np.float32)/32768; n=(len(x)-N)//H+1; out=np.zeros((n,NB),np.float32)
    fr=np.lib.stride_tricks.sliding_window_view(x,N)[::H]
    for i in range(0,n,2000):
        m=np.abs(np.fft.rfft(fr[i:i+2000]*W,axis=1)); c=np.concatenate([np.zeros((len(m),1)),np.cumsum(m,1)],1)
        for b in range(NB): out[i:i+2000,b]=np.log1p(100*(c[:,E_[b+1]]-c[:,E_[b]])/(E_[b+1]-E_[b]))
    return out
def inputs(L):                  # -> [frames, 2*NB]
    d=np.zeros_like(L); d[1:]=np.maximum(0,L[1:]-L[:-1])
    return np.concatenate([(L-L.mean(0))*.5,d],1).astype(np.float32)
def t2f(t): return (np.asarray(t)*SR-OFF)/H
def f2t(f): return (np.asarray(f)*H+OFF)/SR
if __name__=='__main__': print(NB,E_)
