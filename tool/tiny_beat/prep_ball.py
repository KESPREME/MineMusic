import sys,numpy as np; from pathlib import Path; from multiprocessing import Pool
from feat import *
def f(p):
    L=logspec(np.fromfile(p,np.int16)); np.save('ballroom/L/'+p.stem+'.npy',L.astype(np.float16))
if __name__=='__main__':
    Path('ballroom/L').mkdir(exist_ok=True)
    with Pool(4) as P: P.map(f,list(Path('ballroom/pcm').glob('*.s16')),chunksize=20)
