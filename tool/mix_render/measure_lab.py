"""Numbers for the mixes of test/lab/native_mix_lab_test.dart (needs ffmpeg and numpy).

  python tool/mix_render/measure_lab.py <MIX_LAB_WORK>/mixes

Per mix: `jump` the biggest change of short-term loudness (1.5 s steps) from 3 s before the mix to 3 s
after it, `dip` the lowest and `bump` the highest it goes against the straight line between the two songs
(LU), `peak` the true peak of the overlap (dBTP), `bass` the share of the overlap in which both songs have a full bass
(each within 9 dB of its own loudest), `gap` the longest near-silence (ms).
"""
import glob, json, os, re, subprocess, sys
import numpy as np
from concurrent.futures import ThreadPoolExecutor


def pcm(p, extra=()):
    r = subprocess.run(['ffmpeg', '-v', 'error', '-i', p, *extra, '-f', 'f32le', '-ac', '1', '-ar', '4000', '-'], capture_output=True)
    return np.frombuffer(r.stdout, np.float32)


def short_term(p, cut=()):
    r = subprocess.run(['ffmpeg', '-hide_banner', '-nostats', *cut, '-i', p, '-af', 'ebur128=peak=true', '-f', 'null', '-'], capture_output=True, text=True).stderr
    s = [(float(a), float(b)) for a, b in re.findall(r't:\s*([\d.]+).*?S:\s*(-?[\d.]+)', r)]
    return np.array(s), float(re.findall(r'Peak:\s*(-?[\d.]+|-inf)', r)[-1])


def rms(x, n):
    m = len(x) // n
    return 20 * np.log10(np.sqrt((x[:m * n].reshape(m, n) ** 2).mean(1)) + 1e-9)


def one(j):
    b = j[:-5]
    plan = json.load(open(j))
    end = (plan['outEndMs'] - plan['takeoverMs']) / 1000
    s, _ = short_term(b + '.wav')
    t0, t1 = 10.0, 10.0 + end
    # Only the mixed part: the songs around it are copies, with whatever peaks they were mastered to.
    peak = short_term(b + '.wav', ('-ss', str(t0), '-t', str(end)))[1]
    # short-term loudness looks back 3 s: read it 1.5 s late to centre it
    at = lambda t: np.interp(t + 1.5, s[:, 0], s[:, 1])
    g = np.arange(t0 - 3, t1 + 3.01, .5)
    v = at(g)
    line = np.interp(g, [t0, t1], [at(t0 - 2), at(t1 + 2)])
    lowA, lowB = (rms(pcm(b + e, ('-af', 'lowpass=150,lowpass=150')), 1000) for e in ('.a.wav', '.b.wav'))
    k = int(end * 4)
    both = (lowA[:k] > lowA[:k].max() - 9) & (lowB[:k] > lowB[:k].max() - 9)
    m = rms(pcm(b + '.wav'), 200)
    quiet = m < m.max() - 45
    run = best = 0
    for q in quiet:
        run = run + 1 if q else 0
        best = max(best, run)
    return os.path.basename(b), dict(type=plan['type'], len=round(t1 - t0, 1), jump=np.abs(v[3:] - v[:-3]).max(), dip=(v - line).min(),
                                     bump=(v - line).max(), peak=peak, bass=both.mean(), gap=best * 50)


if __name__ == '__main__':
    with ThreadPoolExecutor(4) as e:
        R = list(e.map(one, sorted(glob.glob(sys.argv[1] + '/*.json'))))
    for n, r in R:
        print(f"{n:32s} {r['type']} {r['len']:5.1f}s jump {r['jump']:4.1f} dip {r['dip']:5.1f} bump {r['bump']:4.1f} peak {r['peak']:5.1f} both-bass {r['bass']:.2f} gap {r['gap']:4d}")
    for k in ('jump', 'dip', 'bump', 'peak', 'bass', 'gap'):
        x = np.array([r[k] for _, r in R])
        print(f"{k:5s} median {np.median(x):6.2f}  worst {x.min() if k == 'dip' else x.max():6.2f}")
