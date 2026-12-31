"""Numbers for the mixes of test/lab/native_mix_lab_test.dart (needs ffmpeg and numpy).

  python tool/mix_render/measure_lab.py <MIX_LAB_WORK>/mixes
  python tool/mix_render/measure_lab.py <before>/mixes <after>/mixes     (the same pairs, with the gates)

Per mix: `jump` the biggest change of short-term loudness (1.5 s steps) from 3 s before the mix to 3 s
after it, `dip` the lowest and `bump` the highest it goes against the straight line between the two songs
(LU), `peak` the true peak of the overlap (dBTP), `bass` the share of the overlap in which both songs have a full bass
(each within 9 dB of its own loudest), `gap` the longest near-silence (ms).

`enter` seconds from the takeover until the incoming song alone is within 18 dB of its own peak,
`voices` seconds of the overlap in which both analysis curves have a voice, `swapdip` the deepest hole
below 150 Hz within 1 s of the swap, against the line between the low end before and after it (dB, one
beat windows), `tail` the loudest 200 ms of the outgoing song alone in the 2.5 s after the overlap,
under its own loudest (dB, -90 = nothing), `skip` seconds of the outgoing song's music never heard.
"""
import glob, json, os, re, subprocess, sys
import numpy as np
from concurrent.futures import ThreadPoolExecutor

SR = 4000


def pcm(p, extra=()):
    r = subprocess.run(['ffmpeg', '-v', 'error', '-i', p, *extra, '-f', 'f32le', '-ac', '1', '-ar', str(SR), '-'], capture_output=True)
    return np.frombuffer(r.stdout, np.float32)


def short_term(p, cut=()):
    r = subprocess.run(['ffmpeg', '-hide_banner', '-nostats', *cut, '-i', p, '-af', 'ebur128=peak=true', '-f', 'null', '-'], capture_output=True, text=True).stderr
    s = [(float(a), float(b)) for a, b in re.findall(r't:\s*([\d.]+).*?S:\s*(-?[\d.]+)', r)]
    return np.array(s), float(re.findall(r'Peak:\s*(-?[\d.]+|-inf)', r)[-1])


def rms(x, n):
    m = len(x) // n
    return 20 * np.log10(np.sqrt((x[:m * n].reshape(m, n) ** 2).mean(1)) + 1e-9)


def sliding(x, win, hop):
    """RMS (dB) of the windows of `win` seconds every `hop` seconds, and their centres (s)."""
    n, h = int(win * SR), int(hop * SR)
    if len(x) < n:
        return np.zeros(0), np.zeros(0)
    c = np.concatenate([[0.0], np.cumsum(x.astype(np.float64) ** 2)])
    at = np.arange(0, len(x) - n + 1, h)
    return 10 * np.log10((c[at + n] - c[at]) / n + 1e-18), (at + n / 2) / SR


def voice(a):
    """The vocal curve of an analysis (base 36, one digit a second) as a lookup by ms."""
    v = [int(ch, 36) * 100 / 35 for ch in a.get('vc', '')]
    at = a.get('vf', 0)
    return lambda ms: 0 <= (ms - at) // 1000 < len(v) and v[int((ms - at) // 1000)] >= 49.9


def song_ms(env, t):
    """Ms of a song played over the first t ms of the mix at the rate envelope env (empty: 1)."""
    if not env:
        return t
    ts = np.linspace(0, t, max(2, int(t / 20)))
    return float(np.trapezoid(np.interp(ts, [p[0] for p in env], [p[1] for p in env]), ts))


def voices(plan, d, work):
    va, vb = (voice(json.load(open(f"{work}/analysis/{plan[k]}.json"))) for k in ('outId', 'inId'))
    env = plan['env']
    n = 0
    for k in range(int(d * 10)):
        t = k * 100 + 50
        if va(plan['takeoverMs'] + song_ms(env.get('outRate'), t)) and vb(plan['cueMs'] + song_ms(env.get('inRate'), t)):
            n += 1
    return n / 10


def one(j):
    b = j[:-5]
    plan = json.load(open(j))
    meta = json.load(open(b + '.meta'))
    # The mix's own length (a stretched mix is not as long as the song it covers).
    end = plan['env']['outGain'][-1][0] / 1000
    s, _ = short_term(b + '.wav')
    t0, t1 = 10.0, 10.0 + end
    # Only the mixed part: the songs around it are copies, with whatever peaks they were mastered to.
    peak = short_term(b + '.wav', ('-ss', str(t0), '-t', str(end)))[1]
    # short-term loudness looks back 3 s: read it 1.5 s late to centre it
    at = lambda t: np.interp(t + 1.5, s[:, 0], s[:, 1])
    g = np.arange(t0 - 3, t1 + 3.01, .5)
    v = at(g)
    line = np.interp(g, [t0, t1], [at(t0 - 2), at(t1 + 2)])
    low = ('-af', 'lowpass=150,lowpass=150')
    lowA, lowB = (rms(pcm(b + e, low), 1000) for e in ('.a.wav', '.b.wav'))
    k = int(end * 4)
    both = (lowA[:k] > lowA[:k].max() - 9) & (lowB[:k] > lowB[:k].max() - 9)
    m = rms(pcm(b + '.wav'), 200)
    quiet = m < m.max() - 45
    run = best = 0
    for q in quiet:
        run = run + 1 if q else 0
        best = max(best, run)

    lb, tb = sliding(pcm(b + '.b.wav'), .1, .02)
    loud = np.nonzero(lb >= lb.max() - 18)[0]
    enter = float(max(0, tb[loud[0]] - .05)) if len(loud) else end

    beat = 60 / meta['bpmOut'] if meta['bpmOut'] > 0 else .75
    lm, tm = sliding(pcm(b + '.wav', low), min(1.0, max(.4, beat)), .02)
    sw = t0 + plan['handoffMs'] / 1000
    power = lambda lo, hi: 10 * np.log10(np.mean(10 ** (lm[(tm >= lo) & (tm <= hi)] / 10)))
    ref = np.interp(tm, [sw - 2.5, sw + 2.5], [power(sw - 4, sw - 1), power(sw + 1, sw + 4)])
    near = (tm >= sw - 1) & (tm <= sw + 1)
    swapdip = float((lm - ref)[near].min())

    la, ta = sliding(pcm(b + '.a.wav'), .2, .02)
    after = (ta >= end + .1) & (ta <= end + 2.5)
    tail = float(max(-90, la[after].max() - la.max())) if after.any() else -90.0

    return os.path.basename(b), dict(
        type=plan['type'], len=round(end, 1), jump=float(np.abs(v[3:] - v[:-3]).max()), dip=float((v - line).min()),
        bump=float((v - line).max()), peak=peak, bass=float(both.mean()), gap=best * 50, enter=round(enter, 2),
        voices=voices(plan, end, os.path.dirname(os.path.dirname(os.path.abspath(j)))), swapdip=round(swapdip, 1),
        tail=round(tail, 1), skip=round((meta['contentEnd'] - plan['outEndMs']) / 1000, 1),
        unanchored=meta['anchor'] is None and meta['outro'] is None, confOut=meta['confOut'], confIn=meta['confIn'],
        cue=round(plan['cueMs'] / 1000, 2), echo=bool(plan.get('echoMs', 0)))


def measure(folder):
    with ThreadPoolExecutor(4) as e:
        return dict(e.map(one, sorted(glob.glob(folder + '/*.json'))))


def show(R):
    for n, r in R.items():
        print(f"{n:32s} {r['type']} {r['len']:5.1f}s jump {r['jump']:4.1f} dip {r['dip']:5.1f} bump {r['bump']:4.1f} peak {r['peak']:5.1f} "
              f"both-bass {r['bass']:.2f} gap {r['gap']:4d} | cue {r['cue']:5.1f} enter {r['enter']:5.2f} voices {r['voices']:4.1f} "
              f"swapdip {r['swapdip']:5.1f} tail {r['tail']:5.1f} skip {r['skip']:4.1f}")
    for k in ('jump', 'dip', 'bump', 'peak', 'bass', 'gap', 'len', 'enter', 'voices', 'swapdip', 'tail'):
        x = np.array([r[k] for r in R.values()])
        print(f"{k:7s} median {np.median(x):6.2f}  worst {x.min() if k in ('dip', 'swapdip') else x.max():6.2f}")


def compare(A, B):
    names = sorted(set(A) | set(B))
    key = lambda n: n.split('_', 1)[0]
    print('| pair | type | overlap s | cue s | B at -18 dB s | both voices s | 150 Hz swap dip dB | both basses | tail dB | skipped s | conf out/in |')
    print('|---|---|---|---|---|---|---|---|---|---|---|')
    for n in names:
        a, b = A.get(n), B.get(n)
        if not a or not b:
            print(f'| {n} | missing |')
            continue
        f = lambda k, p='.1f': f'{a[k]:{p}} -> {b[k]:{p}}'
        print(f"| {n[3:]} | {a['type']} -> {b['type']} | {f('len')} | {f('cue')} | {f('enter', '.2f')} | {f('voices')} | {f('swapdip')} "
              f"| {a['bass'] * 100:.0f}% -> {b['bass'] * 100:.0f}% | {f('tail', '.0f')} | {f('skip')} | {b['confOut']:.2f}/{b['confIn']:.2f} |")
    med = lambda R, k, keep=lambda r: True: float(np.median([r[k] for r in R.values() if keep(r)] or [float('nan')]))
    tot = lambda R, k: float(sum(r[k] for r in R.values()))
    un = lambda r: r['unanchored']
    # The tail gate is read on the pairs that had one: where there was none there is nothing to lower.
    had = [n for n in names if n in A and n in B and A[n]['tail'] > -60]
    tails = [float(np.median([R[n]['tail'] for n in had])) for R in (A, B)]
    low = [n for n, r in B.items() if min(r['confOut'], r['confIn']) < .30 and r['type'] in 'FB']
    gates = [
        ('entry time median lower', med(A, 'enter'), med(B, 'enter'), med(B, 'enter') < med(A, 'enter')),
        ('shared vocal seconds (total) >= 50% fewer', tot(A, 'voices'), tot(B, 'voices'), tot(B, 'voices') <= .5 * tot(A, 'voices')),
        ('median overlap of unanchored pairs <= 8 s', med(A, 'len', un), med(B, 'len', un), med(B, 'len', un) <= 8.05),
        ('worst 150 Hz swap dip smaller', min(r['swapdip'] for r in A.values()), min(r['swapdip'] for r in B.values()),
         min(r['swapdip'] for r in B.values()) > min(r['swapdip'] for r in A.values())),
        ('both basses together <= 2% (worst pair)', max(r['bass'] for r in A.values()) * 100, max(r['bass'] for r in B.values()) * 100,
         max(r['bass'] for r in B.values()) <= .02),
        ('echo tail >= 5 dB lower (median, pairs that had one)', tails[0], tails[1], tails[0] - tails[1] >= 5),
        ('no F or B at confidence < .30', sum(min(r['confOut'], r['confIn']) < .30 and r['type'] in 'FB' for r in A.values()), len(low), not low),
        ('same number of mixed pairs', len(A), len(B), len(A) == len(B)),
    ]
    print()
    print('| gate | before | after | |')
    print('|---|---|---|---|')
    for name, x, y, ok in gates:
        print(f"| {name} | {x:.2f} | {y:.2f} | {'PASS' if ok else 'FAIL'} |")


if __name__ == '__main__':
    if len(sys.argv) > 2:
        compare(measure(sys.argv[1]), measure(sys.argv[2]))
    else:
        show(measure(sys.argv[1]))
