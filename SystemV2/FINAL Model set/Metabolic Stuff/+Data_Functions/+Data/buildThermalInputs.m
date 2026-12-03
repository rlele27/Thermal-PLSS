function Inputs = buildThermalInputs(EVA)
% BUILDTHERMALINPUTS Export physical interval histories on a shared EVA clock.
% Row k applies from Time_min(k) to Time_min(k+1). The final row repeats
% the last interval's values to provide an endpoint for plotting.
Nominal = EVA.Nominal.Physiology;
OffNominal = EVA.OffNominal.Physiology;
% Snap substeps generated from different activity knots to the same clock.
NominalEdges_min = round([Nominal.StartTime_min; Nominal.EndTime_min(end)],9);
OffNominalEdges_min = round([OffNominal.StartTime_min; OffNominal.EndTime_min(end)],9);
assert(NominalEdges_min(1) == OffNominalEdges_min(1) && ...
    NominalEdges_min(end) == OffNominalEdges_min(end), ...
    'EVA:ThermalInputsTime','Both scenarios must cover the same EVA duration.');
Inputs.Time_min = union(NominalEdges_min,OffNominalEdges_min);
% The pump follows garment demand above its baseline. Any surplus takes
% the adiabatic LCG bypass.
LCG = EVA.Inputs.Environment.LCG;
Inputs.Nominal = branchHistory(Nominal,NominalEdges_min,Inputs.Time_min,LCG);
Inputs.OffNominal = branchHistory(OffNominal,OffNominalEdges_min,Inputs.Time_min,LCG);
end

function History = branchHistory(Profile,Edges_min,Time_min,LCG)
% Zero-order hold preserves activity transitions and interval heat loads.
Row = discretize(Time_min,Edges_min);
History.LCGInletTemperature_C = Profile.LCGInletTemperature_C(Row);
History.LCGOutletTemperature_C = Profile.LCGOutletTemperature_C(Row);
History.LCGMassFlow_kg_h = Profile.LCGMassFlow_kg_s(Row)*3600;
History.LCGCooling_W = Profile.LCGCooling_W(Row);
History.SupplyAirTemperature_C = Profile.SupplyAirTemperature_C(Row);
History.VaporToPLSS_g_min = Profile.VaporToPLSS_g_min(Row);
BaselineFlow_kg_h = LCG.PumpBaselineFlow_kg_h;
MaximumFlow_kg_h = LCG.Controller.MaximumFlow_kg_h;
assert(all(History.LCGMassFlow_kg_h >= 0 & ...
    History.LCGMassFlow_kg_h <= MaximumFlow_kg_h + eps(MaximumFlow_kg_h)), ...
    'EVA:ThermalInputsFlow','LCG flow must lie between zero and the pump limit.');
TotalFlow_kg_h = max(BaselineFlow_kg_h,History.LCGMassFlow_kg_h);
History.LCGBypassMassFlow_kg_h = TotalFlow_kg_h-History.LCGMassFlow_kg_h;
if ismember('HEXHeatRemoval_W',Profile.Properties.VariableNames)
    History.TotalWaterMassFlow_kg_h = Profile.TotalWaterMassFlow_kg_s(Row)*3600;
    History.CoolantWaterHEXInletMassFlow_kg_h = Profile.HEXWaterMassFlow_kg_s(Row)*3600;
    History.HEXBypassMassFlow_kg_h = Profile.HEXBypassMassFlow_kg_s(Row)*3600;
    History.HEXHeatRemoval_W = Profile.HEXHeatRemoval_W(Row);
    if ismember('WaterTankStartTemperatures_C',Profile.Properties.VariableNames)
        History.LCGToHeaderTemperature_C = Profile.WaterTankStartTemperatures_C(Row,1);
        History.HEXToPCMTemperature_C = Profile.WaterTankStartTemperatures_C(Row,2);
        History.PCMToHeaderTemperature_C = Profile.WaterTankStartTemperatures_C(Row,3);
        History.HeaderToLCGTemperature_C = Profile.WaterTankStartTemperatures_C(Row,4);
    end
    return;
end
History.CoolantWaterHEXInletMassFlow_kg_h = TotalFlow_kg_h;
end
