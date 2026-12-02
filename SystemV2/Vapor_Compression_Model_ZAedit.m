%% Single-compressor R134a cycle
clc;
clear;
close all;

%% Cycle inputs
cfg.maxCompressorElectricalPower_W = 60;         % Electrical input to one active compressor [W]; excludes other equipment
cfg.radiatorLoads_W = 310:10:350;      % Example radiator heat rejection sweep [W]
cfg.coldSideMinTemp_C = 5;            % Minimum cold-side refrigerant temperature [deg C]
cfg.suctionSuperheat_K = 0;            % Refrigerant superheat at the compressor inlet
cfg.compressorEfficiency = 0.70;
cfg.motorEfficiency = 0.80;
cfg.valveInletEnthalpy_kJkg = NaN;     % Post-PCM h, one value or one per load; NaN uses saturated liquid
cfg.maxDischargeTemp_C = Inf;          % Compressor discharge temperature limit
cfg.maxDischargePressure_kPa = Inf;
cfg.maxPressureRatio = Inf;
cfg.minMassFlow_gps = 0;              % Single active compressor
cfg.maxMassFlow_gps = Inf;
cfg.compressorMapAllows = [];         % Optional @(Psu_kPa, Tsu_C, Pdis_kPa, Tdis_C, flow_gps) returning logical
cfg.dischargeStep_K = 0.1;

%% PLSS radiator and Martian environment
% Geometry and boundary conditions from thermal_comp_model.m. Five exterior
% faces reject heat. The face against the astronaut is excluded.
const.sigma = 5.670374419e-8;           % Stefan-Boltzmann constant [W/(m^2 K^4)]
rad_specs.H = 0.50;                    % Shell height [m]
rad_specs.W = 0.33;                    % Shell width [m]
rad_specs.D = 0.30;                    % Shell depth [m]
rad_specs.A_faces = [rad_specs.H * rad_specs.W; ...  % rear
                     rad_specs.H * rad_specs.D; ...  % right
                     rad_specs.H * rad_specs.D; ...  % left
                     rad_specs.W * rad_specs.D; ...  % top
                     rad_specs.W * rad_specs.D];     % bottom
rad_specs.Arad = sum(rad_specs.A_faces);             % Exposed area [m^2]
rad_specs.alpha_solar = 0.20;
rad_specs.epsilon_rad = 0.90;

% Flat terrain, unobstructed sky. Each face sees ground and sky in proportion
% to its orientation. Weighted areas are in m^2.
rad_specs.F_ground = [0.5; 0.5; 0.5; 0; 1];
rad_specs.F_sky = 1 - rad_specs.F_ground;
rad_specs.A_ground_weighted = sum(rad_specs.A_faces .* rad_specs.F_ground);
rad_specs.A_sky_weighted = sum(rad_specs.A_faces .* rad_specs.F_sky);

envir_const.alpha_IR = rad_specs.epsilon_rad;
envir_const.epsilon_ground = 0.95;
envir_const.rho_ground = 0.20;         % Ground solar reflectance
envir_const.T_ground = 235;            % Ground temperature [K]
envir_const.T_air = 210;               % Atmospheric temperature [K]
envir_const.T_sky = 170;               % Effective radiative sky temperature [K]
envir_const.h = 1;                     % External convection coefficient [W/(m^2 K)]
envir_const.q_solar_DNI = 175;         % Direct-normal solar irradiance [W/m^2]

% dischargeLimits calls this for each candidate cycle state. Pressure and
% flow are available to the callback for future tube-side models.
cfg.radiatorCapacity_W = @(Tin_C, Tout_C, P_kPa, flow_gps) ...
    marsRadiatorCapacity(Tin_C, Tout_C, const, rad_specs, envir_const);

%% Refrigerant properties and compressor states
validateattributes(cfg.compressorEfficiency, {'numeric'}, {'scalar','real','finite','>',0,'<=',1});
validateattributes(cfg.motorEfficiency, {'numeric'}, {'scalar','real','finite','>',0,'<=',1});
efficiency_compressor = cfg.compressorEfficiency;
efficiency_motor = cfg.motorEfficiency;
m_dot = 0.1:0.1:2; % g/s, for the reference plots

% Load refrigerant properties from the workbook beside this script.
propertyWorkbook = fullfile(fileparts(mfilename('fullpath')), "R134a_NIST_Properties.xlsx");
saturation = readcell(propertyWorkbook, "Sheet", "Saturation temperature", "Range", "A7");
vap = loadR134aSaturation(saturation, "vapor");
sat_liq = loadR134aSaturation(saturation, "liquid");
isobaric_table = loadR134aTable(propertyWorkbook);
isothermal_table = loadR134aTableTherm(propertyWorkbook);
% State 1: use the cold-side refrigerant minimum as the evaporating saturation
% temperature. Assume negligible pressure loss from evaporation to compressor suction.
validateattributes(cfg.coldSideMinTemp_C, {'numeric'}, {'scalar','real','finite'});
T_evap = cfg.coldSideMinTemp_C + 273.15;
if T_evap < vap.data(1,1) || T_evap >= vap.data(end,1)
    error("VaporCompression:coldSideTemperature", ...
        "Cold-side refrigerant temperature must be within the subcritical vapor saturation table.");
end
P_1 = lookupR134a(vap, "T", T_evap, "P");
T_1 = T_evap + cfg.suctionSuperheat_K;
h_sat = lookupR134a(vap, "T", T_evap, "h");
s_sat = lookupR134a(vap, "T", T_evap, "s");
[h_1, s_1] = suctionProperties(isothermal_table, P_1, T_evap, T_1, h_sat, s_sat);
if any(~isfinite([P_1 h_1 s_1]))
    error("VaporCompression:invalidSuction", "Suction state is outside the R134a property tables.");
end

% State 2: ACTUAL compressor-exit state at each discharge temperature T_2 (not isentropic).
% The compressor efficiency links the actual and isentropic enthalpy rise at the same P_2:
%   efficiency_compressor = (h_2_s - h_1)/(h_2_a - h_1)
% so P_2 is the pressure at which that holds, and s_2 is read off the tables at (P_2, h_2_a).
validateattributes(cfg.dischargeStep_K, {'numeric'}, {'scalar','real','finite','positive'});
if T_1 >= 450
    error("VaporCompression:suctionTemperature", "Suction temperature must be below the 450 K discharge sweep limit.");
end
T_2 = unique([T_1:cfg.dischargeStep_K:450, 450]); % K, actual discharge temperature sweep
[h_2_a, P_2, s_2] = actualStateR134a(isobaric_table, isothermal_table, T_2, s_1, h_1, T_1, P_1, efficiency_compressor);
% kJ/kg, kPa, kJ/kg-K   actual state 2 (s_2 > s_1)
h_2_s = h_1 + efficiency_compressor.*(h_2_a - h_1);% kJ/kg ideal enthalpy at the same P_2 (reference)
 
fprintf("R134a evaporation: %.2f °C at %.1f kPa absolute\n", T_evap - 273.15, P_1);
cycleResults = table();
if isnan(cfg.maxCompressorElectricalPower_W)
    fprintf("Set cfg.maxCompressorElectricalPower_W to run the single-compressor temperature search.\n");
else
    cycleResults = dischargeLimits(cfg, T_2, P_2, h_2_a, P_1, T_1, h_1, sat_liq, vap);
    disp(cycleResults);
end

Power_compressor_pressure = (m_dot(10).*(h_2_a - h_1))./efficiency_motor;% W m_dot set to 1 g/s
 
P_const = 700;                                   % kPa
ok = isfinite(P_2);                                % T_2 beyond the table's coverage gives NaN
h_2_a_const = NaN;
if nnz(ok) >= 2
    h_2_a_const = interp1(P_2(ok), h_2_a(ok), P_const);
end
Power_compressor_m_dot = (m_dot.*(h_2_a_const - h_1))./efficiency_motor;% W fixed pressure
 
%% RH cooling loop -> Heat Input
% Heat absorbed in the evaporator (the cooling the cycle delivers):
%   Q_in = m_dot * (h_1 - h_4),   h_4 = h_3  (isenthalpic expansion valve)
% State 3 = saturated liquid leaving the condenser at P_2.
% Units: [g/s] * [kJ/kg] = [W].
P_condensing = P_2;
P_condensing(P_2 > sat_liq.data(end,2)) = NaN;
T_three = lookupR134a(sat_liq, "P", P_condensing, "T");              % K, saturation temperature at each P_2
h_three = lookupR134aSatLiquid(sat_liq, T_three, "h");      % kJ/kg, one value per temperature
h_four  = h_three;                                          % valve: h_4 = h_3
 
% (1) Fixed mass flow, varying condenser pressure
Q_in_pressure = m_dot(10).*(h_1 - h_four);                % W at m_dot(10) = 1 g/s
 
% (2) Fixed pressure, varying mass flow (uses P_const from the section above)
T_const = lookupR134a(sat_liq, "P", P_const, "T");          % K
h_four_const = lookupR134aSatLiquid(sat_liq, T_const, "h");
Q_in_m_dot   = m_dot.*(h_1 - h_four_const);               % W

COP = Q_in_pressure./Power_compressor_pressure;
COP(Power_compressor_pressure <= 0) = NaN;
 
%% Reference plots
% These curves use saturated liquid at the valve inlet.
flow_kg_h = 3.6*m_dot;
flowWindow = referenceWindow(flow_kg_h, Power_compressor_m_dot, cfg.maxCompressorElectricalPower_W);
pressureWindow = referenceWindow(P_condensing, Power_compressor_pressure, cfg.maxCompressorElectricalPower_W);
figure("Name", "R134a reference sweeps", "Color", "w", "Position", [100 100 1050 680]);
reference = tiledlayout(2, 2, "TileSpacing", "compact", "Padding", "compact");
title(reference, "R134a cycle reference sweeps");
subtitle(reference, sprintf("Saturated liquid at valve inlet | Evaporation %.1f °C at %.0f kPa absolute", ...
    T_evap - 273.15, P_1));

ax = nexttile(reference);
plot(ax, flow_kg_h, Power_compressor_m_dot, "LineWidth", 2);
if isfinite(cfg.maxCompressorElectricalPower_W)
    yline(ax, cfg.maxCompressorElectricalPower_W, "--", "Power limit", "LineWidth", 1.25);
end
title(ax, sprintf("Fixed discharge pressure: %.0f kPa absolute", P_const));
xlabel(ax, "Refrigerant mass flow [kg/h]");
ylabel(ax, "Compressor electrical power [W]");
grid(ax, "on");
scaleVisibleData(ax, flow_kg_h, Power_compressor_m_dot, flowWindow, cfg.maxCompressorElectricalPower_W);

ax = nexttile(reference);
plot(ax, P_condensing, Power_compressor_pressure, "LineWidth", 2);
if isfinite(cfg.maxCompressorElectricalPower_W)
    yline(ax, cfg.maxCompressorElectricalPower_W, "--", "Power limit", "LineWidth", 1.25);
end
title(ax, sprintf("Fixed refrigerant flow: %.1f kg/h", flow_kg_h(10)));
xlabel(ax, "Discharge pressure [kPa absolute]");
ylabel(ax, "Compressor electrical power [W]");
grid(ax, "on");
scaleVisibleData(ax, P_condensing, Power_compressor_pressure, pressureWindow, cfg.maxCompressorElectricalPower_W);

ax = nexttile(reference);
plot(ax, flow_kg_h, Q_in_m_dot, "LineWidth", 2);
title(ax, sprintf("Fixed discharge pressure: %.0f kPa absolute", P_const));
xlabel(ax, "Refrigerant mass flow [kg/h]");
ylabel(ax, "Cooling delivered [W]");
grid(ax, "on");
scaleVisibleData(ax, flow_kg_h, Q_in_m_dot, flowWindow, NaN);

ax = nexttile(reference);
plot(ax, P_condensing, Q_in_pressure, "LineWidth", 2);
title(ax, sprintf("Fixed refrigerant flow: %.1f kg/h", flow_kg_h(10)));
xlabel(ax, "Discharge pressure [kPa absolute]");
ylabel(ax, "Cooling delivered [W]");
grid(ax, "on");
scaleVisibleData(ax, P_condensing, Q_in_pressure, pressureWindow, NaN);
set(findall(gcf, "Type", "axes"), "FontSize", 11, "Box", "on");

% Condenser heat rejection is evaluated inside dischargeLimits above.

%% Pressure Losses - Condenser
 
%% Pressure Losses - Evaporator
 
%% Pressure Losses - Pipe 
%% ========================= Local functions 
% (Local functions must stay at the END of a script file.)
 
function capacity_W = marsRadiatorCapacity(Tin_C, Tout_C, const, rad_specs, envir_const)
% Tin is the compressor discharge. Tout is saturated liquid at that pressure.
% Use their arithmetic mean as a uniform outer-shell temperature. This first
% estimate neglects the refrigerant-to-shell temperature drop and differences
% in surface area devoted to desuperheating and condensation.
    T_shell_K = 273.15 + (Tin_C + Tout_C) / 2;
    Q = radiator_output(T_shell_K, const, rad_specs, envir_const, struct());
    capacity_W = min(Q.cooling_available);  % Must carry the load at every Sun angle
end

function [Q, theta] = radiator_output(T_Rad, const, rad_specs, envir_const, Q)
% External shell energy balance for one uniform surface temperature [K].
% Each value in Q.cooling_available is net outward capacity [W] at one
% Sun angle. The angles span rear horizon, overhead, then front horizon.
    theta = 0:180;
    projectedArea = rad_specs.H * rad_specs.W .* max(0, cosd(theta)) ...
                  + rad_specs.W * rad_specs.D .* sind(theta);
    Q.solar = rad_specs.alpha_solar * envir_const.q_solar_DNI .* projectedArea;

    % Ground-reflected sunlight varies with the Sun's elevation.
    groundIrradiance = envir_const.q_solar_DNI .* sind(theta);
    Q.albedo = rad_specs.alpha_solar * envir_const.rho_ground ...
             * rad_specs.A_ground_weighted .* groundIrradiance;

    % Incoming thermal radiation from the ground and effective sky.
    Q.ground_IR_abs = envir_const.alpha_IR * envir_const.epsilon_ground ...
                    * const.sigma * envir_const.T_ground^4 * rad_specs.A_ground_weighted;
    Q.sky_IR_abs = envir_const.alpha_IR * const.sigma ...
                 * envir_const.T_sky^4 * rad_specs.A_sky_weighted;

    % Positive convection carries heat outward when the shell is warmer than the air.
    Q.conv = envir_const.h * rad_specs.Arad * (T_Rad - envir_const.T_air);
    Q.IR_emit = rad_specs.epsilon_rad * const.sigma * rad_specs.Arad * T_Rad^4;
    Q.cooling_available = Q.IR_emit + Q.conv - Q.solar - Q.albedo ...
                        - Q.ground_IR_abs - Q.sky_IR_abs;
    Q.cooling_available_nowind = Q.cooling_available - Q.conv;
end

function [h, s] = suctionProperties(isoT, P, T_sat, T, h_sat, s_sat)
    validateattributes(T, {'numeric'}, {'scalar','real','finite','>=',T_sat});
    h = h_sat;
    s = s_sat;
    if T > T_sat && isfinite(P)
        [temperatures, enthalpies, entropies] = isothermsAtP(isoT, P);
        aboveSat = temperatures > T_sat;
        temperatures = [T_sat; temperatures(aboveSat)];
        h = NaN;
        s = NaN;
        if numel(temperatures) > 1
            h = interp1(temperatures, [h_sat; enthalpies(aboveSat)], T, "linear");
            s = interp1(temperatures, [s_sat; entropies(aboveSat)], T, "linear");
        end
    end
end

function results = dischargeLimits(cfg, T, P, hDis, Psu, Tsu, hSu, satLiq, satVap)
% Search subcritical states at which one compressor delivers each radiator load.
    validateattributes(cfg.maxCompressorElectricalPower_W, {'numeric'}, {'scalar','real','finite','positive'});
    validateattributes(cfg.radiatorLoads_W, {'numeric'}, {'vector','real','finite','positive'});
    validateattributes(cfg.valveInletEnthalpy_kJkg, {'numeric'}, {'vector','real'});
    loads = cfg.radiatorLoads_W(:);
    valveH = cfg.valveInletEnthalpy_kJkg(:);
    if isscalar(valveH)
        valveH = repmat(valveH, size(loads));
    end
    if numel(valveH) ~= numel(loads) || any(isinf(valveH))
        error("VaporCompression:valveEnthalpy", "Use one finite h per load, one shared h, or NaN.");
    end

    % Stop strictly below the last matched saturation point (near-critical endpoint).
    modeled = isfinite(P) & isfinite(hDis) & hDis > hSu & P > Psu & P < satLiq.data(end,2);
    T = T(modeled) - 273.15;
    P = P(modeled);
    hDis = hDis(modeled);
    condT = lookupR134a(satLiq, "P", P, "T") - 273.15;
    condH = lookupR134a(satLiq, "P", P, "h");
    satVapH = lookupR134a(satVap, "P", P, "h");

    labels = ["Electrical power", "Discharge temperature", "Discharge pressure", ...
        "Pressure ratio", "Minimum mass flow", "Maximum mass flow", "Radiator capacity", ...
        "Compressor map", "Refrigerant state"];
    resultValues = NaN(numel(loads), 8);
    selectedCapacity_W = NaN(size(loads));
    limiting = strings(size(loads));
    radiatorChecked = repmat(~isempty(cfg.radiatorCapacity_W), size(loads));
    mapChecked = repmat(~isempty(cfg.compressorMapAllows), size(loads));
    figure("Name", "R134a operating limits", "Color", "w", "Position", [100 100 1050 720]);
    operating = tiledlayout(2, 2, "TileSpacing", "compact", "Padding", "compact");
    title(operating, "Single-compressor operating limits by radiator load");
    subtitle(operating, sprintf("%.0f W electrical limit | Suction %.1f °C at %.0f kPa absolute", ...
        cfg.maxCompressorElectricalPower_W, Tsu - 273.15, Psu));
    axesByMetric = gobjects(1,4);
    metricLabels = ["Compressor electrical power [W]", "Required refrigerant flow [kg/h]", ...
        "Condensing saturation temperature [°C]", "Cooling delivered [W]"];
    for metric = 1:numel(axesByMetric)
        ax = nexttile(operating);
        axesByMetric(metric) = ax;
        hold(ax, "on");
        grid(ax, "on");
        ax.Box = "on";
        ax.FontSize = 11;
        xlabel(ax, "Compressor discharge temperature [°C]");
        ylabel(ax, metricLabels(metric));
    end
    loadColors = lines(numel(loads));
    plotted = NaN(numel(T), 4, numel(loads));
    feasibleAtAnyLoad = false(numel(T),1);

    for i = 1:numel(loads)
        hValve = repmat(valveH(i), size(T));
        if isnan(valveH(i))
            hValve = condH;
        end
        coolingPerMass = hSu - hValve;
        % Radiator outlet is saturated liquid; the air warmer and PCM can subcool it.
        rejectionPerMass = hDis - condH;
        valid = rejectionPerMass > 0 & coolingPerMass > 0 & hValve <= condH & hDis >= satVapH;
        flow = NaN(size(T));
        flow(valid) = loads(i)./rejectionPerMass(valid);    % W / (kJ/kg) = g/s
        cooling = flow.*coolingPerMass;
        shaftPower = flow.*(hDis - hSu);
        power = shaftPower./cfg.motorEfficiency;
        rejection = repmat(loads(i), size(T));
        capacity = Inf(size(T));
        mapAllowed = true(size(T));
        if radiatorChecked(i)
            capacity(valid) = arrayfun(cfg.radiatorCapacity_W, T(valid), condT(valid), P(valid), flow(valid));
        end
        if mapChecked(i)
            mapAllowed(valid) = arrayfun(@(p,t,m) cfg.compressorMapAllows(Psu,Tsu-273.15,p,t,m), ...
                P(valid), T(valid), flow(valid));
        end

        passes = [power(:) <= cfg.maxCompressorElectricalPower_W, T(:) <= cfg.maxDischargeTemp_C, ...
            P(:) <= cfg.maxDischargePressure_kPa, P(:)/Psu <= cfg.maxPressureRatio, ...
            flow(:) >= cfg.minMassFlow_gps, flow(:) <= cfg.maxMassFlow_gps, ...
            rejection(:) <= capacity(:), mapAllowed(:) == 1, valid(:)];
        best = find(all(passes, 2), 1, "last");
        % Draw the full load requirement and overlay states that pass the configured limits.
        metrics = [power(:), 3.6*flow(:), condT(:), cooling(:)];
        metrics(~valid(:),:) = NaN;
        plotted(:,:,i) = metrics;
        feasibleAtAnyLoad = feasibleAtAnyLoad | all(passes,2);
        for metric = 1:numel(axesByMetric)
            ax = axesByMetric(metric);
            plot(ax, T, metrics(:,metric), "--", "LineWidth", 1.25, "Color", loadColors(i,:), ...
                "DisplayName", sprintf("%.4g W radiator", loads(i)));
            feasible = metrics(:,metric);
            feasible(~all(passes,2)) = NaN;
            plot(ax, T, feasible, "-", "LineWidth", 2.25, "Color", loadColors(i,:), ...
                "HandleVisibility", "off");
            if ~isempty(best)
                plot(ax, T(best), metrics(best,metric), "o", "MarkerSize", 7, ...
                    "MarkerFaceColor", loadColors(i,:), "MarkerEdgeColor", "k", "HandleVisibility", "off");
            end
        end
        if isempty(best)
            limiting(i) = "No feasible point in sweep";
        else
            resultValues(i,:) = [T(best), condT(best), P(best), 3.6*flow(best), ...
                power(best), shaftPower(best), cooling(best), cooling(best)/power(best)];
            if radiatorChecked(i)
                selectedCapacity_W(i) = capacity(best);
            end
            if best == numel(T)
                limiting(i) = "Subcritical/property sweep boundary";
            elseif ~valid(best+1)
                limiting(i) = "Refrigerant state";
            else
                limiting(i) = strjoin(labels(~passes(best+1,:)), ", ");
            end
        end
    end

    yline(axesByMetric(1), cfg.maxCompressorElectricalPower_W, ":", ...
        "Power limit", "LineWidth", 1.5, "HandleVisibility", "off");
    if any(feasibleAtAnyLoad)
        feasibleT = T(feasibleAtAnyLoad);
        padding = max(2, 0.12*(max(feasibleT)-min(feasibleT)));
        window = [max(min(T), min(feasibleT)-padding), min(max(T), max(feasibleT)+padding)];
    else
        % Show the power-budget neighborhood even when every load fails a limit.
        lowestPower = min(plotted(:,1,:), [], 3, "omitnan");
        window = referenceWindow(T, lowestPower, cfg.maxCompressorElectricalPower_W);
    end
    for metric = 1:numel(axesByMetric)
        budget = NaN;
        if metric == 1
            budget = cfg.maxCompressorElectricalPower_W;
        end
        values = reshape(plotted(:,metric,:), numel(T), numel(loads));
        scaleVisibleData(axesByMetric(metric), T, values, window, budget);
    end
    linkaxes(axesByMetric, "x");
    legend(axesByMetric(1), "Location", "best", "NumColumns", min(2,numel(loads)));
    title(axesByMetric(1), "Solid: passes limits | Circle: hottest point", "FontSize", 10);
    if all(isnan(resultValues(:,1)))
        title(axesByMetric(2), "No operating point meets the configured limits", "FontSize", 10);
    end

    results = array2table([loads, resultValues], 'VariableNames', ...
        {'RadiatorLoad_W','MaxDischarge_C','Condensing_C','HighSide_kPa', ...
         'MassFlow_kg_h','CompressorElectricalPower_W','CompressorShaftPower_W', ...
         'CoolingDelivered_W','COP'});
    % Diagnostics at the hottest passing state. A positive margin is spare
    % heat-rejection capacity at the least favorable modeled Sun angle.
    results.MeanRefrigerant_C = (results.MaxDischarge_C + results.Condensing_C) / 2;
    results.RadiatorCapacity_W = selectedCapacity_W;
    results.RadiatorMargin_W = selectedCapacity_W - loads;
    results.LimitingConstraint = limiting;
    results.RadiatorChecked = radiatorChecked;
    results.CompressorMapChecked = mapChecked;
end

function window = referenceWindow(x, power, budget)
% Keep the sweep through the power ceiling plus a short visible margin.
    x = x(:);
    power = power(:);
    valid = isfinite(x) & isfinite(power);
    window = [];
    if nnz(valid) < 2
        return
    end
    x = x(valid);
    power = power(valid);
    window = [min(x), max(x)];
    if ~isfinite(budget)
        return
    end
    under = x(power <= budget);
    margin = 0.12*diff(window);
    if isempty(under)
        [~, closest] = min(abs(power-budget));
        window = [max(window(1), x(closest)-margin), min(window(2), x(closest)+margin)];
    else
        window(2) = min(window(2), max(under)+margin);
    end
end

function scaleVisibleData(ax, x, values, window, referenceValue)
% Scale y to the data in the displayed x interval, including any limit line.
    if isempty(window) || diff(window) <= 0
        return
    end
    xlim(ax, window);
    x = x(:);
    if isvector(values) && numel(values) == numel(x)
        values = values(:);
    end
    visible = values(x >= window(1) & x <= window(2), :);
    visible = [visible(isfinite(visible)); referenceValue];
    visible = visible(isfinite(visible));
    if ~isempty(visible)
        bounds = [min(visible), max(visible)];
        padding = max(0.08*diff(bounds), max(0.1, 0.01*max(abs(bounds))));
        ylim(ax, bounds + [-padding, padding]);
    end
end

function tbl = loadR134aSaturation(cells, phase)
% Select one saturation branch and exclude mixed-phase rows.
    [data, cols] = r134aWorkbookRows(cells, phase);
    tbl.cols = [cols "sigma"];
    tbl.data = sortrows(data, 1);
    if ~issorted(tbl.data(:,1), "strictascend") || ~issorted(tbl.data(:,2), "strictascend")
        error("loadR134aSaturation:notMonotonic", "Saturation T and P must rise strictly.");
    end
end

function [data, cols] = r134aWorkbookRows(cells, acceptedPhases)
% Read the phase in the last column and retain NaN for optional blank properties.
    phase = lower(strtrim(string(cells(:,end))));
    rows = cells(ismember(phase, acceptedPhases), 1:end-1);
    numeric = cellfun(@(value) isnumeric(value) && isscalar(value), rows);
    data = NaN(size(rows));
    data(numeric) = cell2mat(rows(numeric));
    if isempty(data) || any(~isfinite(data(:,[1 2 6 7])), "all")
        error("r134aWorkbookRows:invalidData", "Selected rows must contain numeric T, P, h and s.");
    end
    data(:,2) = data(:,2) * 1e3;   % MPa -> kPa
    data(:,12) = data(:,12) * 1e6; % Pa-s -> microPa-s
    cols = ["T" "P" "rho" "v" "u" "h" "s" "cv" "cp" "w" "jt" "mu" "k"];
end
function keep = uniqueStateRows(data)
% Collapse duplicate coordinates only when their cycle properties agree.
    [~, keep, group] = unique(data(:,1:2), "rows", "stable");
    if any(data(:,6:7) ~= data(keep(group),6:7), "all")
        error("r134aWorkbookRows:duplicateState", "Repeated T and P have conflicting h or s.");
    end
end
function out = lookupR134a(tbl, inName, inVal, outName)
% Linear interpolation of any property against T or P along the saturation line.
%   out = lookupR134a(vap, "P", 304,        "h")   % h at 304 kPa
%   out = lookupR134a(vap, "T", 274.15,     "h")   % h at 274.15 K
%   out = lookupR134a(vap, "P", 300:10:700, "h")   % vectorized: one call, no loop
% Exact matches return the table value; values between rows are interpolated.
% Values outside the table range return NaN (no extrapolation) and warn.
    ix = find(tbl.cols == string(inName),  1);
    iy = find(tbl.cols == string(outName), 1);
    if isempty(ix) || isempty(iy)
        error("lookupR134a:badName", "Valid names: %s", strjoin(tbl.cols, ", "));
    end
 
    x = tbl.data(:, ix);
    y = tbl.data(:, iy);
    if ~issorted(x, "strictascend")
        error("lookupR134a:notMonotonic", ...
              "'%s' is not monotonic along the saturation line; look up by T or P.", inName);
    end
 
    out = interp1(x, y, inVal, "linear");       % binary search per query point
 
    bad = isnan(out) & ~isnan(inVal);
    if any(bad(:))
        warning("lookupR134a:outOfRange", ...
                "%d value(s) outside table range [%.4g, %.4g] for %s -> NaN.", ...
                nnz(bad), x(1), x(end), inName);
    end
end
 
function tbl = loadR134aTable(fileName)
% Include supercritical rows for the compressor discharge sweep.
    cells = readcell(fileName, "Sheet", "Isobaric", "Range", "A7");
    [data, tbl.cols] = r134aWorkbookRows(cells, ["vapor" "supercritical"]);

    data = data(uniqueStateRows(data), :); % repeated NIST phase-boundary states
    [Pk, ~, grp] = unique(round(data(:,2), 6));      % one group per isobar, ascending in P
    nP = numel(Pk);
    if nP < 2
        error("loadR134aIsobaricTable:fewIsobars", "Need at least two isobars to interpolate in P.");
    end
 
    tbl.P = Pk;                                      % kPa, ascending
    tbl.D = cell(nP, 1);                             % tbl.D{i}: vapor rows of isobar i, sorted by T
    for i = 1:nP
        Di = sortrows(data(grp == i, :), 1);
        if ~issorted(Di(:,1), "strictascend")
            error("loadR134aIsobaricTable:dupT", "Repeated temperatures in the %.0f kPa vapor rows.", Pk(i));
        end
        tbl.D{i} = Di;
    end
 
end
 
function tbl = loadR134aTableTherm(fileName)
% Include supercritical rows for the compressor discharge sweep.
    cells = readcell(fileName, "Sheet", "Isothermal", "Range", "A7");
    [data, tbl.cols] = r134aWorkbookRows(cells, ["vapor" "supercritical"]);

    data = data(uniqueStateRows(data), :); % repeated NIST phase-boundary states
    [Tk, ~, grp] = unique(round(data(:,1), 6));      % one group per isotherm, ascending in T
    nT = numel(Tk);
    if nT < 2
        error("loadR134aTableTherm:fewIsotherms", "Need at least two isotherms.");
    end
 
    tbl.T = Tk;                                      % K, ascending
    tbl.D = cell(nT, 1);                             % tbl.D{i}: vapor rows of isotherm i, sorted by P
    for i = 1:nT
        Di = sortrows(data(grp == i, :), 2);         % T is constant inside an isotherm, so sort by P (col 2)
        if ~issorted(Di(:,2), "strictascend")
            error("loadR134aTableTherm:dupP", "Repeated pressures in the %.0f K vapor rows.", Tk(i));
        end
        tbl.D{i} = Di;
    end
 
end
 
function [h_s, T_s] = isentropeR134a(tbl, P, s1, h1, T1, P1)
% Enthalpy and temperature of the isentropic state at pressure P [kPa], reached from
% state 1 (P1, T1, h1, entropy s1) by reversible adiabatic compression.
% On every table isobar above P1, the temperature where s = s1 is found by inverting the
% (monotonic) s(T) column; the isentrope is then interpolated in P (pchip), starting from
% state 1 itself, so the saturation boundary never produces NaNs.
% P must lie in [P1, highest isobar]; outside that range the result is NaN (with a warning).
    Pn = P1;  hn = h1;  Tn = T1;                     % node 1 = state 1 itself
    for i = 1:numel(tbl.P)
        if tbl.P(i) <= P1, continue, end             % isobars at or below P1 can't hold the isentrope
        Di  = tbl.D{i};
        s_i = Di(:,7);
        if ~issorted(s_i, "strictascend") || s1 < s_i(1) || s1 > s_i(end)
            error("isentropeR134a:outOfTable", ...
                  "Isentrope s = %.4f kJ/kg-K leaves the table at %.0f kPa.", s1, tbl.P(i));
        end
        Pn(end+1) = tbl.P(i);                              %#ok<AGROW>
        hn(end+1) = interp1(s_i, Di(:,6), s1, "linear");   %#ok<AGROW>
        Tn(end+1) = interp1(s_i, Di(:,1), s1, "linear");   %#ok<AGROW>
    end
    if numel(Pn) < 2
        error("isentropeR134a:noIsobar", "No table isobar above P1 = %.1f kPa.", P1);
    end
 
    h_s = interp1(Pn, hn, P, "pchip", NaN);          % NaN outside [P1, top isobar]
    T_s = interp1(Pn, Tn, P, "pchip", NaN);
 
    bad = isnan(h_s) & ~isnan(P);
    if any(bad(:))
        warning("isentropeR134a:pressureRange", ...
                "%d point(s) outside [%.1f, %.0f] kPa -> NaN.", nnz(bad), Pn(1), Pn(end));
    end
end
 
function [h_a, P_a, s_a] = actualStateR134a(isoP, isoT, T, s1, h1, T1, P1, eta)
% ACTUAL (non-isentropic) compressor-exit state at each discharge temperature T [K]:
%   h_a [kJ/kg], P_a [kPa], s_a [kJ/kg-K]   (s_a > s1 because of the efficiency loss)
%
% The isentropic efficiency ties the actual enthalpy rise to the isentropic one reached at the
% SAME discharge pressure:
%       eta = (h_2s - h1)/(h_2a - h1)    ->    h_2a(P) = h1 + (h_2s(P) - h1)/eta
% Nodes along the discharge locus (state 1 plus the pressures below):
%   - every isobar of isoP above P1: h_2s from s = s1, then h_2a, then T_2a and s_2 by
%     inverting that isobar's h column;
%   - every isotherm of isoT that crosses s = s1 above the last isobar: P and h_2s there, then
%     T_2a and s_2 by inverting h across the isotherms at that pressure.
% The locus is interpolated at the requested T (pchip in ln P). T above the hottest node
% returns NaN, with a warning.
    Pn = P1;  hn = h1;  Tn = T1;  sn = s1;           % node 1 = state 1 itself
 
    for i = 1:numel(isoP.P)
        if isoP.P(i) <= P1, continue, end
        Di  = isoP.D{i};                             % rows ascending in T
        h_i = Di(:,6);  s_i = Di(:,7);
        if s1 < s_i(1) || s1 > s_i(end), continue, end
        h2s = interp1(s_i, h_i, s1);
        h2a = h1 + (h2s - h1)/eta;
        if h2a > h_i(end), continue, end             % discharge hotter than the table
        Pn(end+1) = isoP.P(i);                       %#ok<AGROW>
        hn(end+1) = h2a;                             %#ok<AGROW>
        Tn(end+1) = interp1(h_i, Di(:,1), h2a);      %#ok<AGROW>
        sn(end+1) = interp1(h_i, s_i, h2a);          %#ok<AGROW>
    end
 
    for j = 1:numel(isoT.T)
        if isoT.T(j) <= T1, continue, end
        Dj  = isoT.D{j};                             % rows ascending in P; s falls as P rises
        s_j = Dj(:,7);
        if s1 > s_j(1) || s1 < s_j(end), continue, end   % isentrope does not cross this isotherm
        if ~issorted(s_j, "strictdescend")
            error("actualStateR134a:notMonotonic", ...
                  "s is not strictly falling with P on the %.0f K isotherm.", isoT.T(j));
        end
        Pk = interp1(flipud(s_j), flipud(Dj(:,2)), s1);
        if Pk <= max(Pn), continue, end              % keep P strictly increasing along the locus
        h2s = interp1(flipud(s_j), flipud(Dj(:,6)), s1);
        h2a = h1 + (h2s - h1)/eta;
        [Tc, hc, sc] = isothermsAtP(isoT, Pk);
        if numel(Tc) < 2 || h2a < hc(1) || h2a > hc(end), continue, end
        Pn(end+1) = Pk;                              %#ok<AGROW>
        hn(end+1) = h2a;                             %#ok<AGROW>
        Tn(end+1) = interp1(hc, Tc, h2a);            %#ok<AGROW>
        sn(end+1) = interp1(hc, sc, h2a);            %#ok<AGROW>
    end
 
    if numel(Pn) < 2 || ~issorted(Tn, "strictascend") || ~issorted(Pn, "strictascend")
        error("actualStateR134a:locus", "Discharge locus is not monotonic; check the tables.");
    end
 
    lnP = log(Pn);
    P_a = exp(interp1(Tn, lnP, T, "pchip", NaN));    % NaN outside [T1, Tn(end)]
    h_a = interp1(lnP, hn, log(P_a), "pchip", NaN);
    s_a = interp1(lnP, sn, log(P_a), "pchip", NaN);
 
    bad = isnan(P_a) & ~isnan(T);
    if any(bad(:))
        warning("actualStateR134a:temperatureRange", ...
                "%d point(s) outside [%.2f, %.1f] K -> NaN (tables reach T_2 = %.1f K at eta = %.2f).", ...
                nnz(bad), Tn(1), Tn(end), Tn(end), eta);
    end
end
 
function [Tc, hc, sc] = isothermsAtP(tbl, P)
% h and s at pressure P [kPa] on every isotherm whose vapor rows cover P (ascending in T).
    Tc = zeros(0,1);  hc = Tc;  sc = Tc;
    for j = 1:numel(tbl.T)
        Dj = tbl.D{j};
        if size(Dj,1) < 2 || P < Dj(1,2) || P > Dj(end,2), continue, end
        Tc(end+1,1) = tbl.T(j);                      %#ok<AGROW>
        hc(end+1,1) = interp1(Dj(:,2), Dj(:,6), P);  %#ok<AGROW>
        sc(end+1,1) = interp1(Dj(:,2), Dj(:,7), P);  %#ok<AGROW>
    end
end

function out = lookupR134aSatLiquid(tbl, T, outName)
% Saturated-liquid property at each temperature in T [K] (a scalar or a list), linearly
% interpolated in the table; exact table temperatures return the table value.
%   h_f = lookupR134aSatLiquid(sat_liq, 300:1:320,    "h")      % list of temperatures -> kJ/kg
%   P_f = lookupR134aSatLiquid(sat_liq, [295.5 301.2], "P")     % kPa
% Temperatures outside the table's range return NaN (no extrapolation), with a warning.
    iy = find(tbl.cols == string(outName), 1);
    if isempty(iy)
        error("lookupR134aSatLiquid:badName", "Valid names: %s", strjoin(tbl.cols, ", "));
    end
 
    out = interp1(tbl.data(:,1), tbl.data(:,iy), T, "linear");   % NaN outside the table
 
    bad = isnan(out) & ~isnan(T);
    if any(bad(:))
        warning("lookupR134aSatLiquid:temperatureRange", ...
                "%d temperature(s) outside the saturated-liquid table [%.2f, %.2f] K -> NaN.", ...
                nnz(bad), tbl.data(1,1), tbl.data(end,1));
    end
end