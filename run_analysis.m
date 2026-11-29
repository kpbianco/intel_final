% load sweep from the IEEE channel packs
here = fileparts(mfilename('fullpath'));
dataFolder = fullfile(here,'data');
sweep = fullfile(dataFolder,'channel_data.mat');
d = load(sweep);

% same settings for each evaluation
score_channel = load_channels(dataFolder,d.parameter);

% Give each run directory so a second run can be compared vs the first
out = fullfile(here,'output',char(datetime('now','Format','yyyyMMdd_HHmmss_SSS')));
mkdir(out);
grid = d.grid;  % rows are [precursor, main, postcursor]
n = numel(d.cases);
names = string({d.cases.case_id}).';
groups = string({d.cases.group_id}).';

% Find reference taps for each channel
Y = zeros(n,3);
best = zeros(n,1);

% Use the highest COM as the supervised target
for i = 1:n
    margin = d.gridCOM(:,i);
    best(i) = find(margin >= max(margin)-d.cfg.tie_tolerance_db,1);
    Y(i,:) = grid(best(i),:);
end

% comparison passes the symbol through the main tap with no pre or post cursor
fixed = find(all(grid == d.cfg.fixed_baseline,2));

% train and score one held out family at a time
% helpers fits the two network sizes and selects one on the validation family.
repeatError = nan(n,3);
com = nan(n,3);   % fixed, grid best, learned
applied = nan(n,3);
warm = nan(n,1);
verification = nan(n,1);
models = cell(numel(d.folds),1);
for f = 1:numel(d.folds)
    fold = d.folds(f);
    [models{f},pred] = helpers(d.X,Y,fold,d.cfg);
    for j = 1:numel(fold.test)
        i = fold.test(j);
        applied(i,:) = pred{j}.applied;
        warm(i) = pred{j}.warm_seconds;

        % find the setting chosen by the network, 1e-10 for roundoff
        k = find(all(abs(grid-applied(i,:))<1e-10,2));
        settings = [fixed, best(i), k];
        verification(i) = 0;

        % Rerun COM at all three settings and compare each result with the saved sweep
        for method = 1:3
            setting = settings(method);
            check = score_channel(d.cases(i),grid(setting,:));
            com(i,method) = check.com_db;
            verification(i) = verification(i) + check.seconds;
            repeatError(i,method) = abs(check.com_db - d.gridCOM(setting,i));
        end
    end
end

% find how much margin was given up
test = find(isfinite(com(:,1)));

% gap measures the margin lost to the best setting, gaiin measures how much
% the prediction improves on the fixed transmitter, positive gain is better
gap = com(test,2)-com(test,3);
gain = com(test,3)-com(test,1);
results = table(names(test),groups(test),com(test,1),com(test,2),com(test,3),gap, ...
    'VariableNames',{'case_id','group_id','fixed_dB','grid_dB','learned_dB','gap_dB'});
writetable(results,fullfile(out,'results.csv'));

% RMS gap givesmore weight to large losses
%differences within 1e-9 dB count as ties.
fprintf('Median gap %.6f dB; worst %.6f dB; COM RMSE %.6f dB\n',median(gap),max(gap),sqrt(mean(gap.^2)));
fprintf('Better / tied / worse than fixed: %d / %d / %d\n',nnz(gain>1e-9),nnz(abs(gain)<=1e-9),nnz(gain< -1e-9));
disp(groupsummary(results,'group_id','mean','gap_dB'));

fprintf('Fresh COM scores matching generated grid: %d/%d\n',nnz(repeatError(test,:) <= d.cfg.repeat_tolerance_db),3*numel(test));

%plot
% compare all three transmitter choices on each held out channel
figure; bar(com(test,:)); xticks(1:numel(test)); xticklabels(strrep(names(test),'_',' ')); xtickangle(45);
ylabel('COM (dB)'); legend('Fixed','Grid best','Learned'); grid on
exportgraphics(gcf,fullfile(out,'paired_com.png'));

figure; tiledlayout(1,2);

% whole gap distribution
nexttile; histogram(gap); xlabel('Grid minus learned COM (dB)'); ylabel('Channels');
nexttile; [g,order] = sort(gap,'descend'); bar(g(1:8)); xticks(1:8);
xticklabels(strrep(names(test(order(1:8))),'_',' ')); xtickangle(45); ylabel('Largest gaps (dB)');
exportgraphics(gcf,fullfile(out,'margin_gaps.png'));


% one panel a family
figure; tiledlayout(1,numel(models));
for f = 1:numel(models)
    nexttile; m = models{f};
    semilogy(m.history(:,1),max(m.history(:,2:3),eps)); xline(m.selected_epoch,':');
    grid on; xlabel('Epoch'); ylabel('Tap MSE'); title(string(d.folds(f).test_group),'Interpreter','none');
    legend('Training','Validation','Selected epoch');
end
exportgraphics(gcf,fullfile(out,'training_loss.png'));


% the first full pulse in each family to show spread into neighboring symbol times
figure; hold on
[family,first] = unique(groups,'stable');
plot(d.ui,d.pulse(:,first)); legend(strrep(family,'_',' ')); xlabel('Symbol intervals from main cursor');
ylabel('Pulse / main amplitude'); xlim([d.ui(1) d.ui(end)]); grid on
exportgraphics(gcf,fullfile(out,'channel_pulses.png'));

% grid and feature times come from generate_data, rest come from this run
times = [d.featureSeconds(test),warm(test),verification(test),d.searchSeconds(test)];
training = sum(cellfun(@(m)m.total_candidate_training_seconds,models));
timingSource = 'Measured COM run';
figure; tiledlayout(1,2);
nexttile; bar([d.labelSeconds,training]); set(gca,'YScale','log','XTick',1:2,'XTickLabel',{'Grid labels','Training'}); ylabel('Total seconds');
nexttile; bar(median(times,1)); set(gca,'YScale','log','XTick',1:4,'XTickLabel',{'Features','Prediction','Three checks','Grid search'}); xtickangle(25); ylabel('Median seconds/channel');
sgtitle(timingSource); exportgraphics(gcf,fullfile(out,'cost_breakdown.png'));

% divide search time by feature plus warm prediction on each channel and take median
fprintf('%s: median search / (features + warm prediction) = %.1fx\n',timingSource,median(times(:,4)./(times(:,1)+times(:,2))));
fprintf('Tables and plots: %s\n',out);
