import numpy as np
FPS=11025/256

from numba import njit
@njit(cache=True)
def _dp(e,lo,hi,pen):
    n=len(e); S=np.empty(n); P=np.full(n,-1)
    for t in range(n):
        S[t]=e[t] if t<hi else -1e9
        if t<lo: continue
        top=-1e300; at=-1
        for l in range(lo,min(hi,t)+1):
            v=S[t-l]+pen[l-lo]
            if v>=top: top=v; at=t-l
        if top>0 or t>=hi: S[t]=e[t]+top; P[t]=at
    return S,P
def dp(e,tau,lam):
    """best beat path for period tau (frames): e = emission per frame (log-odds minus bias)"""
    n=len(e); lo=max(1,int(round(tau*.8))); hi=min(n-1,int(round(tau*1.25))); lags=np.arange(lo,hi+1)
    S,P=_dp(np.asarray(e,np.float64),lo,hi,-lam*np.log(lags/tau)**2)
    t=n-hi+int(np.argmax(S[n-hi:])); sc=S[t]; path=[]
    while t>=0: path.append(t); t=P[t]
    return sc,path[::-1]
def periods(b,k=4):
    x=b-b.mean(); n=len(x); m=1<<int(np.ceil(np.log2(2*n))); F=np.fft.rfft(x,m); ac=np.fft.irfft(F*np.conj(F),m)[:n]
    lo,hi=int(FPS*60/210),int(FPS*60/52); L=np.arange(lo,hi+1); ac=ac/(n-np.arange(n)+1)
    s=np.array([sum(w*ac[min(n-1,max(0,int(round(j*l))-1)):int(round(j*l))+2].max() for j,w in((1,1),(2,.8),(4,.6)) if j*l+2<n) for l in L])
    out=[]; s=s.copy()
    for _ in range(k):
        i=int(np.argmax(s)); out.append(float(L[i])); s[abs(np.log(L/L[i]))<.12]=-1e9
    return out
def bars(dl,pen=5.,three=2.):
    """phase of each beat by Viterbi for meter 4 and 3. dl: downbeat log-odds at beats"""
    best=None
    for M in(4,3):
        n=len(dl); S=np.zeros(M); B=np.zeros((n,M),int)
        def em(i,m): return dl[i] if m==0 else 0.
        for i in range(n):
            N=np.empty(M)
            j=int(np.argmax(S))
            for m in range(M):
                a=S[(m-1)%M]; q=(m-1)%M
                if S[j]-pen>a: a=S[j]-pen; q=j
                N[m]=a+em(i,m); B[i,m]=q
            S=N
        m=int(np.argmax(S)); sc=S[m]-(0 if M==4 else three); ph=np.empty(n,int)
        for i in range(n-1,-1,-1): ph[i]=m; m=B[i,m]
        if best is None or sc>best[0]: best=(sc,M,ph)
    return best
def refine(bt,b):
    """sub-frame beat times: parabolic peak, then a local line over +-8 beats"""
    t=np.array(bt,float); n=len(b)
    for i,f in enumerate(bt):
        j=max(1,min(n-2,f)); j=j-1+int(np.argmax(b[j-1:j+2])); j=max(1,min(n-2,j)); a,c,d=b[j-1],b[j],b[j+1]; q=a-2*c+d
        t[i]=j+(0 if abs(q)<1e-9 else np.clip(.5*(a-d)/q,-.5,.5))
    o=t.copy()
    for i in range(len(t)):
        a,z=max(0,i-8),min(len(t),i+9); k=np.arange(a,z); y=t[a:z]
        for _ in range(2):  # fit, drop outliers, fit
            p=np.polyfit(k,y,1); r=y-np.polyval(p,k); g=abs(r)<=max(1.,2*np.median(abs(r)))
            if g.all() or g.sum()<6: break
            k,y=k[g],y[g]
        v=np.polyval(p,i); o[i]=v if abs(v-t[i])<2.5 else t[i]
    return o
def lo(p): p=np.clip(p,1e-4,1-1e-4); return np.log(p/(1-p))
def contrast(p,pb):
    x=lo(np.array([pb[max(0,f-1):f+2].max() for f in p])); g=[abs(x[i:i+16:2].mean()-x[i+1:i+16:2].mean()) for i in range(0,len(x)-15,16)]
    return float(np.median(g)) if g and 60*FPS/np.median(np.diff(p))>104 else 0.
def windows(n,w=64):
    k=max(1,n//w); return [(i*w,n if i==k-1 else (i+1)*w) for i in range(k)]
def decode(pb,pd,bias=-.4,dbias=0.,lam=60.,prior=0.,three=2.,slip=8.,weak=.6):
    e=np.clip(lo(pb)-bias,-3,4); best=None
    for tau in periods(pb):
        s,p=dp(e,tau,lam)
        for _ in range(1):
            if len(p)>8: s,p=dp(e,float(np.median(np.diff(p[len(p)//8:]))),lam)
        s-=prior*len(p)*np.log2(60*FPS/float(np.median(np.diff(p)))/120)**2 if len(p)>8 else 0
        if best is None or s>best[0]: best=(s,p)
    s,p=best
    if len(p)<8: return None
    if contrast(p,pb)>weak:   # every other beat is weak: counted at double speed
        q=dp(e,2*float(np.median(np.diff(p))),lam)
        if len(q[1])>8: s,p=q
    pm=np.array([pd[max(0,f-1):f+2].max() for f in p]); bm=np.array([pb[max(0,f-1):f+2].max() for f in p])
    sc,M,ph=bars(np.clip(lo(pm)-dbias,-3,5),slip,three); f=refine(p,pb); t=(f*256+512)/11025
    iv=np.diff(f); loc=np.array([np.median(iv[max(0,i-8):i+8]) for i in range(len(iv))])
    ev_=abs(np.diff(p)-loc)<=1.6; sl=np.diff(ph)%M!=1; mid=np.array([pb[max(0,(a+b)//2-1):(a+b)//2+2].max() for a,b in zip(p,p[1:])]); W=[]
    for a,z in windows(len(p)):
        h=ph[a:z]==0; y=slice(a,min(z,len(iv))); med=np.median(iv[y])
        W.append(dict(bm=float(bm[a:z].mean()),dm=float(pm[a:z][h].mean()) if h.any() else 0,do=float(pm[a:z][~h].mean()),even=float(ev_[y].mean()),
            glob=float(np.mean(abs(loc[y]-med)<.03*med)),jumps=float(sl[y].mean()),M=M,off=float(mid[y].mean())))
    return dict(beats=t,downs=t[ph==0],bpm=60*FPS/float(np.median(loc)),st=W[0],win=W,span=[(t[a],t[z-1]) for a,z in windows(len(p))])
