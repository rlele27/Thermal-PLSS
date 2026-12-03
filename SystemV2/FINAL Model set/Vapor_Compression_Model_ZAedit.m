%% Single-compressor R134a cycle
clc;
clear;

% Replace figures from previous runs without closing unrelated MATLAB figures.
ModelFigureNames = ["R134a cycle results","R134a reference sweeps","R134a operating limits", ...
    "Nominal EVA refrigerant simulation","OffNominal EVA refrigerant simulation"];
ExistingFigures = findall(groot,'Type','figure');
delete(ExistingFigures(arrayfun(@(Fig) ismember(string(Fig.Name),ModelFigureNames),ExistingFigures)));

%% Cycle inputs
% RIGID QX1901VDL(H), model-specific 12 V specification, pages 1-3.
cfg.compressorModel = "RIGID QX1901VDL(H)";
cfg.compressorBusVoltage_V = 12;
cfg.compressorRatedMaxCurrent_A = 8;
cfg.compressorAbsoluteMaxCurrent_A = 10;
cfg.maxUsableCompressorPower_W = 96; % User budget for one compressor and its drive [W].
compressorRatedPower_W = cfg.compressorBusVoltage_V*cfg.compressorRatedMaxCurrent_A;
validateattributes(cfg.maxUsableCompressorPower_W,{'numeric'},{'scalar','real','finite','positive'});
cfg.maxCompressorElectricalPower_W = min(cfg.maxUsableCompressorPower_W,compressorRatedPower_W);
cfg.compressorSpeedRange_rpm = [2000,6000];
cfg.compressorDisplacement_m3_rev = 1.9e-6;
cfg.compressorEvaporationRange_C = [-18,24];
cfg.compressorCondensingRange_C = [27,65];
cfg.compressorMaxSuctionTemperature_C = 35;
cfg.coldSideMinTemp_C = 6;            % Minimum cold-side refrigerant temperature [deg C]
% Straight-charged TEV assumptions from Vapor_Compression_Model_TsGraph.
cfg.tev = struct( ...
    'StaticSuperheat_K',3,'FlowReserve',1.5,'BulbTimeConstant_s',20, ...
    'MinimumDampingRatio',0.4,'EvaporatorGain_K_s',0.29,'DischargeCoefficient',0.70, ...
    'Stroke_m',0.30e-3,'SeatHalfAngle_deg',30, ...
    'Friction_N',0.50,'Deadband_K',0.25,'PortForceFraction',0.05,'SpringStrainMax',0.10);
OpeningSuperheat_K = 4*cfg.tev.MinimumDampingRatio^2*cfg.tev.EvaporatorGain_K_s*cfg.tev.BulbTimeConstant_s;
cfg.suctionSuperheat_K = cfg.tev.StaticSuperheat_K+OpeningSuperheat_K;
cfg.compressorEfficiency = 0.70;
cfg.combinedEfficiency = 0.50; % DC input to isentropic refrigerant work.
cfg.maxDischargeTemp_C = 120; % Use compressor temperature rating as a discharge screening ceiling.          % Compressor discharge temperature limit
cfg.maxDischargePressure_kPa = Inf;
cfg.maxPressureRatio = Inf;
cfg.minMassFlow_gps = 0;              % Single active compressor
cfg.maxMassFlow_gps = Inf;
cfg.dischargeStep_K = 0.1;
cfg.simulateEVA = true;
cfg.condenserRefrigerantApproach_K = 0.25; % Match the sizing model's nominal approach.
cfg.evaEvaporationStep_K = 0.5; % Round down to reuse cycle envelopes within this spacing.
cfg.compressorVolumetricEfficiency = 0.80; % Assumed until flow-versus-speed data are available.
cfg.airWarmerMinimumApproach_K = 1; % Assumed minimum refrigerant outlet approach above supply air.
cfg.evaHandoffFile = fullfile(fileparts(mfilename('fullpath')), ...
    '..','Metabolic Profile','EVA_Workflow','EVA_Thermal_Inputs.mat');

%% PLSS radiator and Martian environment
% Geometry and boundary conditions from thermal_comp_model.m. Five exterior
% faces reject heat. The face against the astronaut is excluded.
const.sigma = 5.670374419e-8;          % Stefan-Boltzmann constant [W/(m^2 K^4)]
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
efficiency_compressor = cfg.compressorEfficiency;

% Load refrigerant properties from the workbook beside this script.
propertyWorkbook = fullfile(fileparts(mfilename('fullpath')), "R134a_NIST_Properties.xlsx");
saturation = readcell(propertyWorkbook, "Sheet", "Saturation temperature", "Range", "A7");
vap = loadR134aSaturation(saturation, "vapor");
sat_liq = loadR134aSaturation(saturation, "liquid");
isobaric_table = loadR134aTable(propertyWorkbook);
isothermal_table = loadR134aTableTherm(propertyWorkbook);

% State 1: use the cold-side refrigerant minimum as the evaporating saturation
% temperature. Assume negligible pressure loss from evaporation to compressor suction.
validateattributes(cfg.coldSideMinTemp_C, {'numeric'}, {'scalar','real','finite', ...
    '>=',cfg.compressorEvaporationRange_C(1),'<=',cfg.compressorEvaporationRange_C(2)});
T_evap = cfg.coldSideMinTemp_C + 273.15;
if T_evap < vap.data(1,1) || T_evap >= vap.data(end,1)
    error("VaporCompression:coldSideTemperature", ...
        "Cold-side refrigerant temperature must be within the subcritical vapor saturation table.");
end
P_1 = lookupR134a(vap, "T", T_evap, "P");
T_1 = T_evap + cfg.suctionSuperheat_K;
assert(T_1-273.15 <= cfg.compressorMaxSuctionTemperature_C, ...
    'VaporCompression:SuctionLimit','Suction temperature exceeds the compressor rating.');
% Full displacement at saturated suction density gives an optimistic flow
% ceiling. Leakage and suction superheat can reduce the actual flow.
rhoSuctionSat_kg_m3 = lookupR134a(vap,"T",T_evap,"rho");
displacementFlowCeiling_gps = 1000*rhoSuctionSat_kg_m3 ...
    *cfg.compressorDisplacement_m3_rev*cfg.compressorSpeedRange_rpm(2)/60;

fprintf('%s | %.0f V DC | %.0f W effective electrical limit (%.0f W usable, %.0f W rated) | %.2f kg/h ideal flow ceiling\n', ...
    cfg.compressorModel,cfg.compressorBusVoltage_V,cfg.maxCompressorElectricalPower_W, ...
    cfg.maxUsableCompressorPower_W,compressorRatedPower_W, ...
    3.6*displacementFlowCeiling_gps);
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
validateattributes(cfg.compressorVolumetricEfficiency,{'numeric'},{'scalar','real','finite','>',0,'<=',1});
rhoSuction_kg_m3 = rhoSuctionSat_kg_m3*T_evap/T_1; % Ideal-gas superheat correction.
FlowPerRPM_gps = 1000*rhoSuction_kg_m3*cfg.compressorDisplacement_m3_rev ...
    *cfg.compressorVolumetricEfficiency/60;
% Find the design point before adding the valve constraint, then size the
% valve at that point using the same suction superheat as the cycle.
UnconstrainedValveEnvelope = evaRadiatorEnvelope( ...
    cfg,T_2,P_2,h_2_a,P_1,T_1,h_1,rhoSuction_kg_m3,sat_liq,vap);
assert(~isempty(UnconstrainedValveEnvelope.Radiator_W),'VaporCompression:TEVDesign', ...
    'No compressor-radiator operating point meets the configured limits before valve calibration.');
[~,TEVDesignIndex] = max(UnconstrainedValveEnvelope.Radiator_W);
cfg.tev = calibrateTEV(cfg,T_evap,P_1,UnconstrainedValveEnvelope,TEVDesignIndex,sat_liq,vap);
fprintf("TEV calibration point: %.2f W radiator, %.2f C condensing, %.2f kg/h refrigerant.\n", ...
    cfg.tev.DesignRadiatorLoad_W,cfg.tev.DesignCondensing_C,3600*cfg.tev.DesignFlow_kg_s);
fprintf("TEV design: %.2f K suction superheat, %.3f mm port diameter, %.4f mm^2 full-open area.\n", ...
    cfg.suctionSuperheat_K,1000*cfg.tev.PortDiameter_m,1e6*cfg.tev.FullOpenArea_m2);
% Reduced design-point check from TsGraph. This test is independent of the
% EVA envelopes, which do not track refrigerant inventory between intervals.
TEVLoadStep_K = 2;
InventoryGain_K_kg = cfg.tev.EvaporatorGain_K_s/cfg.tev.DesignFlow_kg_s;
[TEVTime_s,TEVState] = ode45(@(~,Y) [ ...
    (cfg.suctionSuperheat_K+TEVLoadStep_K-InventoryGain_K_kg*Y(2)-Y(1))/cfg.tev.BulbTimeConstant_s; ...
    (tevFlowCapacity(cfg,cfg.tev.DesignHighSide_kPa,P_1,T_evap+Y(1),sat_liq,vap)/1000-cfg.tev.DesignFlow_kg_s)], ...
    [0,600],[cfg.suctionSuperheat_K;0],odeset("RelTol",1e-8,"AbsTol",1e-10));
tevDesignTransient = table(TEVTime_s,TEVState(:,1),TEVState(:,2), ...
    'VariableNames',{'Time_s','BulbSuperheat_K','RelativeLiquidInventory_kg'});
tevDesignTransient.ValveFlowRatio = tevFlowCapacity(cfg,cfg.tev.DesignHighSide_kPa,P_1, ...
    T_evap+TEVState(:,1),sat_liq,vap)/(1000*cfg.tev.DesignFlow_kg_s);
Deviation_K = TEVState(:,1)-cfg.suctionSuperheat_K;
Peaks = find(Deviation_K(2:end-1)>Deviation_K(1:end-2) ...
    & Deviation_K(2:end-1)>=Deviation_K(3:end))+1;
cfg.tev.SimulatedDampingRatio = NaN;
if numel(Peaks)>=2 && Deviation_K(Peaks(2))>0
    LogDecay = log(Deviation_K(Peaks(1))/Deviation_K(Peaks(2)));
    cfg.tev.SimulatedDampingRatio = LogDecay/sqrt(4*pi^2+LogDecay^2);
end
fprintf("TEV full-open superheat %.2f K, diaphragm %.2f mm, spring %.2f N/mm, preload %.2f N.\n", ...
    cfg.tev.FullOpenSuperheat_K,1000*cfg.tev.DiaphragmDiameter_m, ...
    cfg.tev.SpringRate_N_m/1000,cfg.tev.Preload_N);
fprintf("TEV step test peak bulb deviation %.2f K, estimated damping ratio %.3f.\n", ...
    max(Deviation_K),cfg.tev.SimulatedDampingRatio);
ReferenceCfg = cfg;
ReferenceCfg.minMassFlow_gps = max(cfg.minMassFlow_gps,FlowPerRPM_gps*cfg.compressorSpeedRange_rpm(1));
ReferenceCfg.maxMassFlow_gps = min(cfg.maxMassFlow_gps,FlowPerRPM_gps*cfg.compressorSpeedRange_rpm(2));
Envelope = evaRadiatorEnvelope(cfg,T_2,P_2,h_2_a,P_1,T_1,h_1,rhoSuction_kg_m3,sat_liq,vap);
assert(any(Envelope.T==UnconstrainedValveEnvelope.T(TEVDesignIndex) ...
    & Envelope.P==cfg.tev.DesignHighSide_kPa),'VaporCompression:TEVDesign', ...
    'The calibrated valve must pass the compressor-radiator design point.');
cfg.radiatorMaximum_W = 0;
PlotWindow = figure("Name","R134a cycle results","NumberTitle","off", ...
    "Color","w","Position",[100 100 1150 760]);
PlotTabs = uitabgroup(PlotWindow,'Units','normalized','Position',[0,0,1,1]);
TEVTab = uitab(PlotTabs,'Title','TEV design');
TEVLayout = tiledlayout(TEVTab,2,1);
TEVFlowAxes = nexttile(TEVLayout);
Superheat_K = linspace(0,cfg.tev.FullOpenSuperheat_K+3,200);
ValveFlowRatio = tevFlowCapacity(cfg,cfg.tev.DesignHighSide_kPa,P_1, ...
    T_evap+Superheat_K,sat_liq,vap)/(1000*cfg.tev.DesignFlow_kg_s);
plot(TEVFlowAxes,Superheat_K,ValveFlowRatio,'LineWidth',1.5);
xline(TEVFlowAxes,cfg.tev.StaticSuperheat_K,':','Static');
xline(TEVFlowAxes,cfg.suctionSuperheat_K,'--','Design');
xline(TEVFlowAxes,cfg.tev.FullOpenSuperheat_K,':','Full open');
xlabel(TEVFlowAxes,'Bulb superheat (K)');
ylabel(TEVFlowAxes,'Valve flow / design flow');
grid(TEVFlowAxes,'on');
TEVTransientAxes = nexttile(TEVLayout);
yyaxis(TEVTransientAxes,'left');
plot(TEVTransientAxes,TEVTime_s,TEVState(:,1),'LineWidth',1.5);
ylabel(TEVTransientAxes,'Bulb superheat (K)');
yyaxis(TEVTransientAxes,'right');
plot(TEVTransientAxes,TEVTime_s,tevDesignTransient.ValveFlowRatio,'LineWidth',1.5);
ylabel(TEVTransientAxes,'Valve flow / design flow');
xlabel(TEVTransientAxes,'Time (s)');
grid(TEVTransientAxes,'on');
cycleResults = table();
if isempty(Envelope.Radiator_W)
    warning('VaporCompression:NoRadiatorMaximum', ...
        'No balanced compressor/radiator operating point meets the %.2f W electrical limit.', ...
        cfg.maxCompressorElectricalPower_W);
else
    [cfg.radiatorMaximum_W,MaximumIndex] = max(Envelope.Radiator_W);
    fprintf('Maximum balanced radiator load: %.2f W at %.2f W electrical and %.0f rpm.\n', ...
        cfg.radiatorMaximum_W,Envelope.Power_W(MaximumIndex),Envelope.RPM(MaximumIndex));
    ReferenceCfg.radiatorMaximum_W = cfg.radiatorMaximum_W;
    cycleResults = dischargeLimits(ReferenceCfg, T_2, P_2, h_2_a, P_1, T_1, h_1, sat_liq, vap, PlotTabs);
    disp(cycleResults);
end
evaOperatingResults = struct();
evaOperatingSummary = table();
if cfg.simulateEVA
    [evaOperatingResults,evaOperatingSummary] = simulateEVAOperatingPoints( ...
        cfg,Envelope,P_1,T_1,sat_liq,vap,isobaric_table,isothermal_table);
    evaGeneralSummary = evaOperatingSummary(:,{'Case','AverageElectricalPower_W','ElectricalEnergy_Wh'});
    evaHighSideSummary = evaOperatingSummary(:,{'Case','RadiatorMaximum_W','PeakRadiatorRejection_W', ...
        'PeakAirWarmerShortfall_W'});
    evaLowSideSummary = evaOperatingSummary(:,{'Case','PeakCoolingRequested_W','PeakCoolingDelivered_W', ...
        'PeakCoolingShortfall_W','CoolingShortfallDuration_min'});
    for CaseIndex = 1:height(evaOperatingSummary)
        R = evaOperatingResults.(evaOperatingSummary.Case(CaseIndex));
        OnTime_min = (R.EndTime_min-R.Time_min).*R.RuntimeFraction;
        evaHighSideSummary = addOperatingStatistics(evaHighSideSummary,R,CaseIndex,OnTime_min, ...
            ["DischargeTemperature_C","CondensingTemperature_C","DischargePressure_kPa"]);
        evaLowSideSummary = addOperatingStatistics(evaLowSideSummary,R,CaseIndex,OnTime_min, ...
            ["EvaporationTemperature_C","SuctionTemperature_C","SuctionPressure_kPa"]);
    end
    fprintf('\nEVA operating summary - General\n');
    disp(evaGeneralSummary);
    fprintf('\nEVA operating summary - High side\n');
    disp(evaHighSideSummary);
    fprintf('\nEVA operating summary - Low side\n');
    disp(evaLowSideSummary);
    plotEVAOperatingResults(evaOperatingResults,cfg.maxCompressorElectricalPower_W,PlotTabs);
end

m_dot = 0.1:0.1:2; % Reference sweep in g/s.
Power_compressor_pressure = (m_dot(10).*(h_2_a - h_1)).*cfg.compressorEfficiency./cfg.combinedEfficiency;% W m_dot set to 1 g/s
 
P_const = 700;                                   % kPa
ok = isfinite(P_2);                                % T_2 beyond the table's coverage gives NaN
h_2_a_const = NaN;
if nnz(ok) >= 2
    h_2_a_const = interp1(P_2(ok), h_2_a(ok), P_const);
end
Power_compressor_m_dot = (m_dot.*(h_2_a_const - h_1)).*cfg.compressorEfficiency./cfg.combinedEfficiency;% W fixed pressure
 
%% RH cooling loop -> Heat Input
% Heat absorbed in the evaporator (the cooling the cycle delivers):
%   Q_in = m_dot * (h_1 - h_4),   h_4 = h_3  (isenthalpic expansion valve)
% State 3 = saturated liquid leaving the condenser at P_2.
% Units: [g/s] * [kJ/kg] = [W].
P_condensing = P_2;
P_condensing(P_2 > sat_liq.data(end,2)) = NaN;
h_three = lookupR134a(sat_liq, "P", P_condensing, "h");      % kJ/kg, one value per temperature
h_four  = h_three;                                          % valve: h_4 = h_3
 
% (1) Fixed mass flow, varying condenser pressure
Q_in_pressure = m_dot(10).*(h_1 - h_four);                % W at m_dot(10) = 1 g/s
 
% (2) Fixed pressure, varying mass flow (uses P_const from the section above)
h_four_const = lookupR134a(sat_liq, "P", P_const, "h");
Q_in_m_dot   = m_dot.*(h_1 - h_four_const);               % W

COP = Q_in_pressure./Power_compressor_pressure;
COP(Power_compressor_pressure <= 0) = NaN;
 
%% Reference plots
% These curves use saturated liquid at the valve inlet.
flow_kg_h = 3.6*m_dot;
flowWindow = referenceWindow(flow_kg_h, Power_compressor_m_dot, cfg.maxCompressorElectricalPower_W);
pressureWindow = referenceWindow(P_condensing, Power_compressor_pressure, cfg.maxCompressorElectricalPower_W);
ReferenceTab = uitab(PlotTabs,"Title","Reference sweeps");
reference = tiledlayout(ReferenceTab, 2, 2, "TileSpacing", "compact", "Padding", "compact");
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
set(findall(ReferenceTab, "Type", "axes"), "FontSize", 11, "Box", "on");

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

function results = dischargeLimits(cfg, T, P, hDis, Psu, Tsu, hSu, satLiq, satVap, PlotTabs)
% Search subcritical states at which one compressor delivers each radiator load.
    validateattributes(cfg.maxCompressorElectricalPower_W, {'numeric'}, {'scalar','real','finite','positive'});
    validateattributes(cfg.radiatorMaximum_W, {'numeric'}, {'scalar','real','finite','positive'});
    loads = cfg.radiatorMaximum_W;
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
        "Refrigerant state", "Condensing temperature range", "Expansion valve flow"];
    resultValues = NaN(numel(loads), 8);
    selectedCapacity_W = NaN(size(loads));
    limiting = strings(size(loads));
    radiatorChecked = repmat(~isempty(cfg.radiatorCapacity_W), size(loads));
    OperatingTab = uitab(PlotTabs,"Title","Operating limits");
    operating = tiledlayout(OperatingTab, 2, 2, "TileSpacing", "compact", "Padding", "compact");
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
        % Saturated liquid leaves the radiator and throttles isenthalpically.
        coolingPerMass = hSu - condH;
        rejectionPerMass = hDis - condH;
        valid = rejectionPerMass > 0 & coolingPerMass > 0 & hDis >= satVapH;
        flow = NaN(size(T));
        flow(valid) = loads(i)./rejectionPerMass(valid);    % W / (kJ/kg) = g/s
        cooling = flow.*coolingPerMass;
        shaftPower = flow.*(hDis - hSu);
        power = shaftPower.*cfg.compressorEfficiency./cfg.combinedEfficiency;
        rejection = repmat(loads(i), size(T));
        capacity = Inf(size(T));
        if radiatorChecked(i)
            capacity(valid) = arrayfun(cfg.radiatorCapacity_W, T(valid), condT(valid), P(valid), flow(valid));
        end

        ValveCapacity_gps = tevFlowCapacity(cfg,P,Psu,Tsu,satLiq,satVap);
        passes = [power(:) <= cfg.maxCompressorElectricalPower_W, T(:) <= cfg.maxDischargeTemp_C, ...
            P(:) <= cfg.maxDischargePressure_kPa, P(:)/Psu <= cfg.maxPressureRatio, ...
            flow(:) >= cfg.minMassFlow_gps, flow(:) <= cfg.maxMassFlow_gps, ...
            rejection(:) <= capacity(:), valid(:), ...
            condT(:) >= cfg.compressorCondensingRange_C(1) & condT(:) <= cfg.compressorCondensingRange_C(2), ...
            flow(:) <= ValveCapacity_gps(:)+1e-8];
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
    results.CompressorCurrent_A = results.CompressorElectricalPower_W/cfg.compressorBusVoltage_V;
end

function Valve = calibrateTEV(cfg,Te_K,Pe_kPa,Envelope,Index,satLiq,satVap)
Valve = cfg.tev;
Pc_kPa = Envelope.P(Index);
Valve.DesignHighSide_kPa = Pc_kPa;
Valve.DesignRadiatorLoad_W = Envelope.Radiator_W(Index);
Valve.DesignCondensing_C = Envelope.Tc(Index);
Valve.DesignFlow_kg_s = Envelope.Flow_gps(Index)/1000;
Valve.OpeningPressure_Pa = 1000*(lookupR134a(satVap,"T",Te_K+Valve.StaticSuperheat_K,"P")-Pe_kPa);
DesignDrive_Pa = 1000*(lookupR134a(satVap,"T",Te_K+cfg.suctionSuperheat_K,"P")-Pe_kPa) ...
    -Valve.OpeningPressure_Pa;
assert(isfinite(DesignDrive_Pa) && DesignDrive_Pa>0,'VaporCompression:TEVDesign','TEV design opening must be positive.');
Valve.MaximumDrive_Pa = Valve.FlowReserve*DesignDrive_Pa;
Density_kg_m3 = lookupR134a(satLiq,"P",Pc_kPa,"rho");
Valve.Beta = Valve.DesignFlow_kg_s/(DesignDrive_Pa*sqrt(Density_kg_m3*1000*(Pc_kPa-Pe_kPa)));
Valve.FullOpenArea_m2 = Valve.FlowReserve*Valve.DesignFlow_kg_s ...
    /(Valve.DischargeCoefficient*sqrt(2*Density_kg_m3*1000*(Pc_kPa-Pe_kPa)));
Valve.PortDiameter_m = Valve.FullOpenArea_m2/(Valve.Stroke_m*pi*sind(Valve.SeatHalfAngle_deg));
Valve.DesignLowSide_kPa = Pe_kPa;
Valve.FullOpenSuperheat_K = lookupR134a(satVap,"P", ...
    Pe_kPa+(Valve.OpeningPressure_Pa+Valve.MaximumDrive_Pa)/1000,"T")-Te_K;
h_fg_J_kg = 1000*(lookupR134a(satVap,"T",Te_K,"h")-lookupR134a(satLiq,"T",Te_K,"h"));
v_fg_m3_kg = lookupR134a(satVap,"T",Te_K,"v")-lookupR134a(satLiq,"T",Te_K,"v");
Valve.SaturationSlope_Pa_K = h_fg_J_kg/(Te_K*v_fg_m3_kg);
PressureDrop_Pa = 1000*(Pc_kPa-Pe_kPa);
Compliance_m_Pa = Valve.Stroke_m/Valve.MaximumDrive_Pa;
Valve.ClosedSpringCompression_m = Compliance_m_Pa*Valve.OpeningPressure_Pa;
Valve.DiaphragmFrictionArea_m2 = Valve.Friction_N/(Valve.SaturationSlope_Pa_K*Valve.Deadband_K);
Valve.DiaphragmPortForceArea_m2 = PressureDrop_Pa*pi*Valve.PortDiameter_m^2 ...
    /(4*Valve.PortForceFraction*Valve.OpeningPressure_Pa);
Valve.DiaphragmArea_m2 = max(Valve.DiaphragmFrictionArea_m2,Valve.DiaphragmPortForceArea_m2);
Valve.DiaphragmDiameter_m = sqrt(4*Valve.DiaphragmArea_m2/pi);
Valve.SpringRate_N_m = Valve.DiaphragmArea_m2/Compliance_m_Pa;
Valve.Preload_N = Valve.OpeningPressure_Pa*Valve.DiaphragmArea_m2;
Valve.SpringFreeLength_m = (Valve.ClosedSpringCompression_m+Valve.Stroke_m)/Valve.SpringStrainMax;
OpeningSuperheat_K = cfg.suctionSuperheat_K-Valve.StaticSuperheat_K;
if OpeningSuperheat_K>5 || Valve.FullOpenSuperheat_K>10 ...
        || Valve.StaticSuperheat_K<3 || Valve.StaticSuperheat_K>4
    warning("VaporCompression:TEVSuperheat", ...
        "Outside TsGraph TEV guidance: static %.2f K, opening %.2f K, full-open %.2f K.", ...
        Valve.StaticSuperheat_K,OpeningSuperheat_K,Valve.FullOpenSuperheat_K);
end
end

function [Capacity_gps,Drive_Pa] = tevFlowCapacity(cfg,Pc_kPa,Pe_kPa,Bulb_K,satLiq,satVap)
% Eames et al. Eq. 4: closed, proportional lift, or full stem travel.
Pb_kPa = lookupR134a(satVap,"T",Bulb_K,"P");
Drive_Pa = min(cfg.tev.MaximumDrive_Pa,max(0,1000*(Pb_kPa-Pe_kPa)-cfg.tev.OpeningPressure_Pa));
Density_kg_m3 = lookupR134a(satLiq,"P",Pc_kPa,"rho");
Capacity_gps = 1000*cfg.tev.Beta*Drive_Pa.*sqrt(Density_kg_m3.*max(0,1000*(Pc_kPa-Pe_kPa)));
end

function Envelope = evaRadiatorEnvelope(cfg,T,P,hDis,Psu,Tsu,hSu,rhoSu,satLiq,satVap)
T = T(:)-273.15; P = P(:); hDis = hDis(:);
Valid = isfinite(T) & isfinite(P) & isfinite(hDis) & P>Psu ...
    & P>=satLiq.data(1,2) & P<satLiq.data(end,2) ...
    & T<=cfg.maxDischargeTemp_C & P<=cfg.maxDischargePressure_kPa ...
    & P/Psu<=cfg.maxPressureRatio;
T = T(Valid); P = P(Valid); hDis = hDis(Valid);
Tc = lookupR134a(satLiq,"P",P,"T")-273.15;
h3 = lookupR134a(satLiq,"P",P,"h");
hVap = lookupR134a(satVap,"P",P,"h");
Valid = Tc>=cfg.compressorCondensingRange_C(1) & Tc<=cfg.compressorCondensingRange_C(2) ...
    & hDis>=hVap & hDis>hSu & hSu>h3;
T = T(Valid); P = P(Valid); hDis = hDis(Valid); Tc = Tc(Valid); h3 = h3(Valid);
% The existing shell model is independent of refrigerant flow. At steady
% state, mass flow equals net shell capacity divided by radiator enthalpy drop.
Radiator_W = arrayfun(cfg.radiatorCapacity_W,T,Tc,P,zeros(size(P)));
Flow_gps = Radiator_W./(hDis-h3);
RPM = Flow_gps*60/(1000*rhoSu*cfg.compressorDisplacement_m3_rev*cfg.compressorVolumetricEfficiency);
Work_W = Flow_gps.*(hDis-hSu);
Power_W = Work_W*cfg.compressorEfficiency/cfg.combinedEfficiency;
BaseCooling_W = Flow_gps.*(hSu-h3);
ValveCapacity_gps = inf(size(Flow_gps));
if isfield(cfg.tev,'Beta')
    ValveCapacity_gps = tevFlowCapacity(cfg,P,Psu,Tsu,satLiq,satVap);
end
Checks = [Flow_gps>0,Flow_gps>=cfg.minMassFlow_gps & Flow_gps<=cfg.maxMassFlow_gps, ...
    RPM>=cfg.compressorSpeedRange_rpm(1) & RPM<=cfg.compressorSpeedRange_rpm(2), ...
    Power_W<=cfg.maxCompressorElectricalPower_W,Flow_gps<=ValveCapacity_gps+1e-8];
CheckNames = ["Positive radiator rejection","Mass flow","Compressor speed","Electrical power","Expansion valve flow"];
Valid = all(Checks,2);
Rejected = ~Valid & Flow_gps>0;
Envelope = struct('T',T(Valid),'P',P(Valid),'Tc',Tc(Valid),'hDis',hDis(Valid),'h3',h3(Valid), ...
    'RPM',RPM(Valid),'Flow_gps',Flow_gps(Valid),'Power_W',Power_W(Valid),'Work_W',Work_W(Valid), ...
    'Radiator_W',Radiator_W(Valid),'ValveCapacity_gps',ValveCapacity_gps(Valid),'BaseCooling_W',BaseCooling_W(Valid),'CheckNames',CheckNames);
Envelope.Rejected = struct('BaseCooling_W',BaseCooling_W(Rejected),'Flow_gps',Flow_gps(Rejected), ...
    'h3',h3(Rejected),'Checks',Checks(Rejected,:));
end

function [Cases,Summary] = simulateEVAOperatingPoints(cfg,BaseEnvelope,BasePsu,BaseTsu,satLiq,satVap,isoP,isoT)
% Quasi-steady radiator balance at each on-state. Within-step cycling
% matches smaller loads and keeps on-state speed and power within limits.
validateattributes(cfg.compressorVolumetricEfficiency,{'numeric'},{'scalar','real','finite','>',0,'<=',1});
validateattributes(cfg.airWarmerMinimumApproach_K,{'numeric'},{'scalar','real','finite','nonnegative'});
Handoff = load(cfg.evaHandoffFile);
assert(isfield(Handoff,'Time_min'),'VaporCompression:EVAClock','EVA handoff requires Time_min.');
Clock_min = Handoff.Time_min(:);
dt_min = diff(Clock_min);
assert(~isempty(dt_min) && all(isfinite(Clock_min)) && all(dt_min>0), ...
    'VaporCompression:EVAClock','EVA timestamps must be finite and strictly increasing.');
validateattributes(cfg.evaEvaporationStep_K,{'numeric'},{'scalar','real','finite','positive'});
validateattributes(cfg.condenserRefrigerantApproach_K,{'numeric'},{'scalar','real','finite','nonnegative'});
EnvelopeCache = containers.Map('KeyType','double','ValueType','any');
EnvelopeCache(0) = struct('Envelope',BaseEnvelope,'Psu',BasePsu,'Tsu',BaseTsu);

Cases = struct();
Summary = table();
Required = {'HEXHeatRemoval_W','CondenserCoolantHeat_W','AirWarmerCoolantHeat_W','SupplyAirTemperature_C'};
for CaseName = ["Nominal","OffNominal"]
    if ~isfield(Handoff,CaseName) || ~all(isfield(Handoff.(CaseName),Required))
        warning('VaporCompression:MissingEVADuty','No complete %s sizing duties in the EVA handoff. Run PLSS_Thermal_Sizing.',CaseName);
        continue
    end
    S = Handoff.(CaseName);
    for Field = string(Required)
        validateattributes(S.(Field),{'numeric'},{'vector','real','numel',numel(Clock_min)});
    end
    Water_W = S.HEXHeatRemoval_W(:);
    Humidity_W = S.CondenserCoolantHeat_W(:);
    if isfield(S,'CondenserCoolantRequested_W')
        validateattributes(S.CondenserCoolantRequested_W,{'numeric'}, ...
            {'vector','real','numel',numel(Clock_min)});
        Humidity_W = S.CondenserCoolantRequested_W(:);
    end
    Warm_W = -S.AirWarmerCoolantHeat_W(:);
    Air_C = S.SupplyAirTemperature_C(:);
    if any(~isfinite([Water_W;Humidity_W;Warm_W;Air_C]))
        warning('VaporCompression:InvalidEVADuty','Skipping %s because the EVA handoff contains unavailable sizing results.',CaseName);
        continue
    end
    assert(all(Water_W>=-1e-8 & Humidity_W>=-1e-8 & Warm_W>=-1e-8), ...
        'VaporCompression:EVADutySign','Check the sign of the water, humidity and air-warmer handoff duties.');
    Water_W=max(0,Water_W); Humidity_W=max(0,Humidity_W); Warm_W=max(0,Warm_W);
    ColdRequest_W = Water_W+Humidity_W;
    % The warmer is downstream of the radiator. Approximate the enthalpy
    % floor of subcooled liquid by saturated liquid at the approach temperature.
    WarmerFloor = lookupR134a(satLiq,"T",Air_C+cfg.airWarmerMinimumApproach_K+273.15,"h");
    assert(all(isfinite(WarmerFloor)),'VaporCompression:EVAWarmerState','Air-warmer temperatures leave the liquid property table.');

    n = numel(dt_min);
    Root_C = nan(n,1);
    EvaporationBin = zeros(n,1);
    TooWarmForRoot = false(n,1);
    if isfield(S,'CondenserRootTemperature_C')
        validateattributes(S.CondenserRootTemperature_C,{'numeric'},{'vector','real','numel',numel(Clock_min)});
        Root_C = reshape(S.CondenserRootTemperature_C(1:n),[],1);
        MaximumEvaporation_C = min(cfg.compressorEvaporationRange_C(2), ...
            cfg.compressorMaxSuctionTemperature_C-cfg.suctionSuperheat_K);
        Limit_C = min(Root_C-cfg.condenserRefrigerantApproach_K,MaximumEvaporation_C);
        Known = isfinite(Root_C);
        TooWarmForRoot = Known & Limit_C < cfg.coldSideMinTemp_C-1e-8;
        EvaporationBin(Known) = max(0,floor((Limit_C(Known)-cfg.coldSideMinTemp_C) ...
            /cfg.evaEvaporationStep_K+1e-9));
    else
        warning('VaporCompression:MissingCondenserRoot', ...
            'Using fixed evaporation for %s. Run PLSS_Thermal_Sizing to export fin-root temperatures.',CaseName);
    end
    ServiceableHumidity_W = Humidity_W(1:n);
    ServiceableHumidity_W(TooWarmForRoot) = 0;
    ServiceableCold_W = Water_W(1:n)+ServiceableHumidity_W;
    Evaporation_C = nan(n,1);
    RadiatorMaximum_W = zeros(n,1);
    State = nan(n,14);
    Avg = zeros(n,6);
    Status = repmat("No permitted radiator/compressor balance",n,1);
    LimitingConstraint = strings(n,1);
    for k = 1:n
        if ServiceableCold_W(k)==0 && Warm_W(k)==0
            Status(k) = "Off";
            continue
        end
        Bin = EvaporationBin(k);
        if ~isKey(EnvelopeCache,Bin)
            Temp_K = cfg.coldSideMinTemp_C+Bin*cfg.evaEvaporationStep_K+273.15;
            Psu_kPa = lookupR134a(satVap,"T",Temp_K,"P");
            Tsu_K = Temp_K+cfg.suctionSuperheat_K;
            hSat = lookupR134a(satVap,"T",Temp_K,"h");
            sSat = lookupR134a(satVap,"T",Temp_K,"s");
            [hSu,sSu] = suctionProperties(isoT,Psu_kPa,Temp_K,Tsu_K,hSat,sSat);
            rhoSu = lookupR134a(satVap,"T",Temp_K,"rho")*Temp_K/Tsu_K;
            Discharge_K = unique([Tsu_K:cfg.dischargeStep_K:450,450]);
            [hDis,P] = actualStateR134a(isoP,isoT,Discharge_K,sSu,hSu,Tsu_K,Psu_kPa,cfg.compressorEfficiency);
            EnvelopeCache(Bin) = struct('Envelope',evaRadiatorEnvelope( ...
                cfg,Discharge_K,P,hDis,Psu_kPa,Tsu_K,hSu,rhoSu,satLiq,satVap),'Psu',Psu_kPa,'Tsu',Tsu_K);
        end
        Entry = EnvelopeCache(Bin);
        if isempty(Entry.Envelope.Radiator_W) && Bin>0
            % Fixed evaporation still meets the root approach and may have an on-state.
            Entry = EnvelopeCache(0);
            Bin = 0;
        end
        Envelope = Entry.Envelope;
        Psu = Entry.Psu;
        Tsu = Entry.Tsu;
        Evaporation_C(k) = cfg.coldSideMinTemp_C+Bin*cfg.evaEvaporationStep_K;
        RadiatorMaximum_W(k) = max([0;Envelope.Radiator_W]);
        T = Envelope.T; P = Envelope.P; Tc = Envelope.Tc;
        hDis = Envelope.hDis; h3 = Envelope.h3;
        RPM = Envelope.RPM; Flow_gps = Envelope.Flow_gps;
        Power_W = Envelope.Power_W; Work_W = Envelope.Work_W;
        Radiator_W = Envelope.Radiator_W; BaseCooling_W = Envelope.BaseCooling_W;
        CheckNames = Envelope.CheckNames;
        RejectedBaseCooling_W = Envelope.Rejected.BaseCooling_W;
        RejectedFlow_gps = Envelope.Rejected.Flow_gps;
        RejectedRadiatorOutlet_kJkg = Envelope.Rejected.h3;
        RejectedChecks = Envelope.Rejected.Checks;
        if isempty(T)
            LimitingConstraint(k) = operatingShortfallLimit( ...
                RejectedBaseCooling_W,RejectedFlow_gps,RejectedRadiatorOutlet_kJkg, ...
                RejectedChecks,CheckNames,WarmerFloor(k),Humidity_W(k),Water_W(k),Warm_W(k),0,0,0);
            continue
        end
        WarmCapacity_W = Flow_gps.*max(0,h3-WarmerFloor(k));
        % Run long enough for reheat as well as cold duty, subject to the
        % available interval. A zero-capacity warmer does not drive runtime.
        WarmRuntime = zeros(size(WarmCapacity_W));
        CanWarm = WarmCapacity_W>0;
        WarmRuntime(CanWarm) = Warm_W(k)./WarmCapacity_W(CanWarm);
        ColdRuntime = max(ServiceableCold_W(k)./(BaseCooling_W+WarmCapacity_W), ...
            (ServiceableCold_W(k)-Warm_W(k))./BaseCooling_W);
        Runtime = min(1,max(ColdRuntime,WarmRuntime));
        WarmDelivered = min(Warm_W(k),Runtime.*WarmCapacity_W);
        ColdDelivered = Runtime.*BaseCooling_W+WarmDelivered;
        HumidityDelivered = min(ServiceableHumidity_W(k),ColdDelivered);
        WaterDelivered = min(Water_W(k),max(0,ColdDelivered-HumidityDelivered));
        % Compare actual service in priority order, then surplus and DC draw.
        Criteria = [Warm_W(k)-WarmDelivered,Humidity_W(k)-HumidityDelivered, ...
            Water_W(k)-WaterDelivered,max(0,ColdDelivered-ServiceableCold_W(k)),Runtime.*Power_W];
        Criteria(:,1:4) = round(Criteria(:,1:4),8);
        [~,Order] = sortrows(Criteria,[1,2,3,4,5]);
        j = Order(1);
        fraction = Runtime(j);
        if fraction == 0
            Status(k) = "Air warmer unavailable";
            LimitingConstraint(k) = "Air-warmer temperature approach";
            continue
        end
        hValve = h3(j)-WarmDelivered(j)/(fraction*Flow_gps(j));
        % The reheat branch subcools the liquid upstream. Throttling is
        % isenthalpic, so flash quality follows from the low-side enthalpies.
        hLiquid = lookupR134a(satLiq,"P",Psu,"h");
        hVapor = lookupR134a(satVap,"P",Psu,"h");
        FlashQuality = (hValve-hLiquid)/(hVapor-hLiquid);
        if FlashQuality<0 || FlashQuality>1
            FlashQuality = NaN; % Quality is defined only on and inside the saturation dome.
        end
        [~,BulbDrive_Pa] = tevFlowCapacity(cfg,P(j),Psu,Tsu,satLiq,satVap);
        RequiredDrive_Pa = BulbDrive_Pa*Flow_gps(j)/Envelope.ValveCapacity_gps(j);
        RequiredBulb_C = lookupR134a(satVap,"P",Psu+(cfg.tev.OpeningPressure_Pa+RequiredDrive_Pa)/1000,"T")-273.15;
        State(k,:) = [Psu,Tsu-273.15,P(j),T(j),Tc(j),hDis(j),h3(j),hValve, ...
            RPM(j),3.6*Flow_gps(j),Power_W(j),3.6*Envelope.ValveCapacity_gps(j), ...
            RequiredBulb_C,FlashQuality];
        Avg(k,:) = [fraction,fraction*Power_W(j),fraction*Radiator_W(j), ...
            ColdDelivered(j),WarmDelivered(j),fraction*Work_W(j)];
        Status(k) = "Load met";
        if any(Criteria(j,1:3)>0)
            Status(k) = "Capacity limited";
            LimitingConstraint(k) = operatingShortfallLimit( ...
                RejectedBaseCooling_W,RejectedFlow_gps,RejectedRadiatorOutlet_kJkg, ...
                RejectedChecks,CheckNames,WarmerFloor(k),Humidity_W(k),Water_W(k),Warm_W(k), ...
                HumidityDelivered(j),WaterDelivered(j),WarmDelivered(j));
        elseif ColdDelivered(j)>ServiceableCold_W(k)+1e-8
            Status(k) = "Cooling surplus";
        end
    end
    assert(all(abs(Avg(:,4)+Avg(:,6)-Avg(:,5)-Avg(:,3))<1e-7), ...
        'VaporCompression:EVAEnergyBalance','EVA refrigerant energy balance did not close.');
    RootShortfall = TooWarmForRoot & Humidity_W(1:n)>0;
    Status(RootShortfall) = "Capacity limited";
    LimitingConstraint(RootShortfall) = "Condenser root below minimum evaporation plus approach";
    WarmUnmet_W = max(0,Warm_W(1:n)-Avg(:,5));
    HumidityDelivered_W = min(ServiceableHumidity_W,Avg(:,4));
    WaterDelivered_W = min(Water_W(1:n),max(0,Avg(:,4)-HumidityDelivered_W));
    HumidityUnmet_W = Humidity_W(1:n)-HumidityDelivered_W;
    WaterUnmet_W = Water_W(1:n)-WaterDelivered_W;
    ColdUnmet_W = WaterUnmet_W+HumidityUnmet_W;
    assert(all(Avg(:,3)<=RadiatorMaximum_W+1e-7), ...
        'VaporCompression:EVARadiatorMaximum','EVA radiator rejection exceeded the operating-envelope maximum.');
    CoolingSurplus_W = max(0,Avg(:,4)-HumidityDelivered_W-WaterDelivered_W);
    Cases.(CaseName) = [table(Clock_min(1:n),Clock_min(2:end),Root_C,Evaporation_C,RadiatorMaximum_W, ...
        Water_W(1:n),Humidity_W(1:n),Warm_W(1:n),WaterDelivered_W,HumidityDelivered_W, ...
        WaterUnmet_W,HumidityUnmet_W,ColdUnmet_W,WarmUnmet_W,CoolingSurplus_W,Status,LimitingConstraint, ...
        'VariableNames',{'Time_min','EndTime_min','CondenserRootTemperature_C','EvaporationTemperature_C', ...
        'RadiatorMaximum_W','WaterHEXRequested_W','HumidityCoolingRequested_W','AirWarmerRequested_W','WaterHEXDelivered_W','HumidityCoolingDelivered_W', ...
        'WaterHEXUnmet_W','HumidityCoolingUnmet_W','CoolingUnmet_W','AirWarmerUnmet_W', ...
        'CoolingSurplus_W','Status','LimitingConstraint'}), ...
        array2table(State,'VariableNames',{'SuctionPressure_kPa','SuctionTemperature_C', ...
        'DischargePressure_kPa','DischargeTemperature_C','CondensingTemperature_C','DischargeEnthalpy_kJkg', ...
        'RadiatorOutletEnthalpy_kJkg','ExpansionInletEnthalpy_kJkg','OnSpeed_rpm','OnMassFlow_kg_h','OnElectricalPower_W','ValveCapacity_kg_h','RequiredValveBulbTemperature_C','ExpansionOutletQuality'}), ...
        array2table(Avg,'VariableNames',{'RuntimeFraction','ElectricalPower_W','RadiatorRejection_W', ...
        'CoolingDelivered_W','AirWarmerDelivered_W','WorkToRefrigerant_W'})];
    CaseSummary = table(CaseName,max(RadiatorMaximum_W),max(Avg(:,3)),max(ColdRequest_W(1:n)),max(HumidityDelivered_W+WaterDelivered_W),max(ColdUnmet_W), ...
        sum(dt_min(ColdUnmet_W>1e-8)),max(WarmUnmet_W),sum(Avg(:,2).*dt_min)/sum(dt_min),sum(Avg(:,2).*dt_min)/60, ...
        'VariableNames',{'Case','RadiatorMaximum_W','PeakRadiatorRejection_W','PeakCoolingRequested_W','PeakCoolingDelivered_W','PeakCoolingShortfall_W', ...
        'CoolingShortfallDuration_min','PeakAirWarmerShortfall_W','AverageElectricalPower_W','ElectricalEnergy_Wh'});
    Summary = [Summary;CaseSummary];
end
end

function Summary = addOperatingStatistics(Summary,Results,Row,OnTime_min,Variables)
% Report refrigerant states over compressor on-time.
for Variable = Variables
    Values = Results.(Variable);
    Active = OnTime_min>0 & isfinite(Values);
    if ~any(Active)
        Statistics = [NaN,NaN,NaN];
    else
        Weights = OnTime_min(Active);
        Values = Values(Active);
        Statistics = [sum(Weights.*Values)/sum(Weights),min(Values),max(Values)];
    end
    Names = ["Mean","Min","Max"]+Variable;
    for Index = 1:numel(Names)
        Name = Names(Index);
        if Row == 1
            Summary.(Name) = nan(height(Summary),1);
        end
        Summary.(Name)(Row) = Statistics(Index);
    end
end
end

function Limit = operatingShortfallLimit(Base_W,Flow_gps,h3,Checks,Names,hFloor,Humidity_W,Water_W,Warm_W,HumidityActual_W,WaterActual_W,WarmActual_W)
% Identify rejected states that would improve service in priority order.
WarmCapacity_W = min(Warm_W,Flow_gps.*max(0,h3-hFloor));
ColdCapacity_W = Base_W+WarmCapacity_W;
HumidityCapacity_W = min(Humidity_W,ColdCapacity_W);
WaterCapacity_W = min(Water_W,max(0,ColdCapacity_W-HumidityCapacity_W));
WarmGain = round(WarmCapacity_W-WarmActual_W,8);
HumidityGain = round(HumidityCapacity_W-HumidityActual_W,8);
WaterGain = round(WaterCapacity_W-WaterActual_W,8);
Better = WarmGain>0 | (WarmGain==0 & (HumidityGain>0 | (HumidityGain==0 & WaterGain>0)));
if any(Better)
    Rows = find(Better);
    [~,Order] = sortrows([sum(~Checks(Rows,:),2),-WarmGain(Rows),-HumidityGain(Rows),-WaterGain(Rows)]);
    Limit = strjoin(Names(~Checks(Rows(Order(1)),:)),", ");
else
    Limit = "Radiator/refrigerant envelope or air-warmer approach";
end
end

function plotEVAOperatingResults(Cases,PowerBudget_W,PlotTabs)
for Case = string(fieldnames(Cases)).'
    R = Cases.(Case);
    Time_h = [R.Time_min;R.EndTime_min(end)]/60;
    CaseTab = uitab(PlotTabs,'Title',char(Case+" EVA"));
    Layout = tiledlayout(CaseTab,3,2,'TileSpacing','compact','Padding','compact');
    title(Layout,Case+" EVA refrigerant simulation");
    Ax = gobjects(6,1);
    Ax(1) = nexttile(Layout);
    plotEVAIntervals(Ax(1),Time_h,[R.AirWarmerRequested_W,R.AirWarmerDelivered_W, ...
        R.HumidityCoolingRequested_W,R.HumidityCoolingDelivered_W], ...
        ["Warmer requested","Warmer delivered","Condenser requested","Condenser delivered"], ...
        "Air thermal duties","Heat rate (W)");
    Ax(2) = nexttile(Layout);
    plotEVAIntervals(Ax(2),Time_h,[R.WaterHEXRequested_W,R.WaterHEXDelivered_W,R.RadiatorRejection_W,R.RadiatorMaximum_W], ...
        ["Water HEX requested","Water HEX delivered","Radiator rejection","Radiator maximum"],"Water loop and radiator","Heat rate (W)");

    Ax(3) = nexttile(Layout);
    plotEVAIntervals(Ax(3),Time_h,[R.AirWarmerUnmet_W,R.HumidityCoolingUnmet_W,R.WaterHEXUnmet_W,R.CoolingSurplus_W], ...
        ["Air warmer unmet","Condenser unmet","Water HEX unmet","Unallocated cooling"],"Shortfalls and surplus","Heat rate (W)");
    Ax(4) = nexttile(Layout);
    plotEVAIntervals(Ax(4),Time_h,[R.ElectricalPower_W,R.OnElectricalPower_W], ...
        ["Interval average","Compressor on"],"Compressor electrical power","Power (W)");
    yline(Ax(4),PowerBudget_W,':','Power budget','HandleVisibility','off');
    Ax(5) = nexttile(Layout);
    plotEVAIntervals(Ax(5),Time_h,[R.EvaporationTemperature_C,R.CondenserRootTemperature_C,R.DischargeTemperature_C,R.CondensingTemperature_C], ...
        ["Evaporation","Humidity condenser root","Discharge","Condensing"],"Refrigerant temperatures","Temperature (°C)");
    Ax(6) = nexttile(Layout);
    plotEVAIntervals(Ax(6),Time_h,100*R.RuntimeFraction,"Compressor on-time","Compressor duty cycle","On-time (%)");
    ylim(Ax(6),[0,105]);
    linkaxes(Ax,'x');
end
end

function plotEVAIntervals(Ax,Time_h,Values,Labels,Heading,Unit)
stairs(Ax,Time_h,[Values;Values(end,:)],'LineWidth',1.4);
title(Ax,Heading);
xlabel(Ax,'EVA time (h)');
ylabel(Ax,Unit);
grid(Ax,'on');
legend(Ax,Labels,'Location','best');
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

