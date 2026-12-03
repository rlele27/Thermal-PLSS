%% R134a vapor-compression cycle: compressor-discharge temperature sweep, T-s and P-v overlays
% Uses only the NIST R134a property workbook (R134a_NIST_Properties.xlsx, same folder).
% Every state property, heat and work term below is a column vector over the sweep of
% ACTUAL compressor-exit temperatures T_dis_C (one row per sweep point).
%   1 -> 2   ACTUAL adiabatic compression from saturated vapor at T_low. The isentropic
%            efficiency eta = (h_2s - h_1)/(h_2 - h_1) ties the actual state 2 to the
%            isentropic state 2s at the same pressure P_2; P_2 is the pressure for which
%            the actual exit temperature equals T_2 (actualStateR134a).
%   2 -> 2'  constant-P desuperheating to saturated vapor
%   2'-> 3   constant-P condensation to saturated liquid (T_3 = T_sat at P_2)
%   3 -> 4   isenthalpic throttling (h_4 = h_3) to P_sat(T_low)
%   4 -> 1   constant-P evaporation to saturated vapor at T_low
clc;
clear;
close all;

%% Inputs
T_low_C  = 5;                 % Evaporating (cold-side) saturation temperature [deg C]
T_dis_C  = (46:2:62).';       % ACTUAL temperatures right after the compressor, state 2 [deg C]
efficiency_compressor = 0.70; % Isentropic efficiency (value from the original model)
nCurve   = 80;                % Points per plotted curve

validateattributes(efficiency_compressor, {'numeric'}, {'scalar','real','finite','>',0,'<=',1});
validateattributes(T_dis_C, {'numeric'}, {'vector','real','finite'});
T_dis_C = T_dis_C(:);
nT = numel(T_dis_C);

%% Load refrigerant properties from the workbook beside this script
propertyWorkbook = fullfile(fileparts(mfilename('fullpath')), "R134a_NIST_Properties.xlsx");
saturation = readcell(propertyWorkbook, "Sheet", "Saturation temperature", "Range", "A7");
vap     = loadR134aSaturation(saturation, "vapor");     % saturated-vapor branch
sat_liq = loadR134aSaturation(saturation, "liquid");    % saturated-liquid branch
isobaric_table   = loadR134aTable(propertyWorkbook);
isothermal_table = loadR134aTableTherm(propertyWorkbook);

T_1 = T_low_C + 273.15;       % K
T_2 = T_dis_C + 273.15;       % K, actual compressor-exit temperatures (nT x 1)
if T_1 < vap.data(1,1) || T_1 >= vap.data(end,1) || any(T_2 <= T_1)
    error("VaporCompression:temperatureRange", ...
        "Need T_low inside the subcritical saturation table and every T_dis > T_low.");
end

%% State points (T [K], P [kPa], v [m3/kg], h [kJ/kg], s [kJ/kg-K])
% State 1: saturated vapor leaving the evaporator (same for every sweep point -> scalars)
P_1 = lookupR134a(vap, "T", T_1, "P");
v_1 = lookupR134a(vap, "T", T_1, "v");
h_1 = lookupR134a(vap, "T", T_1, "h");
s_1 = lookupR134a(vap, "T", T_1, "s");

% State 2: actual compressor exit at each T_2 (s_2 > s_1 because of the efficiency loss)
[h_2, P_2, s_2] = actualStateR134a(isobaric_table, isothermal_table, T_2, s_1, h_1, T_1, P_1, efficiency_compressor);
if any(~isfinite([h_2; P_2; s_2]))
    error("VaporCompression:dischargeTemperature", ...
        "At least one T_dis is outside the discharge locus reachable from state 1 in the tables.");
end
v_2 = superheatVolumeR134a(isothermal_table, vap, P_2, T_2);

% State 2s: isentropic exit at the same pressures (reference only)
[h_2s, T_2s, v_2s] = isentropeR134a(isobaric_table, P_2, s_1, h_1, T_1, P_1, v_1);
s_2s = s_1*ones(nT,1);
fprintf("Efficiency check: max |(h_2s - h_1)/(h_2 - h_1) - eta| = %.2e\n", ...
    max(abs((h_2s - h_1)./(h_2 - h_1) - efficiency_compressor)));

% Condensing (saturation) temperature at each P_2
T_3 = lookupR134a(vap, "P", P_2, "T");
if any(T_3 >= T_2)
    error("VaporCompression:subcooledDischarge", "Compressor exit is not superheated at every P_2.");
end

% State 2': saturated vapor at the discharge pressure (end of desuperheating)
v_2p = lookupR134a(vap, "P", P_2, "v");
h_2p = lookupR134a(vap, "P", P_2, "h");
s_2p = lookupR134a(vap, "P", P_2, "s");

% State 3: saturated liquid leaving the condenser
v_3 = lookupR134a(sat_liq, "P", P_2, "v");
h_3 = lookupR134a(sat_liq, "P", P_2, "h");
s_3 = lookupR134a(sat_liq, "P", P_2, "s");
P_3 = P_2;                                  % condenser is isobaric: P_3 = P_2 (no line pressure drop modelled)

% State 4: isenthalpic expansion to the evaporating pressure (two-phase)
h_f1 = lookupR134a(sat_liq, "T", T_1, "h");
s_f1 = lookupR134a(sat_liq, "T", T_1, "s");
v_f1 = lookupR134a(sat_liq, "T", T_1, "v");
h_4  = h_3;                                % nT x 1
x_4  = (h_4 - h_f1)./(h_1 - h_f1);
s_4  = s_f1 + x_4.*(s_1 - s_f1);
v_4  = v_f1 + x_4.*(v_1 - v_f1);
P_4  = P_1*ones(nT,1);
T_4  = T_1*ones(nT,1);

%% Cycle performance (per kg of refrigerant), one value per sweep point
q_evap = h_1 - h_4;          % kJ/kg  refrigeration effect
w_comp = h_2 - h_1;          % kJ/kg  ACTUAL compressor work
w_isen = h_2s - h_1;         % kJ/kg  isentropic work to the same P_2
q_cond = h_2 - h_3;          % kJ/kg  heat rejected
COP    = q_evap./w_comp;
COP_isentropic = q_evap./w_isen;

sweepTable = table(T_dis_C, P_2, T_3 - 273.15, h_2, s_2, v_2, h_3, h_4, x_4, ...
    q_evap, w_comp, q_cond, COP, COP_isentropic, ...
    'VariableNames', {'T2_C','P2_kPa','Tcond_C','h2_kJkg','s2_kJkgK','v2_m3kg', ...
    'h3_kJkg','h4_kJkg','x4','q_evap_kJkg','w_comp_kJkg','q_cond_kJkg','COP','COP_isentropic'});
disp(sweepTable);
fprintf("State 1: T = %.2f °C, P = %.2f kPa, v = %.5f m3/kg, h = %.2f kJ/kg, s = %.4f kJ/kg-K\n", ...
    T_1 - 273.15, P_1, v_1, h_1, s_1);
fprintf("Energy balance: max |q_cond - (q_evap + w_comp)| = %.2e kJ/kg\n", ...
    max(abs(q_cond - (q_evap + w_comp))));

%% Process curves, one column per sweep point
T_path = NaN(nCurve,nT);  P_path = T_path;  s_path = T_path;  v_path = T_path;   % 1 -> 2 actual
T_des  = T_path;          s_des  = T_path;                                       % 2 -> 2'
P_thr  = T_path;          T_thr  = T_path;  s_thr  = T_path;  v_thr = T_path;    % 3 -> 4
for k = 1:nT
    % 1 -> 2: actual compression, drawn through the locus of actual exit states
    % (each point has the same overall efficiency relative to the isentrope at its own pressure)
    T_path(:,k) = linspace(T_1, T_2(k), nCurve).';
    [~, P_path(:,k), s_path(:,k)] = actualStateR134a(isobaric_table, isothermal_table, ...
        T_path(:,k), s_1, h_1, T_1, P_1, efficiency_compressor);
    v_path(:,k) = superheatVolumeR134a(isothermal_table, vap, P_path(:,k), T_path(:,k));

    % 2 -> 2': desuperheating along the P_2 isobar (s(T) from the isothermal table)
    [Tc, ~, sc] = isothermsAtP(isothermal_table, P_2(k));
    aboveSat = Tc > T_3(k);
    T_des(:,k) = linspace(T_3(k), T_2(k), nCurve).';
    s_des(:,k) = interp1([T_3(k); Tc(aboveSat)], [s_2p(k); sc(aboveSat)], T_des(:,k), "pchip");

    % 3 -> 4: isenthalpic throttling, tracked through the two-phase region
    Pk = logspace(log10(P_2(k)), log10(P_1), nCurve).';
    P_thr(:,k) = Pk;
    T_thr(:,k) = lookupR134a(vap, "P", Pk, "T");
    h_fk = lookupR134a(sat_liq, "P", Pk, "h");
    h_gk = lookupR134a(vap,     "P", Pk, "h");
    xk   = max((h_3(k) - h_fk)./(h_gk - h_fk), 0);
    s_fk = lookupR134a(sat_liq, "P", Pk, "s");   s_gk = lookupR134a(vap, "P", Pk, "s");
    v_fk = lookupR134a(sat_liq, "P", Pk, "v");   v_gk = lookupR134a(vap, "P", Pk, "v");
    s_thr(:,k) = s_fk + xk.*(s_gk - s_fk);
    v_thr(:,k) = v_fk + xk.*(v_gk - v_fk);
end
fprintf("Consistency: max |s on the P_2 isobar at T_2 - s_2| = %.2e kJ/kg-K\n", max(abs(s_des(end,:).' - s_2)));

% 1 -> 2s: one isentropic reference curve up to the highest discharge pressure
P_ref = logspace(log10(P_1), log10(max(P_2)), nCurve).';
[~, T_ref, v_ref] = isentropeR134a(isobaric_table, P_ref, s_1, h_1, T_1, P_1, v_1);

%% Plots: overlays of every sweep point, coloured by discharge temperature
cmap   = parula(256);
span   = max(max(T_dis_C) - min(T_dis_C), eps);
colors = cmap(round(1 + 255*(T_dis_C - min(T_dis_C))/span), :);
climits = [min(T_dis_C) max(T_dis_C)];
if diff(climits) == 0, climits(2) = climits(1) + 1; end
refColor = [0.45 0.45 0.45];

fig = figure("Name", "R134a cycle sweep", "Color", "w", "Position", [100 100 1300 540]);
tl = tiledlayout(fig, 1, 2, "TileSpacing", "compact", "Padding", "compact");
title(tl, sprintf("R134a cycle sweep: compressor discharge %.0f-%.0f °C, \\eta_s = %.2f, %.0f °C evaporation", ...
    min(T_dis_C), max(T_dis_C), efficiency_compressor, T_low_C));

% ---- T-s diagram ----
ax1 = nexttile(tl);
hold(ax1, "on");
plot(ax1, sat_liq.data(:,7), sat_liq.data(:,1) - 273.15, "k-", "LineWidth", 1.5, "DisplayName", "Saturation dome");
plot(ax1, vap.data(:,7),     vap.data(:,1)     - 273.15, "k-", "LineWidth", 1.5, "HandleVisibility", "off");
plot(ax1, s_1*ones(size(T_ref)), T_ref - 273.15, "--", "Color", refColor, "LineWidth", 1.3, ...
    "DisplayName", "1-2s isentropic (reference)");
for k = 1:nT
    c = colors(k,:);
    plot(ax1, s_path(:,k), T_path(:,k) - 273.15, "-", "Color", c, "LineWidth", 1.8, "HandleVisibility", "off");
    plot(ax1, s_des(:,k),  T_des(:,k)  - 273.15, "-", "Color", c, "LineWidth", 1.8, "HandleVisibility", "off");
    plot(ax1, [s_2p(k) s_3(k)], [T_3(k) T_3(k)] - 273.15, "-", "Color", c, "LineWidth", 1.8, "HandleVisibility", "off");
    plot(ax1, s_thr(:,k),  T_thr(:,k)  - 273.15, "--", "Color", c, "LineWidth", 1.1, "HandleVisibility", "off");
    plot(ax1, [s_4(k) s_1], [T_low_C T_low_C], "-", "Color", c, "LineWidth", 1.8, "HandleVisibility", "off");
end
scatter(ax1, s_2, T_2 - 273.15, 45, colors, "filled", "MarkerEdgeColor", "k", "HandleVisibility", "off");
scatter(ax1, s_3, T_3 - 273.15, 45, colors, "filled", "MarkerEdgeColor", "k", "HandleVisibility", "off");
scatter(ax1, s_4, T_4 - 273.15, 45, colors, "filled", "MarkerEdgeColor", "k", "HandleVisibility", "off");
plot(ax1, s_1, T_low_C, "o", "MarkerSize", 8, "MarkerFaceColor", "w", "MarkerEdgeColor", "k", "HandleVisibility", "off");
text(ax1, s_1 + 0.012,    T_low_C - 3,                       "1", "FontSize", 12, "FontWeight", "bold");
text(ax1, s_2(end) + 0.012, T_2(end) - 273.15 + 2,           "2", "FontSize", 12, "FontWeight", "bold");
text(ax1, s_3(end) - 0.035, T_3(end) - 273.15 + 2,           "3", "FontSize", 12, "FontWeight", "bold");
text(ax1, s_4(end) - 0.035, T_low_C - 5,                     "4", "FontSize", 12, "FontWeight", "bold");
yl = [T_low_C - 15, max(T_dis_C) + 25];
inWin = vap.data(:,1) - 273.15 >= yl(1) & vap.data(:,1) - 273.15 <= yl(2);
xlim(ax1, [min(sat_liq.data(inWin,7)) - 0.03, max([vap.data(inWin,7); s_2]) + 0.03]);
ylim(ax1, yl);
xlabel(ax1, "Entropy s [kJ/(kg·K)]");
ylabel(ax1, "Temperature T [°C]");
title(ax1, "T-s diagram");
legend(ax1, "Location", "northwest");
grid(ax1, "on");

% ---- P-v diagram ----
ax2 = nexttile(tl);
hold(ax2, "on");
plot(ax2, sat_liq.data(:,4), sat_liq.data(:,2), "k-", "LineWidth", 1.5, "DisplayName", "Saturation dome");
plot(ax2, vap.data(:,4),     vap.data(:,2),     "k-", "LineWidth", 1.5, "HandleVisibility", "off");
plot(ax2, v_ref, P_ref, "--", "Color", refColor, "LineWidth", 1.3, "DisplayName", "1-2s isentropic (reference)");
for k = 1:nT
    c = colors(k,:);
    plot(ax2, v_path(:,k), P_path(:,k), "-", "Color", c, "LineWidth", 1.8, "HandleVisibility", "off");
    plot(ax2, [v_2(k) v_2p(k) v_3(k)], [P_2(k) P_2(k) P_2(k)], "-", "Color", c, "LineWidth", 1.8, "HandleVisibility", "off");
    plot(ax2, v_thr(:,k), P_thr(:,k), "--", "Color", c, "LineWidth", 1.1, "HandleVisibility", "off");
    plot(ax2, [v_4(k) v_1], [P_1 P_1], "-", "Color", c, "LineWidth", 1.8, "HandleVisibility", "off");
end
scatter(ax2, v_2, P_2, 45, colors, "filled", "MarkerEdgeColor", "k", "HandleVisibility", "off");
scatter(ax2, v_3, P_2, 45, colors, "filled", "MarkerEdgeColor", "k", "HandleVisibility", "off");
scatter(ax2, v_4, P_4, 45, colors, "filled", "MarkerEdgeColor", "k", "HandleVisibility", "off");
plot(ax2, v_1, P_1, "o", "MarkerSize", 8, "MarkerFaceColor", "w", "MarkerEdgeColor", "k", "HandleVisibility", "off");
text(ax2, v_1*1.10,    P_1*0.90,        "1", "FontSize", 12, "FontWeight", "bold");
text(ax2, v_2(end)*0.80, P_2(end)*1.06, "2", "FontSize", 12, "FontWeight", "bold");
text(ax2, v_3(end)*0.60, P_2(end)*1.06, "3", "FontSize", 12, "FontWeight", "bold");
text(ax2, v_4(end)*0.60, P_1*0.90,      "4", "FontSize", 12, "FontWeight", "bold");
set(ax2, "XScale", "log", "YScale", "log");
xlim(ax2, [5e-4, 0.2]);
ylim(ax2, [P_1/2.5, max(P_2)*1.8]);
xlabel(ax2, "Specific volume v [m^3/kg]");
ylabel(ax2, "Pressure P [kPa absolute]");
title(ax2, "P-v diagram");
legend(ax2, "Location", "south");
grid(ax2, "on");

for ax = [ax1 ax2]
    colormap(ax, cmap);
    ax.CLim = climits;
    ax.FontSize = 11;
    ax.Box = "on";
end
cb = colorbar(ax2);
cb.Layout.Tile = "east";
cb.Label.String = "Compressor discharge temperature T_2 [°C]";
if nT <= 12, cb.Ticks = T_dis_C; end

exportgraphics(fig, fullfile(fileparts(mfilename('fullpath')), "R134a_cycle_sweep.png"), "Resolution", 200);

%% ========================= Thermostatic expansion valve (TEV) design =========================
% Model: Eames, Milazzo & Maidment, "Modelling thermostatic expansion valves",
%        Int. J. Refrigeration 38 (2014) 189-197.  Straight-charged, internally equalised valve:
%   P_b = P_sat(T_b)                                   liquid-charged bulb, same refrigerant (Sec. 4.1)
%   mdot = beta*[(P_b - P_e) - alpha]*sqrt(rho_cf*(P_c - P_e)),   alpha <= P_b - P_e <= delta   (Eq. 4a)
%   mdot = beta*[delta - alpha]*sqrt(rho_cf*(P_c - P_e)),         P_b - P_e >= delta              (Eq. 4b)
%   mdot = 0,                                                     P_b - P_e <= alpha              (Eq. 4c)
%   tau_b*dT_b/dt = T_e,sh - T_b,   tau_b = MC/(UA_b)                                             (Eq. 7)
% Diaphragm force balance (Eq. 3) and port geometry A_v = pi*d*a = C2*(dx - dx_0):
%   dx - dx_0 = (A_d/k_s)*[(P_b - P_e) - alpha]
%   =>  alpha = k_s*dx_0/A_d,   beta = sqrt(2)*C_d*C2*A_d/k_s,   dx_max = (A_d/k_s)*(delta - alpha)
% Only the compliance c = A_d/k_s enters the flow law, so k_s and A_d are fixed separately by a
% force-margin requirement on A_d (friction deadband, port pressure force) -- see below.
%
% "Best temperature performance" is defined here as the LOWEST design-point suction superheat
% SH_d = SSS + SH_open (best evaporator utilisation, lowest compressor-inlet temperature) that
% still keeps the closed-loop superheat response damped (zeta >= zeta_min). The valve/bulb/evaporator
% loop is reduced to  tau_b*s^2 + s + K = 0,  K = Gamma/SH_open,  zeta = 1/(2*sqrt(K*tau_b)),
% so the optimum is closed-form:  SH_open = 4*zeta_min^2*Gamma*tau_b.

% ---- Valve inputs (ASSUMPTIONS: replace with your hardware / evaporator data) ----
tev.radiatorLoad_W    = 310;     % Heat rejection the design flow must deliver [W] (original model's first load)
tev.SSS_K             = 3.0;     % Static superheat setting [K] (ASERCOM: 3-4 K; lowest allowed = best performance)
tev.reserve           = 1.5;     % Full-open flow / design flow (paper/ASERCOM: up to 50 % reserve)
tev.tau_b_s           = 20;      % Bulb time constant [s] (Broersen 1982 value quoted in the paper)
tev.zeta_min          = 0.4;     % Minimum closed-loop damping ratio of the superheat response
tev.evapGain_K_s      = 0.29;    % Gamma = (dSH/d dry-fraction)/(evaporator liquid fill time) [K/s].
                                 %   Rough calibration to the paper's Fig. 7-8 reference case; REPLACE with your evaporator.
tev.Cd                = 0.70;    % Orifice discharge coefficient
tev.stroke_m          = 0.30e-3; % Allowed stem travel, closed -> full open [m]
tev.seatHalfAngle_deg = 30;      % Pin/seat half-angle: gap a = dx*sin(angle)
tev.friction_N        = 0.50;    % Stem/seal friction force [N]
tev.deadband_K        = 0.25;    % Largest tolerable superheat deadband from friction [K]
tev.portForceFraction = 0.05;    % Port pressure force must stay below this fraction of the preload force
tev.springStrainMax   = 0.10;    % Working compression / free length (keeps the spring near-linear)

% ---- Design point from the cycle model (baseline sweep point k0 = first T_dis) ----
k0     = 1;
% The valve sits between state 3 (inlet, saturated liquid) and state 4 (outlet, two-phase):
P_c    = P_3(k0)*1e3;                              % Pa  valve inlet pressure  (state 3)
P_e    = P_4(k0)*1e3;                              % Pa  valve outlet / evaporator pressure (state 4)
T_e    = T_4(k0);                                  % K   evaporating saturation temperature (state 4)
dP_v   = P_c - P_e;                                % Pa  pressure drop across the valve
rho_cf = lookupR134a(sat_liq, "P", P_3(k0), "rho");% kg/m3 saturated-liquid density at the valve inlet
mdot_d = tev.radiatorLoad_W/(q_cond(k0)*1e3);      % kg/s design flow (heat rejection / q_cond)
Psat   = @(T) 1e3*lookupR134a(vap, "T", T, "P");   % Pa   saturation pressure (workbook table, vectorised)
sqrt_rhoDP = sqrt(rho_cf*dP_v);

% Saturation-curve slope at the evaporator temperature, analytic (Clausius-Clapeyron)
h_fg = (lookupR134a(vap, "T", T_e, "h") - lookupR134a(sat_liq, "T", T_e, "h"))*1e3;   % J/kg
v_fg =  lookupR134a(vap, "T", T_e, "v") - lookupR134a(sat_liq, "T", T_e, "v");        % m3/kg
dPdT = h_fg/(T_e*v_fg);                            % Pa/K

% ---- Optimal superheat levels and the paper's lumped constants alpha, beta, delta ----
SH_open = 4*tev.zeta_min^2*tev.evapGain_K_s*tev.tau_b_s;     % K  opening superheat (damping-limited minimum)
SH_d    = tev.SSS_K + SH_open;                               % K  design-point superheat
alpha   = Psat(T_e + tev.SSS_K) - P_e;                       % Pa (P_b - P_e) at which the valve just opens
Pb_d    = Psat(T_e + SH_d) - P_e;                            % Pa (P_b - P_e) at the design point
delta   = alpha + tev.reserve*(Pb_d - alpha);                % Pa (P_b - P_e) when fully open
SH_fo   = lookupR134a(vap, "P", (P_e + delta)/1e3, "T") - T_e;   % K  full-open superheat
beta    = mdot_d/((Pb_d - alpha)*sqrt_rhoDP);                % Eq. 4a calibrated to the design flow
if SH_open > 5 || SH_fo > 10 || tev.SSS_K < 3 || tev.SSS_K > 4
    warning("TEV:asercom", "Outside ASERCOM guidance: SSS %.1f K, opening %.2f K (<=5), full-open %.2f K (<=10).", ...
        tev.SSS_K, SH_open, SH_fo);
end

% ---- Physical valve parameters ----
A_v_max = tev.reserve*mdot_d/(tev.Cd*sqrt(2*rho_cf*dP_v));   % m2 flow area when fully open
C2      = A_v_max/tev.stroke_m;                              % m  dA_v/dx
d_port  = C2/(pi*sind(tev.seatHalfAngle_deg));               % m  port diameter (A_v = pi*d*a, a = dx*sin(angle))
c_comp  = tev.stroke_m/(delta - alpha);                      % m/Pa  A_d/k_s
dx_0    = c_comp*alpha;                                      % m  spring compression at the closed position
F_port  = dP_v*pi*d_port^2/4;                                % N  port pressure force on the stem
A_d_fric = tev.friction_N/(dPdT*tev.deadband_K);             % m2 limits friction deadband
A_d_port = F_port/(tev.portForceFraction*alpha);             % m2 keeps the neglected port force small
A_d     = max(A_d_fric, A_d_port);                           % m2 smallest diaphragm meeting both
d_dia   = sqrt(4*A_d/pi);                                    % m  effective diaphragm diameter
k_s     = A_d/c_comp;                                        % N/m spring rate
F_0     = alpha*A_d;                                         % N  preload force at the closed position
x_free  = (dx_0 + tev.stroke_m)/tev.springStrainMax;         % m  spring free length x_o
beta_chk = sqrt(2)*tev.Cd*C2*c_comp;                         % must equal beta

fprintf("\n--- TEV design (Eames et al. 2014 model, R134a, %.0f W load, T_dis = %.0f °C) ---\n", ...
    tev.radiatorLoad_W, T_dis_C(k0));
fprintf("Design flow %.3f g/s, dP_valve %.1f kPa, rho_cf %.1f kg/m3, dP_sat/dT = %.3f kPa/K\n", ...
    1e3*mdot_d, dP_v/1e3, rho_cf, dPdT/1e3);
fprintf("Superheat: SSS %.2f K | opening %.2f K | design %.2f K | full-open %.2f K\n", ...
    tev.SSS_K, SH_open, SH_d, SH_fo);
fprintf("Lumped constants: alpha %.2f kPa, delta %.2f kPa, beta %.4e (check %.4e)\n", ...
    alpha/1e3, delta/1e3, beta, beta_chk);
fprintf("Port: d_port %.3f mm, A_v,max %.4f mm2, stroke %.3f mm\n", ...
    1e3*d_port, 1e6*A_v_max, 1e3*tev.stroke_m);
fprintf("Diaphragm: A_d %.1f mm2 -> effective diameter %.2f mm (friction sets %.1f mm2, port force %.1f mm2)\n", ...
    1e6*A_d, 1e3*d_dia, 1e6*A_d_fric, 1e6*A_d_port);
fprintf("Spring: k_s %.2f N/mm | preload %.2f N | dx_0 %.3f mm | free length %.2f mm | closed %.3f mm | full-open %.3f mm\n", ...
    k_s/1e3, F_0, 1e3*dx_0, 1e3*x_free, 1e3*(x_free - dx_0), 1e3*(x_free - dx_0 - tev.stroke_m));
fprintf("Note: the cycle above uses saturated vapor at state 1; this TEV holds %.1f K of suction superheat\n", SH_d);
fprintf("      (use suctionProperties to re-run the cycle with superheated suction for a consistent loop).\n");

% ---- Transient check: valve + bulb lag (Eq. 7) + evaporator liquid inventory (reduced loop) ----
% Sensed superheat SH_s = SH_d - K_SH*M + dist  (inventory M [kg] above its design value lowers superheat),
% bulb lag tau_b, valve flow from Eq. 4a-c, compressor flow fixed at the design flow.
K_SH   = tev.evapGain_K_s/mdot_d;                   % K/kg
dist_K = 2;                                         % K step in sensed superheat at t = 0 (e.g. a load increase)
mdot_v = @(SHb) beta*min(max(Psat(T_e + SHb) - P_e - alpha, 0), delta - alpha)*sqrt_rhoDP;
rhs    = @(t, y) [(SH_d - K_SH*y(2) + dist_K - y(1))/tev.tau_b_s; mdot_v(y(1)) - mdot_d];
[t_sim, y_sim] = ode45(rhs, [0 600], [SH_d; 0], odeset("RelTol", 1e-8, "AbsTol", 1e-10));
dev  = y_sim(:,1) - SH_d;
ipk  = find(dev(2:end-1) > dev(1:end-2) & dev(2:end-1) >= dev(3:end)) + 1;   % local maxima
zeta_design = 1/(2*sqrt(tev.evapGain_K_s/SH_open*tev.tau_b_s));
if numel(ipk) >= 2
    logDec   = log(dev(ipk(1))/dev(ipk(2)));
    zeta_sim = logDec/sqrt(4*pi^2 + logDec^2);
    fprintf("Closed-loop damping: designed %.3f, simulated %.3f (peak superheat deviation %.2f K)\n", ...
        zeta_design, zeta_sim, max(dev));
end

% ---- TEV figure: steady characteristic (cf. paper Fig. 5) and load-step response ----
cycleColor = [0.00 0.35 0.75];                    % line colour for the valve plots
SH_grid = linspace(0, SH_fo + 3, 200).';
figV = figure("Name", "TEV design", "Color", "w", "Position", [100 100 1200 460]);
tlV  = tiledlayout(figV, 1, 2, "TileSpacing", "compact", "Padding", "compact");
title(tlV, sprintf("R134a TEV: k_s = %.1f N/mm, d_{diaphragm} = %.1f mm, free length %.1f mm", ...
    k_s/1e3, 1e3*d_dia, 1e3*x_free));
axV = nexttile(tlV);
plot(axV, SH_grid, mdot_v(SH_grid)/mdot_d, "-", "Color", cycleColor, "LineWidth", 2.2);
hold(axV, "on");
xline(axV, tev.SSS_K, ":", "SSS");
plot(axV, SH_d,  1,            "o", "MarkerFaceColor", cycleColor, "MarkerEdgeColor", "k");
plot(axV, SH_fo, tev.reserve,  "s", "MarkerFaceColor", cycleColor, "MarkerEdgeColor", "k");
text(axV, SH_d + 0.2,  0.92, "design", "FontSize", 10);
text(axV, SH_fo + 0.3, tev.reserve - 0.10, "full open", "FontSize", 10);
xlabel(axV, "Superheat at bulb T_b - T_{sat}(P_e) [K]");
ylabel(axV, "Valve flow / design flow [-]");
title(axV, "Steady characteristic (Eq. 4a-c)");
grid(axV, "on");
axV = nexttile(tlV);
yyaxis(axV, "left");
plot(axV, t_sim, y_sim(:,1), "-", "LineWidth", 2);
ylabel(axV, "Bulb superheat [K]");
hold(axV, "on");
yline(axV, SH_d, ":");
yyaxis(axV, "right");
plot(axV, t_sim, arrayfun(mdot_v, y_sim(:,1))/mdot_d, "-", "LineWidth", 1.6);
ylabel(axV, "Valve flow / design flow [-]");
xlabel(axV, "Time [s]");
title(axV, sprintf("%.0f K superheat step: \\zeta = %.2f (\\tau_b = %.0f s)", dist_K, zeta_design, tev.tau_b_s));
grid(axV, "on");
exportgraphics(figV, fullfile(fileparts(mfilename('fullpath')), "R134a_TEV_design.png"), "Resolution", 200);

%% ========================= Local functions
% (Local functions must stay at the END of a script file.)
% Only functions that read or interpolate R134a_NIST_Properties.xlsx are kept.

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

function [h_s, T_s, v_s] = isentropeR134a(tbl, P, s1, h1, T1, P1, v1)
% Enthalpy and temperature of the isentropic state at pressure P [kPa], reached from
% state 1 (P1, T1, h1, entropy s1) by reversible adiabatic compression.
% On every table isobar above P1, the temperature where s = s1 is found by inverting the
% (monotonic) s(T) column; the isentrope is then interpolated in P (pchip), starting from
% state 1 itself, so the saturation boundary never produces NaNs.
% Isobars the isentrope does not cross are skipped. P must lie in [P1, highest crossed isobar];
% outside that range the result is NaN (with a warning).
% Optional third output v_s [m3/kg] (needs v1, the specific volume at state 1): specific volume
% along the same isentrope, interpolated in ln v vs ln P.
    if nargin < 7, v1 = NaN; end
    Pn = P1;  hn = h1;  Tn = T1;  vn = v1;           % node 1 = state 1 itself
    for i = 1:numel(tbl.P)
        if tbl.P(i) <= P1, continue, end             % isobars at or below P1 can't hold the isentrope
        Di  = tbl.D{i};
        s_i = Di(:,7);
        if ~issorted(s_i, "strictascend")
            error("isentropeR134a:notMonotonic", ...
                  "s is not strictly rising with T on the %.0f kPa isobar.", tbl.P(i));
        end
        if s1 < s_i(1) || s1 > s_i(end), continue, end   % isentrope does not cross this isobar (e.g. >15 MPa for R134a)
        Pn(end+1) = tbl.P(i);                              %#ok<AGROW>
        hn(end+1) = interp1(s_i, Di(:,6), s1, "linear");   %#ok<AGROW>
        Tn(end+1) = interp1(s_i, Di(:,1), s1, "linear");   %#ok<AGROW>
        vn(end+1) = interp1(s_i, Di(:,4), s1, "linear");   %#ok<AGROW>
    end
    if numel(Pn) < 2
        error("isentropeR134a:noIsobar", "No table isobar above P1 = %.1f kPa.", P1);
    end
 
    h_s = interp1(Pn, hn, P, "pchip", NaN);          % NaN outside [P1, top isobar]
    T_s = interp1(Pn, Tn, P, "pchip", NaN);
    if nargout > 2
        v_s = exp(interp1(log(Pn), log(vn), log(P), "pchip", NaN));
    end
 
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

function [Tc, hc, sc, vc] = isothermsAtP(tbl, P)
% h, s and v at pressure P [kPa] on every isotherm whose vapor rows cover P (ascending in T).
% h and s are linear in P; v is interpolated in ln v vs ln P (v ~ 1/P, so this is far more accurate).
    Tc = zeros(0,1);  hc = Tc;  sc = Tc;  vc = Tc;
    for j = 1:numel(tbl.T)
        Dj = tbl.D{j};
        if size(Dj,1) < 2 || P < Dj(1,2) || P > Dj(end,2), continue, end
        Tc(end+1,1) = tbl.T(j);                      %#ok<AGROW>
        hc(end+1,1) = interp1(Dj(:,2), Dj(:,6), P);  %#ok<AGROW>
        sc(end+1,1) = interp1(Dj(:,2), Dj(:,7), P);  %#ok<AGROW>
        vc(end+1,1) = exp(interp1(log(Dj(:,2)), log(Dj(:,4)), log(P)));  %#ok<AGROW>
    end
end

function v = superheatVolumeR134a(isoT, satVap, P, T)
% Specific volume [m3/kg] of vapor at pressure P [kPa] and temperature T [K] (same size inputs).
% The saturated-vapor state at P is the first node, then every isotherm above T_sat(P).
    v = NaN(size(P));
    for k = 1:numel(P)
        Tsat = lookupR134a(satVap, "P", P(k), "T");
        vg   = lookupR134a(satVap, "P", P(k), "v");
        if T(k) <= Tsat
            v(k) = vg;
            continue
        end
        [Tc, ~, ~, vc] = isothermsAtP(isoT, P(k));
        above = Tc > Tsat;
        if any(above)
            v(k) = interp1([Tsat; Tc(above)], [vg; vc(above)], T(k), "pchip");
        end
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
