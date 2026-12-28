# sung seconds: net vs teacher (umxhq). args cache.pkl
import sys,pickle,numpy as np
A=pickle.load(open(sys.argv[1],'rb'))
for n,full in(('unseen clips',False),('songs',True)):
    P=[];V=[]
    for s,f,q,o,b,d,v in A:
        if f!=full or v[0]<0: continue
        k=43; m=min(len(v),o.shape[1])//k; P.append(o[2][:m*k].reshape(m,k).mean(1)); V.append(v[:m*k].reshape(m,k).mean(1))
    if not P: print(n,'none'); continue
    p,v=np.concatenate(P),np.concatenate(V); y=v>.5; r=np.argsort(np.argsort(p)); auc=(r[y].mean()-(y.sum()-1)/2)/(~y).sum()
    print(n,len(P),'seconds',len(p),'sung',y.mean().round(2),'corr',np.corrcoef(p,v)[0,1].round(2),'AUC',auc.round(3))
    for t in(.35,.5,.65): g=p>t; print('  >',t,'precision',y[g].mean().round(2),'recall',g[y].mean().round(2))
