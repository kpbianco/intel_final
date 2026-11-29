% Download channels, sample their pulses and score grid.
function generate_data()
here = fileparts(mfilename('fullpath'));
root = fullfile(here,'data');
% COM (channel operation margin) reads the channels and a local solver.
mkdir(root,'archives');
mkdir(root,'raw');
mkdir(root,'solver');
cases = channel_list();
prepare_packs(root,cases);
cfg = settings();
parameter = com_parameters();
[score_channel,read_pulse] = load_channels(root,parameter);

% Wang and Hu, Example uses 16 precursor values and 26 postcursor values
% The main tap gets the remaining amplitude. 
%Vary postcursor  so tied margins have a consistent order.
preSteps = round(cfg.pre_range/cfg.tap_step);
postSteps = round(cfg.post_range/cfg.tap_step);
[post,pre] = ndgrid(postSteps(1):postSteps(2),preSteps(1):preSteps(2));
side = [pre(:),post(:)] * cfg.tap_step;
grid = [side(:,1),1-sum(abs(side),2),side(:,2)];

% Copy their figure styles
ui = -4:1/cfg.samples_per_ui:15;
n = numel(cases);
X = zeros(n,numel(cfg.feature_offsets_ui));
pulse = nan(numel(ui),n);
gridCOM = zeros(size(grid,1),n);
featureSeconds = zeros(n,1);
searchSeconds = zeros(n,1);
for i = 1:n
    fprintf('[%d/%d] %s\n',i,n,cases(i).case_id);
    f = read_pulse(cases(i),cfg);
    X(i,:) = f.x;
    featureSeconds(i) = f.seconds;

    % Align each pulse on largest sample and scale that sample to 1
    ix = f.info.main_index + round(ui*cfg.samples_per_ui);
    inside = ix>=1 & ix<=numel(f.pulse);
    pulse(inside,i) = f.pulse(ix(inside))/f.info.signed_main_v;

    % Fill one column of the score table
    for k = 1:size(grid,1)
        result = score_channel(cases(i),grid(k,:));
        gridCOM(k,i) = result.com_db;
        searchSeconds(i) = searchSeconds(i) + result.seconds;
    end
end
labelSeconds = sum(searchSeconds);

% Test one family at a time so related lanes stay together
groups = string({cases.group_id});
testGroups = ["cisco_c2c","fci_cc","te_armor"];
validationGroups = ["fci_cc","te_armor","cisco_c2c"];
for f = 1:numel(testGroups)
    test = groups == testGroups(f);
    val = groups == validationGroups(f);
    folds(f) = struct('fold',f,'test_group',testGroups(f),'test',find(test), ...
        'validation',find(val),'training',find(~(test|val))); %#ok<AGROW>
end

% Save to a temporary name to prevent corruption
temp = [tempname(root) '.mat'];
save(temp,'cfg','parameter','cases','folds','X','grid','gridCOM','ui','pulse', ...
    'labelSeconds','featureSeconds','searchSeconds');
movefile(temp,fullfile(root,'channel_data.mat'),'f');
fprintf('Saved %d channel sweeps. Run run_analysis next.\n',n);
end

%Intel 1-7 - Seven chip to chip mezzanine cases from Intel
%The cases vary trace length, material, and impedance
%
%te_armor - TE Connectivity armor connector data: 
%MR means medium reach, C2C means chip-to-chip, and THRU is the signal’s through path.
%
%fci short/long -FCI’s Connector Concept  backplane link for 8 simulated diff pairs. Short means 15 cm. 
%The model includes a line card, switch card, backplane, and two connectors. 
%
%com370 -	The Channel Operating Margin MATLAB tool, version 3.70
%
%Cisco’s chip-to-chip models run from a host ASIC through board traces and a mezzanine connector to a retimer.

function prepare_packs(root,cases)
% IEEE contribution, its archive name on disk, and its public URL.
packs = {
    'intel_01' 'intel_case1.zip' 'https://www.ieee802.org/3/bs/public/channel/Intel/mellitz_3bs_02_0714.zip'
    'intel_02' 'intel_case2.zip' 'https://www.ieee802.org/3/bs/public/channel/Intel/mellitz_3bs_03_0714.zip'
    'intel_03' 'intel_case3.zip' 'https://www.ieee802.org/3/bs/public/channel/Intel/mellitz_3bs_04_0714.zip'
    'intel_04' 'intel_case4.zip' 'https://www.ieee802.org/3/bs/public/channel/Intel/mellitz_3bs_05_0714.zip'
    'intel_05' 'intel_case5.zip' 'https://www.ieee802.org/3/bs/public/channel/Intel/mellitz_3bs_06_0714.zip'
    'intel_06' 'intel_case6.zip' 'https://www.ieee802.org/3/bs/public/channel/Intel/mellitz_3bs_07_0714.zip'
    'intel_07' 'intel_case7.zip' 'https://www.ieee802.org/3/bs/public/channel/Intel/mellitz_3bs_08_0714.zip'
    'te_armor' 'te.zip' 'https://www.ieee802.org/3/bs/public/channel/TEC/shanbhag_01_0914.zip'
    'fci_short' 'fci_short.zip' 'https://www.ieee802.org/3/100GCU/public/ChannelData/FCI_11_0218/FCI_CC_Short_Link.zip'
    'fci_long' 'fci_long.zip' 'https://www.ieee802.org/3/100GCU/public/ChannelData/FCI_11_0218/FCI_CC_Long_Link.zip'
    'com370' 'COM3p70.zip' 'https://www.ieee802.org/3/ck/public/tools/tools/mellitz_3ck_adhoc_01_032322_COM3p70.zip'
    'cisco_c2c' 'cisco_c2c.zip' 'https://www.ieee802.org/3/ck/public/tools/c2c/lim_3ck_05_0719_c2c.zip'
};
for k = 1:size(packs,1)
    id = packs{k,1};
    % Unpack each IEEE contribution once
    unpacked = fullfile(root,'archives',id);
    if ~isfolder(unpacked)
        source = packs{k,3};
        zip = fullfile(root,'archives',packs{k,2});
        if isfile(zip), source = zip; end
        fprintf('Preparing %s\n',id);
        staging = tempname(root);
        unzip(source,staging);
        movefile(staging,unpacked); 
    end

    % COM goes in its own folder and for the channel packs, copy just the through paths since that is UUT.
    if strcmp(id,'com370')
        solver = 'com_ieee8023_93a_370.m';
        patch_com(fullfile(unpacked,solver),fullfile(root,'solver',solver));
    else
        selected = cases(strcmp({cases.pack},id));
        for i = 1:numel(selected)
            copyfile(fullfile(unpacked,selected(i).member),fullfile(root,'raw',selected(i).filename));
        end
    end
end
end

% normalize line endings so the text matches on Windows
function patch_com(original,dest)
fid = fopen(original,'rb');
bytes = fread(fid,Inf,'*uint8').';
fclose(fid);
source = native2unicode(bytes,'UTF-8');
source = strrep(source,sprintf('\r\n'),newline);

%fix for matlab
source = strrep(source, ...
    'function results=com_ieee8023_93a(varargin)', ...
    'function results=com_ieee8023_93a_370(varargin)');

%  COM call runs the equalizer and scores the link
source = strrep(source, ...
    'OP.TESTING=0;', ...
    ['OP.TESTING=0;' newline ...
     'OP.IP_FEATURES_ONLY=false;']);

% At the start of equalizer selection return the unequalized pulse for a feature call
% the scoring call leaves the flag false and follows the original path
source = strrep(source, ...
    '        %% Determine equalization settings', ...
    ['        if OP.IP_FEATURES_ONLY' newline ...
     '            observation.pulse = chdata(1).uneq_pulse_response;' newline ...
     '            results = struct(''intelpcie_feature'', observation);' newline ...
     '            return;' newline ...
     '        end' newline ...
     '' newline ...
     '        %% Determine equalization settings']);

% Return the cursor index with the score, this shows which tap is main one
source = strrep(source, ...
    '        output_args=Output_Arg_Fill(output_args,sigma_bn,Noise_Struct,COM_SNR_Struct,param,chdata,fom_result,OP);', ...
    ['        output_args=Output_Arg_Fill(output_args,sigma_bn,Noise_Struct,COM_SNR_Struct,param,chdata,fom_result,OP);' newline ...
     '        output_args.intelpcie_cursor_index=fom_result.cur;']);
fid = fopen(dest,'wb');
fwrite(fid,unicode2native(strrep(source,newline,sprintf('\r\n')),'UTF-8'),'uint8');
fclose(fid);
end

% case name, family used, archive ID, filename
function cases = channel_list()
rows = {
    'cisco_c2c_01' 'cisco_c2c' 'cisco_c2c' 'Channel1/Asic_Mezz_Retimer_L10_Thru.s4p'
    'cisco_c2c_02' 'cisco_c2c' 'cisco_c2c' 'Channel2/Asic_Mezz_Retimer_L23_Thru.s4p'
    'cisco_c2c_03' 'cisco_c2c' 'cisco_c2c' 'Channel3/Asic_Mezz_Deep_Retimer_L10_Thru.s4p'
    'cisco_c2c_04' 'cisco_c2c' 'cisco_c2c' 'Channel4/Asic_Mezz_Deep_Retimer_L23_Thru.s4p'
    'fci_long_01' 'fci_cc' 'fci_long' 'FCI_CC_Long_Link/FCI_CC_Long_Link_Pair_11_to_Pair_3/FCI_CC_Long_Link_Pair_11_to_Pair_3_Through.s4p'
    'fci_long_02' 'fci_cc' 'fci_long' 'FCI_CC_Long_Link/FCI_CC_Long_Link_Pair_12_to_Pair_4/FCI_CC_Long_Link_Pair_12_to_Pair_4_Through.s4p'
    'fci_long_03' 'fci_cc' 'fci_long' 'FCI_CC_Long_Link/FCI_CC_Long_Link_Pair_14_to_Pair_6/FCI_CC_Long_Link_Pair_14_to_Pair_6_Through.s4p'
    'fci_long_04' 'fci_cc' 'fci_long' 'FCI_CC_Long_Link/FCI_CC_Long_Link_Pair_15_to_Pair_7/FCI_CC_Long_Link_Pair_15_to_Pair_7_Through.s4p'
    'fci_long_05' 'fci_cc' 'fci_long' 'FCI_CC_Long_Link/FCI_CC_Long_Link_Pair_1_to_Pair_9/FCI_CC_Long_Link_Pair_1_to_Pair_9_Through.s4p'
    'fci_long_06' 'fci_cc' 'fci_long' 'FCI_CC_Long_Link/FCI_CC_Long_Link_Pair_2_to_Pair_10/FCI_CC_Long_Link_Pair_2_to_Pair_10_Through.s4p'
    'fci_long_07' 'fci_cc' 'fci_long' 'FCI_CC_Long_Link/FCI_CC_Long_Link_Pair_5_to_Pair_13/FCI_CC_Long_Link_Pair_5_to_Pair_13_Through.s4p'
    'fci_long_08' 'fci_cc' 'fci_long' 'FCI_CC_Long_Link/FCI_CC_Long_Link_Pair_8_to_Pair_16/FCI_CC_Long_Link_Pair_8_to_Pair_16_Through.s4p'
    'fci_short_01' 'fci_cc' 'fci_short' 'FCI_CC_Short_Link/FCI_CC_Short_Link_Pair_11_to_Pair_3/FCI_CC_Short_Link_Pair_11_to_Pair_3_Through.s4p'
    'fci_short_02' 'fci_cc' 'fci_short' 'FCI_CC_Short_Link/FCI_CC_Short_Link_Pair_12_to_Pair_4/FCI_CC_Short_Link_Pair_12_to_Pair_4_Through.s4p'
    'fci_short_03' 'fci_cc' 'fci_short' 'FCI_CC_Short_Link/FCI_CC_Short_Link_Pair_14_to_Pair_6/FCI_CC_Short_Link_Pair_14_to_Pair_6_Through.s4p'
    'fci_short_04' 'fci_cc' 'fci_short' 'FCI_CC_Short_Link/FCI_CC_Short_Link_Pair_15_to_Pair_7/FCI_CC_Short_Link_Pair_15_to_Pair_7_Through.s4p'
    'fci_short_05' 'fci_cc' 'fci_short' 'FCI_CC_Short_Link/FCI_CC_Short_Link_Pair_1_to_Pair_9/FCI_CC_Short_Link_Pair_1_to_Pair_9_Through.s4p'
    'fci_short_06' 'fci_cc' 'fci_short' 'FCI_CC_Short_Link/FCI_CC_Short_Link_Pair_2_to_Pair_10/FCI_CC_Short_Link_Pair_2_to_Pair_10_Through.s4p'
    'fci_short_07' 'fci_cc' 'fci_short' 'FCI_CC_Short_Link/FCI_CC_Short_Link_Pair_5_to_Pair_13/FCI_CC_Short_Link_Pair_5_to_Pair_13_Through.s4p'
    'fci_short_08' 'fci_cc' 'fci_short' 'FCI_CC_Short_Link/FCI_CC_Short_Link_Pair_8_to_Pair_16/FCI_CC_Short_Link_Pair_8_to_Pair_16_Through.s4p'
    'intel_01' 'intel_mezzanine' 'intel_01' 'Case_000001_thru.s4p'
    'intel_02' 'intel_mezzanine' 'intel_02' 'Case_000002_thru.s4p'
    'intel_03' 'intel_mezzanine' 'intel_03' 'Case_000003_thru.s4p'
    'intel_04' 'intel_mezzanine' 'intel_04' 'Case_000004_thru.s4p'
    'intel_05' 'intel_mezzanine' 'intel_05' 'Case_000005_thru.s4p'
    'intel_06' 'intel_mezzanine' 'intel_06' 'Case_000006_thru.s4p'
    'intel_07' 'intel_mezzanine' 'intel_07' 'Case_000007_thru.s4p'
    'te_armor' 'te_armor' 'te_armor' 'TEC_Armor_MR_C2C_Channel_THRU.s4p'
};

% COM expects TX+, TX-, RX+, RX- and ports are 1, 3, 2, 4.
for i = 1:size(rows,1)
    [~,stem,ext] = fileparts(rows{i,4});
    cases(i) = struct('case_id',rows{i,1},'group_id',rows{i,2},'pack',rows{i,3}, ...
        'member',rows{i,4},'filename',[stem ext], ...
        'port_order_txp_txn_rxp_rxn',[1 3 2 4]); %#ok<AGROW>
end
end

% project seed
function cfg = settings()
cfg.seed = 20261109;

%  COM resolves each symbol into 32 time samples for Wang pre and post cursor values
cfg.samples_per_ui = 32;
cfg.feature_offsets_ui = -3:10;

% Wang and Hu, Sec. 4.1: precursor and postcursor range on a 0.01 grid
% [0 1 0] sends all amplitude through the main tap
cfg.pre_range = [-0.15 0];
cfg.post_range = [-0.25 0];
cfg.tap_step = 0.01;
cfg.fixed_baseline = [0 1 0];

% db tolerances
cfg.tie_tolerance_db = 1e-9;
cfg.repeat_tolerance_db = 1e-6;

% layer info and learning rate from paper
cfg.architectures = [60 60; 16 16];
cfg.learning_rate = 0.005;
cfg.batch_size = 20;

% cap training at 400 epochs, stop after 40 without improvement with 100 warm
cfg.max_epochs = 400;
cfg.patience = 40;
cfg.inference_repetitions = 100;
end

% COM 3.70 takes a two-column parameter sheet
% The baud rate, TX search range and 10-tap DFE 
function parameter = com_parameters()
parameter = {
    % Symbol rate in GBd starting at .05gb and increases by that much
    'f_b' 26.5625
    'f_min' 0.05
    'Delta_f' 0.05

    % no parasitics or lengths
    'C_d' '[0 0]'
    'L_s' '[0 0]'
    'C_b' '[0 0]'
    'C_p' '[0 0]'
    'z_p select' 1
    'z_p (TX)' 0
    'z_p (NEXT)' 0
    'z_p (FEXT)' 0
    'z_p (RX)' 0

    % matched 50ohm single ended terminations
    'package_Z_c' 100
    'R_0' 50
    'R_d' '[50 50]'

    % Victim profile end amplitudes from the COM profile
    'A_v' 0.413
    'A_fe' 0.413
    'A_ne' 0.608
    'AC_CM_RMS' 0

    % Four PAM4 levels and 32 samples per symbol with bandwidth relative to baudrate
    'L' 4
    'M' 32
    'f_r' 0.75

    % floating point guard
    'c(0)' 0.599999999999
    'c(-1)' 0
    'c(1)' 0

    % Ten feedback taps with fixed positions. the b_max and b_min rows bound those feedback weights 
 
    'N_b'  10
    'N_v'  10   % 10 symbol window for COM's Vf calculation
    'N_bx' 10   % 10 symbol feedback span for the returnloss calculation
    'N_bg' 0    % No floating taps
    'N_f'  10   % Floating-tap search span UNUSED
    % The nearest symbol often leaves the strongest tail, so the first tap
    % can correct up to 70% of the main pulse so later taps get 20% each to compensate
    'b_max(1)' 0.7
    'b_max(2..N_b)' 0.2
    'b_min(1)' -0.7
    'b_min(2..N_b)' -0.2
    'N_tail_start' 0
    'B_float_RSS_MAX' 0

    'g_DC' -10   % Main equalizer stage attenuates low frequencies by 10 dB
    'f_z' 10.625 % Zero frequency parameter, set to 0.4 x the symbol rate
    'f_p1' 10.625   % First pole uses the same 0.4 x rate
    'f_p2' 26.5625  % Second pole limits the high-frequency response at 1 x rate
    'g_DC_HP' -2   % Second stage adds 2 dB of attenuation at the low end
    'f_HP_PZ' 0.33203125   % Low-frequency stage uses 1/80 of the symbol rate

    'DER_0' 1e-05   % one detector error per 100,000 symbol decisions
    'sigma_RJ' 0.01   % Random timing jitter, RMS, is 1% of a symbol period
    'A_DD' 0.02    % Bounded jitter shifts an edge early or late by 2% of a symbol period
    'eta_0' 2e-08   % Receiver input noise density in V^2/GHz
    'SNR_TX' 33      % Model transmitter noise and distortion using a 33 dB SNR
    'R_LM'  0.95    % Allow some mismatch in the four PAM4 levels. 1.0 is ideal
    'T_r' 0.018   % The transmitted edge takes 18 ps to rise from 20% to 80%
    'FORCE_TR' 1   % Apply that rise time using COM's Gaussian edge filter

    % Suppress GUI, reports and plots during the sweep. run_analysis file draws the figures.
    'DIAGNOSTICS' 0
    'DISPLAY_WINDOW' 0
    'CSV_REPORT' 0
    'RESULT_DIR' './vendor_output/'
    'SAVE_FIGURES' 0
    'SAVE_TD' 0
    'SAVE_CONFIG2MAT' 0
    'BREAD_CRUMBS' 0
    'TDR' 0
    'ERL' 0
    'ERL_ONLY' 0
    'EW' 0
    'RX_CALIBRATION' 0

    % Match the Touchstone ports to diff pairs
    'Port Order' '[1 3 2 4]'
    'RUNTAG' 'intelpcie'
    'COM Pass threshold' 0

    'Dynamic TXFFE'  1 % Read the TX tap positions defined
    'Local Search' 0 % Keep COM from skipping candidates far from its current best
    'Optimize_loop_speed_up' 0 % Keep the normal settings when scoring taps
    'Include PCB' 0 % Skip the extra PCB trace that COM can add
    'INC_PACKAGE' 1  % Include the transmitter and receiver package models
    'INCLUDE_CTLE' 1% Apply the receiver equalizer with the gains set above
    'INCLUDE_TX_RX_FILTER' 1 % Apply thefilter selected below

    'Butterworth' 1   % BW filter
    'Bessel_Thomson'  0   % Leave the second filter off so the two responses don't stack
    'Enforce Causality'  0   % Skip COM's optional correction for impulse response
    'ffe_pre_tap_len'  0   % No receiver FFE taps before the main sample
    'ffe_post_tap_len'  0   % No receiver FFE taps after it
};
end
