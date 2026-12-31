# TinyBeat

The network behind AutoMix's beats, bar lines and "is someone singing" curve: 56,899 parameters,
114 KB of weights inside the app (`lib/services/transition/tiny_beat_weights.dart`), pure Dart, no
runtime and no download. It replaced a 36 MB neural tracker (model + ONNX Runtime).

- `tiny_beat_net.dart`: features (41 log bands + their rises, 43 frames/s) and the net
- `tiny_beat.dart`: beats, octave, bars, times and confidence from the net's output
- this folder: how the weights and the constants were made. Nothing here ships.

## Results

Ballroom (698 clips of 30 s, beats marked by people; never trained on). "Locked" means F > 0.9 at
+-70 ms for the whole clip. The app's Dart code, `run.dart` + `evaluate.py`:

| | spectral-flux tracker (before) | TinyBeat |
|---|---|---|
| beat F / downbeat F | .604 / .350 | .892 / .791 |
| 4/4 at confidence >= .55: beats locked | 29 % | 94 % |
| 4/4 at confidence >= .55: bars locked too | 17 % | 84 % |

The confidence formula was fitted on Ballroom itself; fitted on one half and read on the other it
gives the same figures (83 to 86 % bars locked at p >= .6). The weights never saw it.

Sung or not, per second, 25 unseen clips against a full vocal separator: AUC .93.
Speed: about 350x real time on one PC core. Not measured on a phone here.

Known weak spots: songs without drums, rubato, and some 75-95 BPM songs counted at double speed.
Whole songs were only checked against the teacher, on songs that were also in the training set.

## Data and teachers

Labels were made on a PC by two MIT-licensed models: Beat This! (small0) for beats, Open-Unmix
(umxhq) for vocals. Audio: about 5,600 clips of the FMA dataset and 37 Creative Commons songs. No
audio and no teacher weight is in this repository or in the app.

## Rebuild

Python 3 with numpy, numba, torch, onnxruntime, openunmix, plus ffmpeg. Run from a work folder that
holds `models/` (`beat_this_small0.onnx`, `logmel.onnx`, `vocals.pth`) and `ballroom/`
(`ann/*.beats`, `pcm/*.s16`); `T` is this folder.

    python T/label_beats.py songs.txt fma_lab 4          # teacher beats + 11 kHz PCM
    python T/label_vocals.py songs.txt fma_voc 4         # teacher vocals
    python T/prep.py fma_lab fma_voc d_fma               # features + targets
    python T/train.py d_fma,d_corpus net.pt 64 16        # width 64, 16 minutes on a laptop GPU
    python T/prep_ball.py                                # Ballroom features
    python T/run_net.py net.pt 64 ball.json              # Python decoder on Ballroom
    python T/calibrate.py ball.json                      # confidence coefficients -> tiny_beat.dart
    python T/activations.py net.pt 64 acts.pkl           # octave errors by tempo, cache
    python T/full_songs.py acts.pkl coef.json            # confidence on whole songs
    python T/vocals_check.py acts.pkl
    python T/export.py net.pt 64 lib/services/transition/tiny_beat_weights.dart
    dart compile exe tool/tiny_beat/run.dart -o run.exe && run.exe ballroom/pcm app.json
    python T/evaluate.py app.json                        # the table above

`decode.py` and `tiny_beat.dart` are the same algorithm: change both, then compare them.
`test/tiny_beat_test.dart` holds numbers from the trainer; a new net needs new ones.
