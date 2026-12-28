# window confidence against the teacher on whole songs. args cache.pkl coefs.json [weak]
import sys,json,pickle,numpy as np; from decode import decode; from ev import f1
A=[a for a in pickle.load(open(sys.argv[1],'rb')) if a[1]]; c=json.load(open(sys.argv[2])); wk=float(sys.argv[3]) if len(sys.argv)>3 else .6
T=lambda x:(np.asarray(x)*256+512)/11025
def prob(s): x=np.array([s['bm'],s['dm'],s['do'],s['even'],s['glob'],min(s['jumps'],.1)*10,s['M']==3,s['off']],float); return 1/(1+np.exp(-(x@np.array(c['c'])+c['b'])))
P=[];Y=[];S=[]
for s,_,q,o,b,d,v in A:
    r=decode(o[0],o[1],weak=wk); B,D=T(b),T(d); y=[];p=[]
    for w,(a,z) in zip(r['win'],r['span']):
        g=lambda v:v[(v>=a-.1)&(v<=z+.1)]; y.append(f1(g(B),g(r['beats']))>.9 and f1(g(D),g(r['downs']))>.9); p.append(prob(w))
    P+=p;Y+=y;S.append((np.mean(p),np.mean(y))); print(f"{s:14s} teacher {60/np.median(np.diff(B)):6.1f} q {q:.2f} ours {r['bpm']:6.1f} M{r['win'][0]['M']} conf {np.mean(p):.2f} locked {np.mean(y):.2f}")
P=np.array(P);Y=np.array(Y);S=np.array(S)
for a,z in((0,.2),(.2,.4),(.4,.55),(.55,.7),(.7,.85),(.85,1.01)): k=(P>=a)&(P<z); print('window p',a,z,k.sum(),'bar-locked',Y[k].mean().round(2) if k.any() else '-')
for t in(.4,.5,.55,.6,.7): k=S[:,0]>=t; print('song conf>=',t,k.sum(),'mean locked',S[k,1].mean().round(2),'| below',S[~k,1].mean().round(2))
