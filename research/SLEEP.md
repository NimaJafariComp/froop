# What can heart rate alone tell us about sleep?

Froop estimates four states from pulse data. The main challenge is distinguishing quiet wakefulness from sleep. A missing block stays blank, so inspect coverage alongside any estimate.

## Experimental results

The exploratory evaluation used 31 Apple Watch nights and 25,256 eligible polysomnography-labeled epochs. Each participant stayed in one fold of a five-fold comparison. The model and abstention threshold were chosen after reviewing those folds. There was no untouched test set.

| Evaluation | Epochs scored | Four-state accuracy | Always predict light |
| --- | ---: | ---: | ---: |
| Before abstention | 25,256 | 57.61% | 56.56% |
| Top-two margin ≥ 0.40 | 20,831 | 60.64% | 55.60% |

For the retained subset, balanced accuracy was 62.48% and Cohen’s κ was 0.425. Only 792 of 1,750 retained wake epochs were identified correctly. Filtering removed 4,425 epochs. This evaluation used a public dataset and known laboratory timing. It cannot establish accuracy on an MG or with automatically detected sleep boundaries.

## Reproduce the experiment

1. Obtain [Walch (2019), version 1.0.0 on PhysioNet](https://physionet.org/content/sleep-accel/1.0.0/). Keep the original directory layout under the ignored `.build/psg-bench/` folder, including the checksum manifest.
2. Use a Python environment with NumPy and scikit-learn. The recorded experiment used NumPy 2.5.5 and scikit-learn 1.10.0.
3. From the repository root run `python3 -B scripts/stage_experiment.py`. See [the training script](../scripts/stage_experiment.py) for features and fold assignment, and [the Swift implementation](../Pulse/SleepTimeline.swift) for on-device inference.

The model uses 30-second pulse medians with at least three observations, within-night centering, elapsed time and local context. A class-balanced multinomial model supplies emissions. Training-fold transition counts with unit smoothing inform the forward and backward passes. Missing windows break the sequence.

## Attribution

The fitted parameters derive from Olivia Walch, *Motion and heart rate from a wrist-worn wearable and labeled sleep from polysomnography* (2019), PhysioNet. [Dataset DOI](https://doi.org/10.13026/hmhs-py35) · [ODC Attribution 1.0](https://opendatacommons.org/licenses/by/1-0/) · [Study](https://doi.org/10.1093/sleep/zsz180). The underlying dataset is distributed separately under its own terms.

[OpenStrap](https://github.com/OpenStrap/analytics) and [NOOP](https://github.com/ryanbr/noop) informed the choice of timing and variability features. Froop fits its own model. The repository does not bundle either application.
