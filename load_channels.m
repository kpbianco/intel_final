% use the solver and raw files from generate_data.
% bind  locations once so the sweep for all cases is same
function [score_channel,read_pulse] = load_channels(root,parameter)
here = fileparts(mfilename('fullpath'));
addpath(here,fullfile(root,'solver'),'-begin');
score_channel = @(channel,taps) score(root,parameter,channel,taps);
read_pulse = @(channel,cfg) pulse_features(root,parameter,channel,cfg);
end

% COM trims zero end taps and cursor gives original tap positions
function value = score(root,parameter,channel,taps)
timer = tic;
raw = vendor_call(root,parameter,channel,taps,{});
used = raw.TXLE_taps(:).';
offset = (1:numel(used))-raw.intelpcie_cursor_index;
actual = [sum(used(offset==-1)),sum(used(offset==0)),sum(used(offset==1))];

% make sure taps meet rounding precision
assert(all(abs(used(abs(offset)>1))<1e-12) && max(abs(actual-taps))<1e-10, ...
    'COM applied different taps than requested.');
margin = double(raw.channel_operating_margin_dB);
value = struct('com_db',margin,'seconds',toc(timer));
end

% return before equalizer selection to measure the pulse used by the network
function value = pulse_features(root,parameter,channel,cfg)
timer = tic;
raw = vendor_call(root,parameter,channel,cfg.fixed_baseline,{'OP.IP_FEATURES_ONLY','1'});
pulse = raw.intelpcie_feature.pulse;
[x,info] = features_from_response(pulse,cfg);
value = struct('x',x,'info',info,'pulse',pulse,'seconds',toc(timer));
end

% COM writes relative to its current folder
function out = vendor_call(root,parameter,channel,taps,options)
work = tempname(root);
mkdir(work);

% restore matlab display
oldCwd = pwd;
oldInterpreter = get(groot,'defaultTextInterpreter');
oldWarnings = warning;
cleanup = onCleanup(@() restore(oldCwd,oldInterpreter,oldWarnings));
save(fullfile(work,'config.mat'),'parameter');
cd(work);

%Send side taps with 17 significant digits so their double values survive
%0s for no cross talk ends
args = {'config.mat',0,0,fullfile(root,'raw',channel.filename), ...
    'param.tx_ffe_cm1_values',mat2str(taps(1),17), ...
    'param.tx_ffe_cp1_values',mat2str(taps(3),17), ...
    'param.snpPortsOrder',mat2str(channel.port_order_txp_txn_rxp_rxn(:).')};

% block COM's verbose output
[~,out] = evalc('com_ieee8023_93a_370(args{:},options{:})');

clear cleanup 
rmdir(work,'s');
end

function restore(oldCwd,oldInterpreter,oldWarnings)
cd(oldCwd);
set(groot,'defaultTextInterpreter',oldInterpreter);
warning(oldWarnings);
end

function [x,info] = features_from_response(pulse,cfg)
pulse = double(pulse(:));

%largest sample as cursor
[~,main] = max(abs(pulse));
indices = main + cfg.feature_offsets_ui(:).' * cfg.samples_per_ui;

%divide by signed peak so polarity and aplitude dont dictate shape
inside = indices >= 1 & indices <= numel(pulse);
x = zeros(1,numel(indices));
x(inside) = pulse(indices(inside)) / pulse(main);
info = struct('main_index',main,'signed_main_v',pulse(main));
end
