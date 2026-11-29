# Predicting transmitter equalizer taps

Extract the ZIP and open this folder in MATLAB R2025b with Deep Learning Toolbox. 
In the MATLAB Command Window, run:

```matlab
generate_data
run_analysis
```

Or, from Windows Command Prompt in the extracted folder:

```cmd
matlab -batch "generate_data; run_analysis"
```

generate_data downloads the public IEEE channel models and COM 3.70. It saves the pulses and 416 transmitter settings per channel under `data/`. 
run_analysis trains the networks and compares fixed, grid-best and learned settings on 21 held-out channels. Each run writes `results.csv` and five plots to `output/<timestamp>/`.

Once the sweep is saved, you can rerun just `run_analysis`.

`load_channels.m` connects them to the local COM solver. data generation reads a pulse and scores the grid. analysis reuses the same scoring function for the held-out channels. `helpers.m` trains the networks and rounds predictions to valid taps.

Reference Windows result: median margin loss 4.520949 dB, worst 6.399737 dB, COM RMSE 4.268688 dB. Learned taps improved 6 channels, tied 13 and worsened 2 relative to fixed taps.

Based on Wang and Hu, [A COM Based High Speed Serial Link Optimization Using Machine Learning](https://doi.org/10.1587/transele.2021ESP0003) (2022).
