clearvars;
% Retain stage 1 command-window tables and figures when running sequentially.

%% Inputs - files, reporting and sensitivity
DataFile = "+Data_Functions/EVA_Data.mat";
TransferFile = "EVA_Thermal_Inputs.mat";
PlotResults = true;
PresentationStyle = struct('LineWidth',2.75,'AxisFontSize',16);
RunSensitivity = true;
SensitivityChanges_percent = [-50,-10,10,50];

%% Inputs - condenser geometry
% Condenser Geometry and Material
Condenser.SurfaceTemperature_C = 1; % Minimum fin-root temperature; control may warm the roots.
Condenser.ChannelGap_m = 0.08 * 0.0254;
Condenser.FinThickness_m = 0.07 * 0.0254;
Condenser.ChannelHeight_m = 0.7 * 0.0254;
Condenser.ChannelLength_m = 1.72 * 0.0254;
Condenser.FinConductivity_W_mK = 70; % ASSUMED porous-graphite proxy, not measured PG-45.
Condenser.FinNodes = 12; % Conduction intervals over half the fin height.


%% Inputs - humidity inventory and condenser control
EVA_Sizing.FreeGasVolume_L = 1.5 * 28.316846592; % NASA EMU range: 1.5-2.0 ft3; editable analogue.
EVA_Sizing.MaximumSuitRH_percent = 100; % Reporting threshold only; not a sizing constraint.
EVA_Sizing.UseTransferCache = true; % Reuse identical wet-fin responses across sensitivity cases.
EVA_Sizing.EquilibriumCondensation = true; % Isothermal phase equilibrium at prescribed JOS-3 temperatures.
EVA_Sizing.InitialRegionalLiquid_g = [0, 0, 0]; % Additional local liquid, separate from JOS-3 condensate.
EVA_Sizing.InitialSuitRH_percent = []; % Empty: inherit saved EVA supply RH; numeric value overrides.
EVA_Sizing.Verbose = false;

%% Inputs - condenser search
% Weighted search: 1 favours small size; 0 favours warmer allowed root floors.
EVA_Sizing.SizeWeight = 0.5;
EVA_Sizing.ChannelBounds = [1, 200]; % Inclusive whole-channel search bounds.
EVA_Sizing.RootDewPointReduction_fraction = 0.25; % Applied to dew-point value in deg C.
RootLowerBound_C = 1; % Editable minimum root-floor search bound.
EVA_Sizing.AutoRootUpperDewPoint = true; % Recompute for each sensitivity target.
EVA_Sizing.RootTemperatureStep_C = 2; % Grid resolution; not continuous optimisation.
EVA_Sizing.RHTolerance_percent = 1; % Absolute RH percentage points at final supply.
EVA_Sizing.TemperatureTolerance_C = 0.5; % Final supply temperature tolerance.
EVA_Sizing.ControlTemperaturePoints = 8; % Root-temperature response points; ideal control without lag.
EVA_Sizing.InternalStep_s = 30; % Fixed RH inventory and condenser-control timestep (s).

%% Inputs - water-vapor property model
VaporCp_J_kgK = 1860;
VaporEnthalpyAtZero_J_kg = 2500900;
VaporGasConstant_J_kgK = 461.51805;

%% Inputs - packaging, reheater and liquid storage
% Package and Material
GraphiteDensity_kg_m3 = 1500; % ASSUMED PG-45 bulk density; confirm selected material.
AluminiumDensity_kg_m3 = 2700; % NASA 6061 material reference; see sources file.
PorousBaseThickness_m = 0.001; % ASSUMED top/bottom porous bases; no separate casing.
CondenserRoutingDepth_m = 0.010; % ASSUMED rectangular allowance below fins for separate water-removal and cooling-fluid routes.
% Routing hardware material and mass are unselected; this allowance adds volume only.

%% Inputs - air warmer
% NASA PLSS 2.0 Counterflow Plate-Fin Package Estimate
% Quinn et al. (2013), Table 3 test 10; see RH_Component_Sizing_Sources.md.
AirWarmer.RefrigerantInlet_C = 42.1; % Radiator outlet upstream of the warmer split.
AirWarmer.RefrigerantFlow_kg_h = 10; % Assumed total cycle flow for sizing. Replace with cycle output.
RefrigerantEvaporation_C = 5;
CondenserRefrigerantApproach_K = 0.25; % Assumed minimum fin-root approach.
RefrigerantWorkbook = fullfile('..','..','SystemV2','R134a_NIST_Properties.xlsx');
% High-side warmer flow rejoins its bypass before throttling. Low-side
% condenser flow rejoins its bypass before the coolant-water HEX.
AirWarmer.ReferenceEffectiveness = 0.95;
AirWarmer.ReferenceGasPressure_Pa = 4.1 * 6894.757293;
AirWarmer.ReferenceGasTemperature_K = (91 - 32) / 1.8 + 273.15;
AirWarmer.ReferenceGasFlow_m3_s = 6 * 0.028316846592 / 60;
AirWarmer.ReferenceGasCp_J_kgK = 1006; % Air approximation at NASA test 10.
AirWarmer.ReferenceGasConstant_J_kgK = 287.05;
AirWarmer.ReferenceWaterFlow_kg_s = 196 * 0.45359237 / 3600;
AirWarmer.ReferenceWaterCp_J_kgK = 4180;
% Report axes as flow length, stack width, channel height; envelope aspect assumed.
AirWarmer.ReferenceDimensions_m = [6.87, 3.2, 1.78] * 0.0254;
AirWarmer.ReferenceDryMass_kg = 2.0 * 0.45359237; % Core + headers, excluding fittings.
AirWarmer.ConductanceMargin = 1.0; % Editable multiplier; no extra margin by default.

% Minimum package estimate uses the maximum required UA over the design EVA.
% NASA reference package includes headers; fittings and external routing are excluded.

%% Inputs - liquid storage
StorageFillFraction = 0.90; % ASSUMED useful liquid volume / internal tank volume.
ExternalPressure_kPa = 0.6; % ASSUMED Mars ambient; set suit pressure for internal installation.
TankMinimumWall_m = 0.0005; % ASSUMED manufacturing/handling minimum.
TankAllowableStress_Pa = 50e6; % ASSUMED derated aluminium allowable, not a code rating.
TankJointEfficiency = 0.8; % ASSUMED.
TankFittingsMass_kg = 0.05; % ASSUMED ports, bladder and supports.


%% Load saved physiology and derive dependent configuration
Loaded = load(DataFile,'Data');
Data = Loaded.Data;
assert(isfield(Data,'Simulation') && isfield(Data.Simulation,'Inputs'), ...
    'EVA:RunSimulationFirst','Complete Metabolic_EVA_Sim.m before thermal sizing.');
EVA = Data.Simulation;
Data_Functions.Data.validateEVAInterface(EVA);

BodyMicroclimate = EVA.Inputs.Environment;
if isempty(EVA_Sizing.InitialSuitRH_percent)
    EVA_Sizing.InitialSuitRH_percent = BodyMicroclimate.RelativeHumidity_percent;
end
% Use the coldest commanded supply for the condenser root-floor bound.
MinimumSupply_C = BodyMicroclimate.AirTemperature_C;
if ismember('SupplyAirTemperature_C',EVA.OffNominal.Physiology.Properties.VariableNames)
    MinimumSupply_C = min(EVA.OffNominal.Physiology.SupplyAirTemperature_C);
end
SupplyDewPoint_C = fzero(@(T) Data_Functions.Properties.saturationPressure(T) ...
    - BodyMicroclimate.RelativeHumidity_percent / 100 ...
    * Data_Functions.Properties.saturationPressure(MinimumSupply_C), ...
    [-80, MinimumSupply_C]);
EVA_Sizing.RootTemperatureBounds_C = [max(RootLowerBound_C, ...
    RefrigerantEvaporation_C+CondenserRefrigerantApproach_K), ...
    (1 - EVA_Sizing.RootDewPointReduction_fraction) * SupplyDewPoint_C]; % Editable lower bound.
% Saturated-liquid properties approximate the radiator outlet. Use
% saturated vapor at the evaporating pressure for the low-side limit.
R134a = readcell(RefrigerantWorkbook,"Sheet","Saturation temperature","Range","A7");
Phase = lower(strtrim(string(R134a(:,end))));
Liquid = sortrows(cell2mat(R134a(Phase=="liquid",[1,6,9])),1);
Vapor = sortrows(cell2mat(R134a(Phase=="vapor",[1,6])),1);
Hot_K = AirWarmer.RefrigerantInlet_C+273.15;
AirWarmer.RefrigerantCp_J_kgK = 1000*interp1(Liquid(:,1),Liquid(:,3),Hot_K);
RadiatorOutletEnthalpy_J_kg = 1000*interp1(Liquid(:,1),Liquid(:,2),Hot_K);
SuctionEnthalpy_J_kg = 1000*interp1(Vapor(:,1),Vapor(:,2),RefrigerantEvaporation_C+273.15);
assert(all(isfinite([AirWarmer.RefrigerantCp_J_kgK,RadiatorOutletEnthalpy_J_kg,SuctionEnthalpy_J_kg])) ...
    && AirWarmer.RefrigerantCp_J_kgK > 0 && SuctionEnthalpy_J_kg > RadiatorOutletEnthalpy_J_kg, ...
    'RH:R134aProperties','Check the radiator and evaporator temperatures against the R-134a saturation table.');

Packaging = struct('GraphiteDensity_kg_m3', GraphiteDensity_kg_m3, ...
    'AluminiumDensity_kg_m3', AluminiumDensity_kg_m3, 'PorousBaseThickness_m', PorousBaseThickness_m, ...
    'CondenserRoutingDepth_m', CondenserRoutingDepth_m, 'StorageFillFraction', StorageFillFraction, ...
    'ExternalPressure_kPa', ExternalPressure_kPa, 'TankMinimumWall_m', TankMinimumWall_m, ...
    'TankAllowableStress_Pa', TankAllowableStress_Pa, 'TankJointEfficiency', TankJointEfficiency, ...
    'TankFittingsMass_kg', TankFittingsMass_kg);
Refrigerant = struct('EvaporationTemperature_C',RefrigerantEvaporation_C, ...
    'CondenserMinimumApproach_K',CondenserRefrigerantApproach_K, ...
    'RadiatorOutletEnthalpy_J_kg',RadiatorOutletEnthalpy_J_kg, ...
    'SuctionEnthalpy_J_kg',SuctionEnthalpy_J_kg);
Inputs = struct('Condenser', Condenser, 'Search', EVA_Sizing, 'AirWarmer', AirWarmer, ...
    'Refrigerant', Refrigerant, ...
    'Packaging', Packaging, 'SensitivityChanges_percent', SensitivityChanges_percent, ...
    'RunSensitivity', RunSensitivity, 'PlotResults', PlotResults);

BaseInputs = Inputs;
EVAExports = load(TransferFile,'Time_min','Nominal','OffNominal');
CaseKeys = ["Nominal","OffNominal"];
CaseLabels = ["Nominal","Off-nominal"];
CaseHardware = struct();
SizingFeasibility = table(CaseLabels.',false(2,1),strings(2,1), ...
    'VariableNames',{'Case','Feasible','Reason'});
for CaseIndex = 1:numel(CaseKeys)
CaseKey = CaseKeys(CaseIndex);
CaseLabel = CaseLabels(CaseIndex);
Inputs = BaseInputs;
%% Size hardware and run sensitivity without rerunning JOS-3
Profile = EVA.Sizing.(CaseKey).SizingProfile;
State = Data_Functions.Reporting.summarizeEVAScenario(EVA.(CaseKey).Physiology, EVA.Inputs);
C = Inputs.Condenser; Settings = Inputs.Search; A = Inputs.AirWarmer;
Settings.Duration_min = sum(Profile.EndTime_min-Profile.StartTime_min);
Settings.SupplyRH_percent = EVA.Inputs.Environment.RelativeHumidity_percent;
Inputs.Search = Settings;
Gas = struct('SuitTemperature_C',State.AverageCondenserInlet_C, ...
    'SuitRH_percent',State.InletRH_percent,'Flow_CFM',State.InletFlow_CFM, ...
    'Pressure_kPa',EVA.Inputs.Environment.Pressure_kPa);
W = Data_Functions.Properties.liquidWaterProperties(C.SurfaceTemperature_C);
W.VaporCp_J_kgK = VaporCp_J_kgK; W.VaporEnthalpyAtZero_J_kg = VaporEnthalpyAtZero_J_kg;
W.VaporGasConstant_J_kgK = VaporGasConstant_J_kgK;
W.DesignRate_kg_s = sum(Profile.DesignMoisture_g_min ...
    .*(Profile.EndTime_min-Profile.StartTime_min)) ...
    /sum(Profile.EndTime_min-Profile.StartTime_min)/60000;
validateattributes(Gas.SuitRH_percent, {'numeric'}, {'scalar','finite','>',0,'<=',100});
assert(C.SurfaceTemperature_C < Gas.SuitTemperature_C, ...
    'RH:Temperature', 'The condenser root floor must be colder than the return air.');
Gas = Data_Functions.HeatExchangers.condenserGasProperties(Gas,W,C);
WarmerSizing = @(History,Channels) Data_Functions.HeatExchangers.sizeAirWarmer(A,History,Profile,W.VaporCp_J_kgK);
Design = Data_Functions.Humidity.sizeEVARH(Profile,Gas,W,C,Settings,@Data_Functions.HeatExchangers.condenserGasProperties,WarmerSizing);
Hardware = struct('Scenario',CaseLabel, 'Feasible',Design.Feasible, ...
    'Inputs',Inputs,'Profile',Profile,'Design',Design, ...
    'DesignLoads',EVA.Sizing.(CaseKey));
% Physical gas states are the condenser boundary. Do not add body air-side
% pathway duties to condenser duty again. Factored pathway loads are an
% alternative external-network interface, not extra loads for this sizing run.
Hardware.ThermalInterface = EVA.(CaseKey).ThermalInterface;
Hardware.ThermalPathwayLoads = EVA.Sizing.(CaseKey).ThermalPathwayLoads;
Hardware.PhysiologyHeatStorageFeasible = ~any(EVA.(CaseKey).Physiology.HeatStorageLimitExceeded);
Hardware.SystemScreeningFeasible = Design.Feasible && Hardware.PhysiologyHeatStorageFeasible;
% Retain physical case summaries even if no feasible hardware is found.
Hardware.Reports.ThermalSystemSizing = EVA.Reports.ThermalSystemSizing;
if ~Design.Feasible
    Hardware.Reports.Feasibility = table(CaseLabel,false,string(Design.Failure), ...
        'VariableNames',{'Case','Feasible','Reason'});
else
    Hardware.Design.SelectedSummary.Case(:) = CaseLabel;
    SelectedWater = Data_Functions.Properties.liquidWaterProperties(Design.RootFloor_C);
    WStorage = W;
    WStorage.Density_kg_m3 = SelectedWater.Density_kg_m3;
    WStorage.Cp_J_kgK = SelectedWater.Cp_J_kgK;
%% Component packaging and water storage
    Design = Hardware.Design; Water = WStorage;
    Condenser = Inputs.Condenser; Packaging = Inputs.Packaging;
    AirWarmer_Design = Design.AirWarmer;
    RH.ChannelCount = Design.SelectedSummary.Channels;
    RH.TotalCollectedWater_kg = Design.SelectedSummary.CollectedWater_g / 1000;
    RH.WaterDensity_kg_m3 = Water.Density_kg_m3;
    RH.GasPressure_kPa = Profile.Pressure_kPa(1);
    RH.ChannelGap_m = Condenser.ChannelGap_m; RH.FinThickness_m = Condenser.FinThickness_m;
    RH.ChannelHeight_m = Condenser.ChannelHeight_m; RH.ChannelLength_m = Condenser.ChannelLength_m;
    GraphiteDensity_kg_m3 = Packaging.GraphiteDensity_kg_m3;
    AluminiumDensity_kg_m3 = Packaging.AluminiumDensity_kg_m3;
    PorousBaseThickness_m = Packaging.PorousBaseThickness_m;
    CondenserRoutingDepth_m = Packaging.CondenserRoutingDepth_m;
    StorageFillFraction = Packaging.StorageFillFraction;
    ExternalPressure_kPa = Packaging.ExternalPressure_kPa;
    TankMinimumWall_m = Packaging.TankMinimumWall_m;
    TankAllowableStress_Pa = Packaging.TankAllowableStress_Pa;
    TankJointEfficiency = Packaging.TankJointEfficiency;
    TankFittingsMass_kg = Packaging.TankFittingsMass_kg;
    % Assumption Checks
    assert(StorageFillFraction > 0 && StorageFillFraction < 1 ...
        && TankJointEfficiency > 0 && TankJointEfficiency <= 1, ...
        'RH:Assumptions', 'Check tank fill and joint efficiency.');
    assert(isfinite(CondenserRoutingDepth_m) && CondenserRoutingDepth_m >= 0 ...
        && ExternalPressure_kPa < RH.GasPressure_kPa, ...
        'RH:Geometry', 'Check routing depth and tank external pressure.');

    % RH Condenser - Integrated Porous Fins and Separator
    CoreWidth_m = RH.ChannelCount * RH.ChannelGap_m ...
        + (RH.ChannelCount + 1) * RH.FinThickness_m;
    CoreHeight_m = RH.ChannelHeight_m + 2 * PorousBaseThickness_m;
    CoreLength_m = RH.ChannelLength_m;
    FinVolume_m3 = (RH.ChannelCount + 1) * RH.FinThickness_m ...
        * RH.ChannelHeight_m * CoreLength_m;
    BaseVolume_m3 = 2 * CoreWidth_m * CoreLength_m * PorousBaseThickness_m;
    CondenserEnvelope_m = [CoreLength_m, CoreWidth_m, CoreHeight_m + CondenserRoutingDepth_m];
    CondenserMass_kg = (FinVolume_m3 + BaseVolume_m3) * GraphiteDensity_kg_m3;
    % ASSUMPTION: separation is integrated within this substrate envelope/mass.
    % Detailed embedded separator construction and gas/liquid manifolds are not sized.

    % Collected-Water Storage
    WaterStored_kg = RH.TotalCollectedWater_kg;
    TankInternalVolume_m3 = WaterStored_kg / RH.WaterDensity_kg_m3 / StorageFillFraction;
    TankRadius_m = (3 * TankInternalVolume_m3 / (4 * pi))^(1/3);
    TankPressure_Pa = (RH.GasPressure_kPa - ExternalPressure_kPa) * 1000;
    TankWall_m = max(TankMinimumWall_m, TankPressure_Pa * TankRadius_m ...
        / (2 * TankAllowableStress_Pa * TankJointEfficiency));
    TankOuterRadius_m = TankRadius_m + TankWall_m;
    TankEnvelope_m = 2 * TankOuterRadius_m * [1, 1, 1];
    TankMass_kg = 4 * pi / 3 * (TankOuterRadius_m^3 - TankRadius_m^3) ...
        * AluminiumDensity_kg_m3 + TankFittingsMass_kg;

%% Hardware Sizing - Results
    Component = ["RH condenser"; "Air warmer"; "Liquid storage tank"];
    Dimensions_m = [CondenserEnvelope_m; AirWarmer_Design.Dimensions_m; TankEnvelope_m];
    Length_mm = Dimensions_m(:, 1) * 1000;
    Width_mm = Dimensions_m(:, 2) * 1000;
    Height_mm = Dimensions_m(:, 3) * 1000;
    ComponentVolume_L = [prod(CondenserEnvelope_m); AirWarmer_Design.Volume_m3; ...
        4 * pi / 3 * TankOuterRadius_m^3] * 1000;
    DryMass_kg = [CondenserMass_kg; AirWarmer_Design.DryMass_kg; TankMass_kg];
    StoredWater_kg = [0; 0; WaterStored_kg];
    Component_Summary = table(Component, Length_mm, Width_mm, Height_mm, ...
        ComponentVolume_L, DryMass_kg, StoredWater_kg);



    Component_Summary.Case = repmat(CaseLabel, height(Component_Summary), 1);
    Components = struct('Summary', Component_Summary, ...
        'CondenserEnvelope_m', CondenserEnvelope_m, 'TankEnvelope_m', TankEnvelope_m, ...
        'StoredWater_kg', WaterStored_kg);
    Hardware.Components = Components;

%% Case-specific hardware sensitivity
    AirWarmer = A; Baseline = Hardware;
    Changes = Inputs.SensitivityChanges_percent(:);
    validateattributes(Changes,{'numeric'},{'vector','real','finite','>',-100});
    Factors = ["Moisture load";"Supply temperature (C)";"Supply RH"];
    if ~Inputs.RunSensitivity
        Changes = zeros(0,1);
    end
    Count = numel(Factors)*numel(Changes);
    Input = repelem(Factors,numel(Changes));
    Change_percent = repmat(Changes,numel(Factors),1);
    Feasible = false(Count,1); FailureReason = strings(Count,1);
    AverageCooling_W = NaN(Count,1); PeakCooling_W = NaN(Count,1);
    CondenserVolume_L = NaN(Count,1); ReheaterVolume_L = NaN(Count,1);
    BaselineVolume_L = Baseline.Components.Summary.ComponentVolume_L(1) ...
        + Baseline.Design.AirWarmer.Volume_m3*1000;
    for Index = 1:Count
        Multiplier = 1+Change_percent(Index)/100;
        TrialProfile = Profile; TrialSettings = Settings;
        switch Input(Index)
            case "Moisture load"
                TrialProfile.DesignMoisture_g_min = Profile.DesignMoisture_g_min*Multiplier;
            case "Supply temperature (C)"
                TrialProfile.SupplyTemperature_C = Profile.SupplyTemperature_C*Multiplier;
            case "Supply RH"
                TrialSettings.SupplyRH_percent = Settings.SupplyRH_percent*Multiplier;
        end
        if TrialSettings.SupplyRH_percent <= 0 || TrialSettings.SupplyRH_percent > 100
            FailureReason(Index) = "Supply RH lies outside (0,100] percent.";
            continue;
        end
        TargetPressure = TrialSettings.SupplyRH_percent/100 ...
            * Data_Functions.Properties.saturationPressure(min(TrialProfile.SupplyTemperature_C));
        DewPoint_C = fzero(@(T) Data_Functions.Properties.saturationPressure(T)-TargetPressure,[-80,80]);
        UpperRoot_C = (1-TrialSettings.RootDewPointReduction_fraction)*DewPoint_C;
        if UpperRoot_C <= TrialSettings.RootTemperatureBounds_C(1)
            FailureReason(Index) = "Supply dew point incompatible with permitted root-temperature bounds.";
            continue;
        end
        WarmerSizing = @(History,Channels) Data_Functions.HeatExchangers.sizeAirWarmer(AirWarmer,History,TrialProfile,W.VaporCp_J_kgK);
        Trial = Data_Functions.Humidity.sizeEVARH(TrialProfile,Gas,W,C,TrialSettings,@Data_Functions.HeatExchangers.condenserGasProperties,WarmerSizing);
        Feasible(Index) = Trial.Feasible;
        if ~Trial.Feasible
            FailureReason(Index) = Trial.Failure;
            continue;
        end
        AverageCooling_W(Index) = Trial.SelectedSummary.AverageCooling_W;
        PeakCooling_W(Index) = Trial.SelectedSummary.PeakCooling_W;
        Width_m = Trial.SelectedSummary.Channels*C.ChannelGap_m ...
            +(Trial.SelectedSummary.Channels+1)*C.FinThickness_m;
        CondenserVolume_L(Index) = C.ChannelLength_m*Width_m ...
            *(C.ChannelHeight_m+2*Inputs.Packaging.PorousBaseThickness_m ...
            +Inputs.Packaging.CondenserRoutingDepth_m)*1000;
        ReheaterVolume_L(Index) = Trial.AirWarmer.Volume_m3*1000;
    end
    TotalVolumeChange_percent = 100*(CondenserVolume_L+ReheaterVolume_L-BaselineVolume_L)/BaselineVolume_L;
    Results = table(Input,Change_percent,AverageCooling_W,PeakCooling_W,CondenserVolume_L, ...
        ReheaterVolume_L,Feasible,TotalVolumeChange_percent,FailureReason);
    Hardware.Sensitivity = Results;

%% Component sizing, performance and sensitivity tables
    S = Hardware.Design.SelectedSummary;
    A = Hardware.Design.AirWarmer;
    Duration_hr = sum(Hardware.Profile.EndTime_min-Hardware.Profile.StartTime_min)/60;
    Hardware.Reports.ComponentSizing = Hardware.Components.Summary;
    Hardware.Reports.ComponentPerformance = table(["Condenser average cooling (W)";"Condenser peak cooling (W)"; ...
        "Condenser EVA cooling energy (Wh)";"Reheater average heating (W)";"Reheater peak heating (W)"; ...
        "Reheater EVA heating energy (Wh)";"Average water removal (g/min)";"Peak water removal (g/min)"; ...
        "Collected water (g)";"Average root temperature (C)";"Minimum root temperature (C)"; ...
        "Maximum root temperature (C)";"Maximum supply RH error (percentage points)"; ...
        "Maximum supply temperature error (C)";"Available R-134a mass flow (kg/h)"; ...
        "Minimum controlled LCG inlet (C)";"Peak controlled LCG flow (kg/h)";"Fixed reheater R-134a inlet (C)";"Post-simulation load FOS";"Physiological heat-storage screening met (1/0)"; ...
        "Peak remaining storage-target deficit (W)"], ...
        [S.AverageCooling_W;S.PeakCooling_W;S.AverageCooling_W*Duration_hr; ...
        S.AverageReheat_W;S.PeakReheat_W;S.AverageReheat_W*Duration_hr; ...
        S.AverageRemoval_g_min;S.PeakRemoval_g_min;S.CollectedWater_g; ...
        S.AverageRootTemperature_C;S.MinimumRootTemperature_C;S.MaximumRootTemperature_C; ...
        S.MaximumRHError_percent;S.MaximumTemperatureError_C;Hardware.Inputs.AirWarmer.RefrigerantFlow_kg_h; ...
        min(EVA.(CaseKey).Physiology.LCGInletTemperature_C); ...
        max(EVA.(CaseKey).Physiology.LCGMassFlow_kg_s)*3600; max(A.RefrigerantInlet_C); ...
        Hardware.DesignLoads.FOS; double(Hardware.PhysiologyHeatStorageFeasible); ...
        max(EVA.(CaseKey).Physiology.RemainingCoolingShortfall_W)], ...
        'VariableNames',{'Parameter',char(CaseKey)});
%% Case-specific air, coolant and refrigerant bypass histories
    History = Hardware.Design.SelectedHistory{1};
    Samples = History.Instantaneous;
    IntervalDuration_min = Hardware.Profile.EndTime_min-Hardware.Profile.StartTime_min;
    % Endpoints duplicate the next interval's start: give them zero duration.
    SampleDuration_min = [diff(Samples.Time_min); 0];
    % Isenthalpic throttling preserves the recombined high-side enthalpy.
    RefFlow_kg_s = Hardware.Inputs.AirWarmer.RefrigerantFlow_kg_h/3600;
    WarmerDuty_W = A.RefrigerantDuty_W;
    ExpansionInlet_J_kg = RadiatorOutletEnthalpy_J_kg-WarmerDuty_W/RefFlow_kg_s;
    AvailableLift_J_kg = SuctionEnthalpy_J_kg-ExpansionInlet_J_kg;
    % Minimum condenser flow assumes its branch can use the full available
    % enthalpy rise. The actual split also depends on its refrigerant-side UA.
    RequiredCondenserFlow_kg_s = Samples.Cooling_W./AvailableLift_J_kg;
    CondenserFlow_kg_s = min(RefFlow_kg_s,RequiredCondenserFlow_kg_s);
    CondenserBypassFlow_kg_s = RefFlow_kg_s-CondenserFlow_kg_s;
    CondenserUnmet_W = max(0,Samples.Cooling_W-CondenserFlow_kg_s.*AvailableLift_J_kg);
    DeliveredCondenserDuty_W = Samples.Cooling_W-CondenserUnmet_W;
    WaterHEXInlet_J_kg = ExpansionInlet_J_kg+DeliveredCondenserDuty_W/RefFlow_kg_s;
    WaterHEXAvailable_W = max(0,RefFlow_kg_s*(SuctionEnthalpy_J_kg-WaterHEXInlet_J_kg));
    % Read the public handoff by field name. The full EVA results above
    % provide the detailed air profile and post-simulation sizing loads.
    Handoff = EVAExports;
    assert(isfield(Handoff,'Time_min') && isfield(Handoff,CaseKey) ...
        && isfield(Handoff.OffNominal,'HEXHeatRemoval_W'), ...
        'RH:RefrigerantHandoff','Run Metabolic_EVA_Sim.m to export the water HEX duty history.');
    Clock_min = Handoff.Time_min(:);
    Duty_W = Handoff.(CaseKey).HEXHeatRemoval_W(:);
    assert(numel(Clock_min)==numel(Duty_W) && all(diff(Clock_min)>0) ...
        && all(isfinite(Duty_W) & Duty_W>=0), ...
        'RH:RefrigerantHandoff','Invalid clock or water HEX duty in the EVA handoff.');
    PhysProfile = EVA.(CaseKey).Physiology;
    PhysEdges_min = round([PhysProfile.StartTime_min;PhysProfile.EndTime_min(end)],9);
    PhysRow = discretize(Clock_min,PhysEdges_min);
    assert(Clock_min(1)==PhysEdges_min(1) && Clock_min(end)==PhysEdges_min(end) ...
        && all(isfinite(PhysRow)) && all(abs(Duty_W-PhysProfile.HEXHeatRemoval_W(PhysRow))<1e-8), ...
        'RH:StaleRefrigerantHandoff','The EVA handoff and saved physiology must come from the same run.');
    Row = discretize(round(Samples.Time_min,9),Clock_min);
    assert(all(isfinite(Row)),'RH:R134aTime','Refrigerant samples must be within the EVA handoff clock.');
    WaterHEXRequested_W = Duty_W(Row);
    WaterHEXUnmet_W = max(0,WaterHEXRequested_W-WaterHEXAvailable_W);
    assert(all(abs(CondenserFlow_kg_s+CondenserBypassFlow_kg_s-RefFlow_kg_s)<1e-12) ...
        && all(abs(RefFlow_kg_s*(WaterHEXInlet_J_kg-ExpansionInlet_J_kg)-DeliveredCondenserDuty_W)<1e-8), ...
        'RH:R134aBranchBalance','Low-side refrigerant flow and mixing must conserve mass and energy.');
    Hardware.RefrigerantBranches = table(Samples.Time_min,Samples.Cooling_W, ...
        DeliveredCondenserDuty_W,CondenserUnmet_W,RequiredCondenserFlow_kg_s*3600, ...
        CondenserFlow_kg_s*3600,CondenserBypassFlow_kg_s*3600, ...
        WarmerDuty_W,A.RefrigerantFlow_kg_h,A.BypassRefrigerantFlow_kg_h, ...
        ExpansionInlet_J_kg,WaterHEXInlet_J_kg,WaterHEXAvailable_W, ...
        WaterHEXRequested_W,WaterHEXUnmet_W, ...
        'VariableNames',{'Time_min','CondenserRequested_W','CondenserDelivered_W', ...
        'CondenserUnmet_W','CondenserMinimumRequiredFlow_kg_h','CondenserBranchFlow_kg_h', ...
        'CondenserBypassFlow_kg_h','AirWarmerDuty_W','AirWarmerBranchFlow_kg_h', ...
        'AirWarmerBypassFlow_kg_h','ExpansionInletEnthalpy_J_kg','WaterHEXInletEnthalpy_J_kg', ...
        'WaterHEXAvailableCooling_W','WaterHEXRequested_W','WaterHEXUnmet_W'});
    Hardware.RefrigerantCapacityFeasible = all(CondenserUnmet_W < 1e-6 & WaterHEXUnmet_W < 1e-6);
    Hardware.SystemScreeningFeasible = Hardware.SystemScreeningFeasible && Hardware.RefrigerantCapacityFeasible;
    Hardware.Reports.RefrigerantBranches = table( ...
        ["Minimum required condenser R-134a flow";"Condenser branch R-134a flow"; ...
        "Condenser bypass R-134a flow";"Condenser unmet duty";"Coolant-water HEX unmet duty"], ...
        ["kg/h";"kg/h";"kg/h";"W";"W"], ...
        [max(RequiredCondenserFlow_kg_s)*3600;max(CondenserFlow_kg_s)*3600; ...
        max(CondenserBypassFlow_kg_s)*3600;max(CondenserUnmet_W);max(WaterHEXUnmet_W)], ...
        'VariableNames',{'Parameter','Unit','Peak'});
    assert(all(SampleDuration_min >= 0) ...
        && abs(sum(SampleDuration_min)-sum(IntervalDuration_min)) < 1e-8, ...
        'EVA:SampleDuration', 'Internal samples must span the complete EVA.');
    % Endpoint diagnostics have zero duration when the next interval starts.
    % Export the actual 30 s operating samples and repeat the final duty.
    SampleClock_min = round(Samples.Time_min(:),9);
    OperatingRows = find(diff(SampleClock_min)>0);
    assert(isequal([SampleClock_min(OperatingRows);SampleClock_min(end)],Clock_min), ...
        'RH:RefrigerantDutyClock','Sizing and EVA handoff interval boundaries must match.');
    ExportRows = [OperatingRows;OperatingRows(end)];
    CondenserCoolantHeat_W = DeliveredCondenserDuty_W(ExportRows);
    AirWarmerCoolantHeat_W = -WarmerDuty_W(ExportRows);

    Physiology = EVA.(CaseKey).Physiology;
    RefrigerantSupply_C = A.RefrigerantInlet_C;
    LCGSupply_C = Physiology.LCGInletTemperature_C;
    Parameter = ["Air between condenser and reheater"; ...
        "Air RH between condenser and reheater"; ...
        "Controlled LCG inlet"; "LCG outlet"; ...
        "Reheater R-134a inlet"; "Reheater branch R-134a outlet"; ...
        "Condenser fin root (liquid boundary)"; ...
        "Condenser water-property reference"; "Stored-water property reference"; ...
        "Reheater branch R-134a flow"; "Reheater bypass R-134a flow"; "Bypass fraction"];
    Unit = ["C"; "%"; repmat("C",7,1); "kg/h"; "kg/h"; "%"];
    OffNominalAverage = [ ...
        sum(History.CondenserOutlet_C.*IntervalDuration_min)/sum(IntervalDuration_min); ...
        sum(History.CondenserOutletRH_percent.*IntervalDuration_min)/sum(IntervalDuration_min); ...
        sum(LCGSupply_C.*IntervalDuration_min)/sum(IntervalDuration_min); ...
        sum(Physiology.LCGOutletTemperature_C.*IntervalDuration_min)/sum(IntervalDuration_min); ...
        sum(RefrigerantSupply_C.*SampleDuration_min)/sum(SampleDuration_min); ...
        sum(A.RefrigerantOutlet_C.*SampleDuration_min)/sum(SampleDuration_min); ...
        S.AverageRootTemperature_C; W.Temperature_C; Hardware.Design.RootFloor_C; ...
        sum(A.RefrigerantFlow_kg_h.*SampleDuration_min)/sum(SampleDuration_min); ...
        sum(A.BypassRefrigerantFlow_kg_h.*SampleDuration_min)/sum(SampleDuration_min); ...
        100*sum(A.BypassFraction.*SampleDuration_min)/sum(SampleDuration_min)];
    ColdRH_percent = 100 * Hardware.Profile.Pressure_kPa(1)*1000 ...
        .* Samples.OutletHumidityRatio ./ (Gas.MolecularMassRatio+Samples.OutletHumidityRatio) ...
        ./ Data_Functions.Properties.saturationPressure(Samples.ColdTemperature_C);
    OffNominalMinimum = [min(Samples.ColdTemperature_C); min(ColdRH_percent); ...
        min(LCGSupply_C); min(Physiology.LCGOutletTemperature_C); min(RefrigerantSupply_C); ...
        min(A.RefrigerantOutlet_C); S.MinimumRootTemperature_C; W.Temperature_C; Hardware.Design.RootFloor_C; ...
        min(A.RefrigerantFlow_kg_h); min(A.BypassRefrigerantFlow_kg_h); 100*min(A.BypassFraction)];
    OffNominalMaximum = [max(Samples.ColdTemperature_C); max(ColdRH_percent); ...
        max(LCGSupply_C); max(Physiology.LCGOutletTemperature_C); max(RefrigerantSupply_C); ...
        max(A.RefrigerantOutlet_C); S.MaximumRootTemperature_C; W.Temperature_C; Hardware.Design.RootFloor_C; ...
        max(A.RefrigerantFlow_kg_h); max(A.BypassRefrigerantFlow_kg_h); 100*max(A.BypassFraction)];
    % Fin-root temperature is not a prediction of bulk coolant temperature.
    Hardware.Reports.PLSSAirAndWater = table(Parameter,Unit, ...
        OffNominalAverage,OffNominalMinimum,OffNominalMaximum, ...
        'VariableNames',{'Parameter','Unit','Average','Minimum','Maximum'});
    % Append actual case design histories.
    % Endpoint samples enter extrema; zero endpoint duration excludes them from averages.
    HardwareValues = [Samples.Cooling_W,Samples.Reheat_W,Samples.Removal_kg_s*60000, ...
        Samples.ColdTemperature_C,ColdRH_percent,Samples.SupplyTemperature_C, ...
        Samples.OutletHumidityRatio,Samples.DryOxygenFlow_kg_s, ...
        Samples.RootTemperature_C,A.RefrigerantInlet_C,A.RefrigerantOutlet_C,A.MixedRefrigerantOutlet_C, ...
        A.RefrigerantFlow_kg_h,A.BypassRefrigerantFlow_kg_h,100*A.BypassFraction,A.RequiredUA_W_K];
    HardwareNames = ["Condenser cooling duty";"Air warmer heating duty"; ...
        "Condenser water removal rate";"Air between condenser and warmer temperature"; ...
        "Air between condenser and warmer RH";"Reheated supply air temperature"; ...
        "Condenser outlet humidity ratio";"Hardware dry oxygen flow";"Condenser fin-root temperature"; ...
        "Reheater R-134a inlet temperature";"Reheater branch R-134a return temperature"; ...
        "Reheater mixed R-134a return temperature";"Reheater branch R-134a flow"; ...
        "Reheater bypass R-134a flow";"Reheater bypass fraction";"Reheater required conductance"];
    HardwareUnits = ["W";"W";"g/min";"C";"%";"C";"kg/kg dry oxygen"; ...
        "kg/s";"C";"C";"C";"C";"kg/h";"kg/h";"%";"W/K"];
    HardwareSummary = Data_Functions.Reporting.summarizeThermalSeries(HardwareNames, ...
        HardwareUnits,CaseLabel+" sizing run (FOS moisture load)", ...
        HardwareValues,SampleDuration_min,CaseKey);
    PhaseSummary = Data_Functions.Reporting.summarizeThermalSeries( ...
        ["Regional phase-change heat";"Regional liquid sensible heat"; ...
        "Regional phase-equilibrium heat sink requirement";"Regional retained liquid"], ...
        ["W";"W";"W";"g"],CaseLabel+" sizing run (FOS moisture load)", ...
        [History.PhaseChangeHeat_W,History.LiquidSensibleHeat_W, ...
        History.RequiredPhaseHeatSink_W,sum(History.RegionLiquidEnd_g,2)], ...
        IntervalDuration_min,CaseKey);
    ComponentTable = Hardware.Components.Summary;
    PackageValues = reshape([ComponentTable.ComponentVolume_L,ComponentTable.DryMass_kg, ...
        ComponentTable.StoredWater_kg]',1,[]);
    PackageNames = reshape((string(ComponentTable.Component)+" "+ ...
        ["package volume","dry mass","stored water capacity"])',[],1);
    PackageSummary = Data_Functions.Reporting.summarizeThermalSeries(PackageNames, ...
        repmat(["L";"kg";"kg"],height(ComponentTable),1),"Selected fixed component design", ...
        PackageValues,1,CaseKey);
    Hardware.Reports.ThermalSystemSizing = [Hardware.Reports.ThermalSystemSizing; ...
        HardwareSummary;PhaseSummary;PackageSummary];
    Hardware.Reports.SensitivityAnalysis = Hardware.Sensitivity;

end

    CaseHardware.(CaseKey) = Hardware;
    SizingFeasibility.Feasible(CaseIndex) = Hardware.Feasible;
    if ~Hardware.Feasible
        SizingFeasibility.Reason(CaseIndex) = string(Hardware.Design.Failure);
        CondenserCoolantHeat_W = nan(numel(EVAExports.Time_min),1);
        AirWarmerCoolantHeat_W = CondenserCoolantHeat_W;
    end
    EVAExports.(CaseKey).CondenserCoolantHeat_W = CondenserCoolantHeat_W;
    EVAExports.(CaseKey).AirWarmerCoolantHeat_W = AirWarmerCoolantHeat_W;
end

% Keep the off-nominal result at the original access path as well.
Hardware = CaseHardware.OffNominal;
Hardware.Cases = CaseHardware;
Hardware.BothCasesFeasible = all(SizingFeasibility.Feasible);
Hardware.SystemScreeningFeasible = Hardware.BothCasesFeasible && ...
    CaseHardware.Nominal.SystemScreeningFeasible && CaseHardware.OffNominal.SystemScreeningFeasible;
SelectedReports = struct();
if Hardware.BothCasesFeasible
    NominalDesign = CaseHardware.Nominal.Design;
    OffNominalDesign = CaseHardware.OffNominal.Design;
    NominalParts = CaseHardware.Nominal.Components.Summary;
    OffNominalParts = CaseHardware.OffNominal.Components.Summary;
    % Same condenser geometry per channel: compare installed channel count.
    % The air warmer is rated by conductance, and the tank by stored mass.
    Capability = [NominalDesign.SelectedSummary.Channels,OffNominalDesign.SelectedSummary.Channels; ...
        NominalDesign.AirWarmer.UA_W_K,OffNominalDesign.AirWarmer.UA_W_K; ...
        NominalParts.StoredWater_kg(3),OffNominalParts.StoredWater_kg(3)];
    [~,GoverningCase] = max(Capability,[],2);
    % For equal condenser size, retain the design with the colder root floor.
    if Capability(1,1)==Capability(1,2) && OffNominalDesign.RootFloor_C<NominalDesign.RootFloor_C
        GoverningCase(1) = 2;
    end
    ChosenParts = NominalParts;
    FromOffNominal = GoverningCase==2;
    ChosenParts(FromOffNominal,:) = OffNominalParts(FromOffNominal,:);
    ChosenParts.Capability = max(Capability,[],2);
    ChosenParts.CapabilityUnit = ["channels";"W/K";"kg"];
    RootFloors_C = [NominalDesign.RootFloor_C,OffNominalDesign.RootFloor_C];
    ChosenParts.CondenserRootFloor_C = [RootFloors_C(GoverningCase(1));NaN;NaN];
    Hardware.SelectedComponents = ChosenParts;
    CondenserCase = CaseKeys(GoverningCase(1));
    WarmerCase = CaseKeys(GoverningCase(2));
    TankCase = CaseKeys(GoverningCase(3));
    Hardware.SelectedComponentDesigns = struct( ...
        'Condenser',CaseHardware.(CondenserCase).Design.SelectedSummary, ...
        'AirWarmer',CaseHardware.(WarmerCase).Design.AirWarmer, ...
        'TankEnvelope_m',CaseHardware.(TankCase).Components.TankEnvelope_m, ...
        'StoredWater_kg',ChosenParts.StoredWater_kg(3));
    SelectedReports.ComponentSizing = ChosenParts;
else
    SelectedReports.Feasibility = SizingFeasibility;
end
Hardware.SizingFeasibility = SizingFeasibility;
Hardware.Reports = SelectedReports;
Data.Hardware = Hardware;
save(DataFile,'Data','-v7');

Nominal = EVAExports.Nominal;
OffNominal = EVAExports.OffNominal;
% Preserve the original top-level vectors for off-nominal consumers.
CondenserCoolantHeat_W = OffNominal.CondenserCoolantHeat_W;
AirWarmerCoolantHeat_W = OffNominal.AirWarmerCoolantHeat_W;
save(TransferFile,'Nominal','OffNominal','CondenserCoolantHeat_W','AirWarmerCoolantHeat_W','-append');

%% Report and plot only after calculations and data saving finish
Data_Functions.Reporting.printEVAReports(Hardware.Reports);
CaseReportNames = {'ComponentPerformance','PLSSAirAndWater','RefrigerantBranches', ...
    'ThermalSystemSizing','SensitivityAnalysis'};
for CaseIndex = 1:numel(CaseKeys)
    CaseReports = Hardware.Cases.(CaseKeys(CaseIndex)).Reports;
    AvailableReports = CaseReportNames(isfield(CaseReports,CaseReportNames));
    ReportsToPrint = struct();
    for ReportIndex = 1:numel(AvailableReports)
        ReportName = AvailableReports{ReportIndex};
        ReportsToPrint.(ReportName) = CaseReports.(ReportName);
    end
    fprintf('\n%s EVA sizing results\n',CaseLabels(CaseIndex));
    Data_Functions.Reporting.printEVAReports(ReportsToPrint);
end
if Inputs.PlotResults
    if CaseHardware.OffNominal.Feasible

        EVA_Design = Hardware.Design; EVA_Profile = Hardware.Profile;
        EVA_Sizing = Hardware.Inputs.Search; BodyMicroclimate = EVA.Inputs.Environment;
if isempty(EVA_Sizing.InitialSuitRH_percent)
    EVA_Sizing.InitialSuitRH_percent = BodyMicroclimate.RelativeHumidity_percent;
end
        State = Data_Functions.Reporting.summarizeEVAScenario(EVA.OffNominal.Physiology, EVA.Inputs);
        Moisture_Profile = EVA.OffNominal.Physiology;
        ZoneTemperatures_C = State.ZoneTemperatures_C; ZoneRH_percent = State.ZoneRH_percent;
        Moisture_Duration_min = Moisture_Profile.EndTime_min-Moisture_Profile.StartTime_min;
        EVA_Duration_min = sum(Moisture_Duration_min);
        AverageCondenserInlet_C = State.AverageCondenserInlet_C;
%% Suit-Air Liquid Storage and Phase Rates
        History = EVA_Design.SelectedHistory{1};
        figure(10); clf;
        set(gcf, 'Name', '10. Suit-Air Condensate', 'NumberTitle', 'off');
        tiledlayout(2, 1);
        nexttile;
        plot(EVA_Design.Time_min, History.RegionLiquidEnd_g, 'LineWidth', 1.2);
        ylabel('Retained liquid (g)'); legend('Head/neck', 'Torso/arms', 'Legs', 'Location', 'best'); grid on;
        nexttile;
        plot(EVA_Design.Time_min, [sum(History.Condensed_kg, 2), sum(History.Reevaporated_kg, 2)] * 1000 ...
            ./ (EVA_Profile.EndTime_min - EVA_Profile.StartTime_min), 'LineWidth', 1.2);
        ylabel('Phase rate (g/min)'); legend('Condensation', 'Re-evaporation', 'Location', 'best'); grid on;
        xlabel('EVA time (min)');
        sgtitle('Regional Condensate Storage and Phase Rates');

        % Temperature and RH along the Airflow Path
        % Regional values are zone means; the last point is the final leg outlet.
        % Spacing is schematic, not a physical distance along the suit.
        NodeLabels = {'Neck supply', 'Head/neck mean', 'Torso/arms mean', 'Leg zone mean', 'Leg outlet'};
        GradientTemperature_C = [BodyMicroclimate.AirTemperature_C, ...
            sum(ZoneTemperatures_C .* Moisture_Duration_min, 1) / EVA_Duration_min, AverageCondenserInlet_C];
        GradientRH_percent = [BodyMicroclimate.RelativeHumidity_percent, ...
            sum(ZoneRH_percent .* Moisture_Duration_min, 1) / EVA_Duration_min, ...
            sum(Moisture_Profile.CondenserInletRH_percent .* Moisture_Duration_min) / EVA_Duration_min];
        figure(11); clf;
        set(gcf, 'Name', '11. Suit Airflow', 'NumberTitle', 'off');
        tiledlayout(2, 1);
        sgtitle('Temperature and RH along Airflow Path in suit', 'FontSize', 16, 'FontWeight', 'bold');
        nexttile;
        plot(1:5, GradientTemperature_C, '-o', 'LineWidth', 1.5);
        xticks(1:5);
        xticklabels(NodeLabels);
        xlim([1, 5]);
        ylabel('Air temperature (C)');
        xlabel('JOS-3 Nodes');
        title('Time-Weighted Average Temperature along the Airflow Path');
        grid on;
        nexttile;
        plot(1:5, GradientRH_percent, '-o', 'LineWidth', 1.5);
        xticks(1:5);
        xticklabels(NodeLabels);
        xlim([1, 5]);
        ylabel('Relative humidity (%)');
        xlabel('JOS-3 Nodes');
        title('Time-Weighted Average RH along the Airflow Path');
        grid on;

%% Condenser Size-Temperature Trade
    end
    Design = Hardware.Design; SizeWeight = Hardware.Inputs.Search.SizeWeight;
    R = Design.SearchResults;
    figure(12); clf;
    set(gcf, 'Name', '12. Condenser Size-Temperature Trade', 'NumberTitle', 'off');
    if Design.Feasible
        F = R(R.Feasible, :);
        plot(F.RootFloor_C, F.CoreVolume_L, '-o', 'LineWidth', 1.3, 'MarkerSize', 5);
        hold on;
        plot(Design.RootFloor_C, Design.SelectedSummary.CoreVolume_L, 'gp', ...
            'MarkerSize', 12, 'MarkerFaceColor', 'g');
        hold off;
        xlabel('Minimum permitted fin-root temperature (C)'); ylabel('Condenser core volume (L)');
        legend('Minimum feasible size', 'Selected design', 'Location', 'northeast');
        title(sprintf('Size-Temperature Trade: Size Weight %.2f', SizeWeight));
    else
        % Compact failure summary remains available if no frontier exists.
        Labels = ["Supply target"; "Cold-outlet fog"; "Flow correlation"; "Air warmer"; "Other"];
        Group = 5 * ones(height(R), 1);
        Group(contains(R.Reason, 'target', 'IgnoreCase', true)) = 1;
        Group(contains(R.Reason, 'Cold', 'IgnoreCase', true) ...
            & contains(R.Reason, 'supersaturat', 'IgnoreCase', true)) = 2;
        Group(contains(R.Reason, 'laminar', 'IgnoreCase', true) ...
            | contains(R.Reason, 'correlation', 'IgnoreCase', true)) = 3;
        Group(contains(R.Reason, 'warmer', 'IgnoreCase', true) ...
            & ~contains(R.Reason, 'target missed', 'IgnoreCase', true)) = 4;
        barh(accumarray(Group, 1, [numel(Labels), 1]));
        yticks(1:numel(Labels)); yticklabels(Labels);
        xlabel('Rejected candidates'); title('No Feasible Design: Rejection Summary');
    end
    grid on;

    if CaseHardware.OffNominal.Feasible

%% RH Sizing - Graphs
        % Gas.Flow_CFM is the corresponding actual condenser-inlet flow at mean T/RH.

        % Full-EVA supply deviations: relative RH and absolute-temperature (kelvin) error.
        figure(13); clf;
        set(gcf, 'Name', '13. Supply Target Compliance', 'NumberTitle', 'off');
        tiledlayout(2, 1);
        History = EVA_Design.SelectedHistory{1};
        RHRelativeError_percent = 100 * History.RHError_percent / EVA_Sizing.SupplyRH_percent;
        TemperatureRelativeError_percent = 100 * History.TemperatureError_C ...
            ./ (EVA_Profile.SupplyTemperature_C + 273.15);
        RHRelativeTolerance_percent = repmat(100 * EVA_Sizing.RHTolerance_percent ...
            / EVA_Sizing.SupplyRH_percent, height(EVA_Profile), 1);
        TemperatureRelativeTolerance_percent = 100 * EVA_Sizing.TemperatureTolerance_C ...
            ./ (EVA_Profile.SupplyTemperature_C + 273.15);
        nexttile;
        plot(EVA_Design.Time_min, [RHRelativeError_percent, TemperatureRelativeError_percent], 'LineWidth', PresentationStyle.LineWidth);
        hold on;
        plot(EVA_Design.Time_min, [RHRelativeTolerance_percent, TemperatureRelativeTolerance_percent], '--', 'LineWidth', PresentationStyle.LineWidth);
        hold off;
        ylabel('Error relative to target (%)'); xlabel('EVA time (min)');
        legend('RH error', 'Temperature error (K basis)', 'RH tolerance', ...
            'Temperature tolerance (K basis)', 'Location', 'northeast'); grid on;
        nexttile;
        plot(EVA_Design.Time_min, [History.MaximumRH_percent, History.UncorrectedMaximumRH_percent], 'LineWidth', PresentationStyle.LineWidth);
        legend('Equilibrium RH', 'Before phase adjustment', 'Location', 'northeast');
        ylabel('Maximum regional/suit RH (%)'); xlabel('EVA time (min)'); grid on;
        sgtitle('Supply Target Compliance and Regional RH Diagnostics','FontWeight','bold');
        set(findall(gcf,'Type','axes'),'FontWeight','bold');
        set(findall(gcf,'Type','legend'),'FontWeight','bold');

%% Air Warmer - Graphs
        % Selected hardware basis: interval-average conditions.
        WarmerHistory = EVA_Design.SelectedHistory{1};
        figure(14); clf;
        set(gcf, 'Name', '14. Air Warmer EVA Performance', 'NumberTitle', 'off');
        tiledlayout(4, 1, 'TileSpacing', 'compact');
        nexttile;
        plot(EVA_Design.Time_min, WarmerHistory.Reheat_W, 'LineWidth', 1.3);
        ylabel('Heating (W thermal)');
        title('Air Warmer Heating Requirement');
        legend('Interval average', 'Location', 'best');
        grid on;
        nexttile;
        plot(EVA_Design.Time_min, [WarmerHistory.CondenserOutlet_C, ...
            WarmerHistory.ReheatedTemperature_C], 'LineWidth', 1.3);
        yline(BodyMicroclimate.AirTemperature_C, ':', 'Supply target', 'HandleVisibility', 'off');
        ylabel('Temperature (C)');
        title('Temperature Before and After Warming');
        ylim([min(WarmerHistory.CondenserOutlet_C) - 1, max(WarmerHistory.ReheatedTemperature_C) + 1]);
        legend('Warmer inlet', 'Warmer outlet', 'Location', 'best');
        grid on;
        nexttile;
        plot(EVA_Design.Time_min, [WarmerHistory.CondenserOutletRH_percent, ...
            WarmerHistory.ReheatedRH_percent], 'LineWidth', 1.3);
        yline(BodyMicroclimate.RelativeHumidity_percent, ':', 'Supply target', 'HandleVisibility', 'off');
        ylabel('Relative humidity (%)');
        title('RH Before and After Warming');
        WarmerRH = [WarmerHistory.CondenserOutletRH_percent; WarmerHistory.ReheatedRH_percent; ...
            BodyMicroclimate.RelativeHumidity_percent];
        ylim([max(0, min(WarmerRH) - 5), max(WarmerRH) + 5]);
        legend('Inlet interval average', 'Outlet interval average', 'Location', 'best');
        grid on;
        hold off;
        nexttile;
        RefrigerantHistory = EVA_Design.AirWarmer;
        plot(WarmerHistory.Instantaneous.Time_min, ...
            [RefrigerantHistory.RefrigerantFlow_kg_h,RefrigerantHistory.BypassRefrigerantFlow_kg_h], 'LineWidth', 1.3);
        ylabel('R-134a flow (kg/h)');
        title('High-Side R-134a Bypass Control'); grid on;
        legend('Reheater branch', 'Bypass', 'Location', 'best');
        xlabel('EVA time (min)');
        sgtitle('Air Warmer: Selected Outlet-Control Design');
    end

    Data_Functions.Reporting.stylePresentationFigures(10:14,PresentationStyle);

end

