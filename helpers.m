% Fit on training channels, pick  architecture on validation channels,
%predict the held-out taps without labels
function [model,predictions] = helpers(X,Y,fold,cfg)
candidates = cell(size(cfg.architectures,1),1);

% Offset the seed by fold and network size so each fit is repeatable and starts independently
for a = 1:numel(candidates)
    candidates{a} = train_regressor(X(fold.training,:),Y(fold.training,:), ...
        X(fold.validation,:),Y(fold.validation,:),cfg.architectures(a,:), ...
        cfg,cfg.seed+100*fold.fold+a);
end

% Pick the network with the lowest tap error
[~,best] = min(cellfun(@(m) m.validation_mse,candidates));
model = candidates{best};
model.total_candidate_training_seconds = sum(cellfun(@(m) m.training_seconds,candidates));
predictions = cell(numel(fold.test),1);
for j = 1:numel(fold.test)
    predictions{j} = predict_setting(model,X(fold.test(j),:),cfg);
end
end

% The paper uses scaled conjugate gradient we use Adam algorithm to minimiz the same tap MSE
%Fit scaling on training channels, then reuse it for validation and prediction.
function model = train_regressor(trainX, trainY, valX, valY, hidden, cfg, seed)
timer = tic;
rng(seed,'twister');
scaler = fit_scaler(trainX);
tx = single(apply_scaler(trainX,scaler));
vx = dlarray(single(apply_scaler(valX,scaler).'),'CB');
vy = dlarray(single(valY.'),'CB');

% Each column of a CB array is one channel, two tanh layers feed three linear outputs:
% precursor, main and postcursor coefficients.
% normalize inputs
layers = [featureInputLayer(size(tx,2),'Normalization','none','Name','features')
    fullyConnectedLayer(hidden(1),'Name','hidden1')
    tanhLayer('Name','tanh1')
    fullyConnectedLayer(hidden(2),'Name','hidden2')
    tanhLayer('Name','tanh2')
    fullyConnectedLayer(3,'Name','taps')];
network = dlnetwork(layers);

% Adam algorithm carries the first and second gradient moments between batches
%epoch number followed by training and validation mean squared tap errors
average = []; averageSquare = []; iteration = 0; stale = 0;
bestLoss = Inf; bestEpoch = 0; history = zeros(cfg.max_epochs,3);
bestNetwork = network;
for epoch = 1:cfg.max_epochs

    % Shuffle training rows each epoch
    order = randperm(size(tx,1));
    for first = 1:cfg.batch_size:numel(order)
        indices = order(first:min(first+cfg.batch_size-1,numel(order)));
        x = dlarray(tx(indices,:).','CB');
        y = dlarray(single(trainY(indices,:).'),'CB');
        [~,gradients] = dlfeval(@loss_and_gradients,network,x,y);
        iteration = iteration+1;

        % 0.9 and 0.999 smooth the gradient and its square, 1e-8 for division stabilize
        [network,average,averageSquare] = adamupdate(network,gradients,average,averageSquare, ...
            iteration,cfg.learning_rate,0.9,0.999,1e-8);
    end
    predictedTrain = predict(network,dlarray(tx.','CB'));
    trainingLoss = double(extractdata(mean((predictedTrain-single(trainY.')).^2,'all')));
    validationLoss = double(extractdata(mean((predict(network,vx)-vy).^2,'all')));
    history(epoch,:) = [epoch trainingLoss validationLoss];

    % Keep the best validation network, below 1e-10 in tap as a tie.
    if validationLoss < bestLoss-1e-10
        bestLoss = validationLoss; bestNetwork = network; bestEpoch = epoch; stale = 0;
    else
        stale = stale+1;
    end
    if stale >= cfg.patience, break; end
end
model = struct('network',bestNetwork,'scaler',scaler,'hidden',hidden, ...
    'history',history(1:epoch,:), ...
    'selected_epoch',bestEpoch,'validation_mse',bestLoss,'training_seconds',toc(timer));
end

function [loss,gradients] = loss_and_gradients(network,x,y)
prediction = forward(network,x);
loss = mean((prediction-y).^2,'all');
gradients = dlgradient(loss,network.Learnables);
end

% Center and scale each pulse offset across training channels
function scaler = fit_scaler(trainingX)
scaler.mean = mean(trainingX, 1);
scaler.scale = std(trainingX, 0, 1);
scaler.scale(scaler.scale < 1e-12) = 1;
end

% Reuse stored training statistics 
function x = apply_scaler(raw, scaler)
x = (raw-scaler.mean)./scaler.scale;
end

% The first prediction supplies the taps, feature scaling and rounding the output with warmp
function prediction = predict_setting(model,x,cfg)
prediction.applied = one_prediction(model,x,cfg);
samples = zeros(cfg.inference_repetitions,1);
for k = 1:numel(samples)
    timer = tic;
    one_prediction(model,x,cfg);
    samples(k) = toc(timer);
end
prediction.warm_seconds = median(samples);
end

function applied = one_prediction(model,x,cfg)
scaled = dlarray(single(apply_scaler(x,model.scaler).'),'CB');
raw = double(extractdata(predict(model.network,scaled))).';
applied = project_taps(raw,cfg);
end

%Clamp and quantize side taps with exact half steps go toward zero
% then recompute the main tap from the two side taps
function applied = project_taps(raw, cfg)
side = raw(:,[1,3]);
lo = [cfg.pre_range(1), cfg.post_range(1)];
hi = [cfg.pre_range(2), cfg.post_range(2)];
side = min(max(side, lo), hi);
% floor(x + 0.5) rounds a halfway case toward zero.
%  epsilons protect a halfway case from binary roundoff.
side = floor(side/cfg.tap_step + .5 + 8*eps) * cfg.tap_step;
side = min(max(side, lo), hi);
applied = [side(:,1), 1-sum(abs(side),2), side(:,2)];
end
