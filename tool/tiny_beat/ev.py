import numpy as np
def f1(ref,est,tol=.07):
    ref=np.asarray(ref);est=np.asarray(est)
    if len(ref)==0 or len(est)==0: return 0.
    i=j=h=0
    while i<len(ref) and j<len(est):
        d=est[j]-ref[i]
        if abs(d)<=tol: h+=1;i+=1;j+=1
        elif d<0: j+=1
        else: i+=1
    return 2*h/(len(ref)+len(est))
def ann(p):
    a=[l.split() for l in open(p) if l.strip()]
    return np.array([float(x[0]) for x in a]),np.array([float(x[0]) for x in a if int(x[1])==1]),max(int(x[1]) for x in a)
