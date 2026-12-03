clc
clear
close all;

data = load("EVA_Thermal_Inputs.mat");
s = data.Nominal;                         % Or data.OffNominal

Q_W       = s.HEXHeatRemoval_W(:);        % Positive = heat removed from water
mdot_kg_s = s.CoolantWaterHEXInletMassFlow_kg_h(:) / 3600;
Tin_C     = s.LCGOutletTemperature_C(:);
Tout_C    = s.HEXToPCMTemperature_C(:);   % Downstream storage-node temperature
Tsat_C    = 5;                            % First-pass isothermal R134a model
cp_J_kgK  = 4180;                         % Same value as Metabolic_EVA_Sim.m
EVA_time  = data.Time_min;

% Positive temperature differences between the water and boiling refrigerant.
dT_in  = Tin_C  - Tsat_C;
dT_out = Tout_C - Tsat_C;
active = Q_W > 0 & mdot_kg_s > 0;
valid  = active & dT_in >= dT_out & dT_out > 0;

% The equal-end-temperature limit of LMTD is the common temperature difference.
LMTD_K = nan(size(Q_W));
equalEnds = valid & abs(dT_in - dT_out) < 1e-8;
LMTD_K(equalEnds) = dT_out(equalEnds);

i = valid & ~equalEnds;
LMTD_K(i) = (dT_in(i) - dT_out(i)) ./ log(dT_in(i) ./ dT_out(i));

UA_apparent_W_K = Q_W ./ LMTD_K;


UA_design = max(UA_apparent_W_K, [], 'omitnan');
Max_heat_load = max(Q_W);

fprintf('Max Conductance UA = %.2f W/K\n', UA_design);
fprintf('Max Heat Load = %.2f W\n', Max_heat_load);



% Large residuals identify samples to inspect before using them for sizing.
Q_from_nodes_W = mdot_kg_s .* cp_J_kgK .* (Tin_C - Tout_C);
residual_W = Q_from_nodes_W - Q_W;

% Plot UA_need

figure;
plot(EVA_time, UA_apparent_W_K, 'LineWidth', 1.2);
grid on;
xlabel('Time (min)');
ylabel('Apparent UA (W/K)');
yline(UA_design, '--c', sprintf('Max UA = %.2f W/K', UA_design), ...
    'LabelHorizontalAlignment', 'left', ...
    'LabelVerticalAlignment', 'top');
title('Heat Exchanger Apparent UA');

% Plot heat removed from the water by the HEX over the EVA
figure;
stairs(EVA_time, Q_W, 'LineWidth', 1.4);
grid on;
xlabel('EVA Time (min)');
ylabel('Heat Removed (W)');
title('Water–Refrigerant Heat Exchanger Load');

yline(Max_heat_load, '--k', sprintf('Peak = %.0f W', Max_heat_load), ...
    'LabelHorizontalAlignment', 'left', ...
    'LabelVerticalAlignment', 'top');

ylim([0, 1.1 * max(Max_heat_load, 1)]);

% Net thermal load from the EVA components. Air-warmer heat is already negative.
Q_net_EVA_W = s.HEXHeatRemoval_W(:) ...
            + s.CondenserCoolantHeat_W(:) ...
            + s.AirWarmerCoolantHeat_W(:);

figure;
stairs(EVA_time, Q_W, 'LineWidth', 1.3);
hold on;
stairs(EVA_time, Q_net_EVA_W, 'LineWidth', 1.3);
grid on;
xlabel('EVA Time (min)');
ylabel('Heat Rate (W)');
title('Water HEX Duty and Net EVA Heat Load');
legend('Water HEX duty', 'Net EVA load before compressor work', ...
       'Location', 'north');