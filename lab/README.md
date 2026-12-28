# Froop Signal Lab

**How much of a recording can we trust after a missed sample, a clock rollover or a broken transfer?** This portable experiment follows a known optical pattern and six motion axes through capture, serialization, replay and local storage. Every sample comes from a deterministic fixture. The lab runs independently of the iPhone app and requires no wearable, radio, SDK or network.

## Run the experiment

Use Make, a C11 compiler, Python 3.10 or newer with SQLite, and either `sha256sum` or `shasum`. Run these commands from the repository root.

```sh
make -C lab check
cd lab
./build/simulate 2 > build/second.sim
python3 -B replay.py build/host/build_id.h build/original.sim build/second.sim
```

A successful comparison prints `Synthetic response criterion met (E2 only)`. E2 is the project's simulation evidence level. Both processes generated the same controlled stimulus. This checks the path from sample to score, without establishing physical sensor behavior or physiological accuracy.

For additional checks, run `make sanitize` inside this directory with a compiler that supports AddressSanitizer and UndefinedBehaviorSanitizer.

## What the tests measure

| Question | Experiment | Expected behavior |
| --- | --- | --- |
| Can sensor time survive counter rollover? | [Motion](motion.c) receives a wrapping 16-bit counter. The [optical fixture](simulate.c) crosses the 32-bit clock boundary. | Preserve increasing ticks and the original sensor values. Reject ambiguous jumps. |
| Can we align unequal sample rates? | [Replay](replay.py) maps 410 six-axis frames at 100 Hz onto the clock of 205 optical words at 50 Hz using two time anchors. | Reject extrapolation, excessive drift or displaced anchors. Retain every raw value. |
| Is the optical response distinguishable from a control? | Ten pairs switch between two simulated light levels, alternating their order. Ten control pairs stay at the same level. | [The response check](optical_check.py) screens timing before comparing settled values. The first 20 ms of each 100 ms window remain in the archive but are excluded from the comparison. |
| Does the recorder fail visibly? | Run 3 deliberately faults partway through capture. [Frame tests](test_frame.c) also retry transfers with alternating buffer sizes. | Keep the readable prefix and its fault codes. Exclude failed runs from scoring. Retries produce identical bytes. |
| Can storage hide a conflicting replay? | [The archive](bench.py) compresses each record, commits it to SQLite, reopens it and verifies the original bytes. | Identical inputs are idempotent. Different bytes with the same recording identity are preserved and flagged. |
| Does a downstream model consume the expected signal? | [A two-centroid classifier](sim_model.py) fits settled optical values from one generated run and labels a repeat. | Detect broken data handling. Repeating a synthetic pattern says nothing about performance on people. |

## Inside a record

The lab's own little-endian format starts with a 64-byte header. It includes a source tag, build fingerprint, boot and run markers, profile, optical channel, tick frequency, row counts and fault codes. [The recorder](record.c) writes optical rows first, then motion rows, followed by a four-byte CRC for accidental corruption. The combined fixture produces **14,008 bytes**.

| Row | Bytes | Contents |
| --- | ---: | --- |
| Optical | 24 | Sequence, extended event tick, native word, channel tag |
| Motion | 22 | Extended tick, original 16-bit timestamp, three acceleration and three angular-rate counts |

`SIM1` identifies generated data. The offline decoder can inspect a separate `RAW1` tag, but the synthetic scoring path rejects it. The build fingerprint identifies a local recipe. It does not authenticate the source of a measurement. The optional SQLite archive is unencrypted. Use synthetic inputs only.

## Scope of the hardware research

The [optical](afe.c), [temperature](as6221.c) and [motion](icm45686.c) modules model specific register formats from public component documentation. The source comments link to those references. Callbacks supply the register values in memory. The temperature test preserves the raw word and signed count separately from the optical and motion recording.

The simulated rates, register profiles and error tolerances are choices for this experiment. They do not identify the components inside a commercial wearable. This directory contains no board startup code, installation image, wireless transport or vendor software.
