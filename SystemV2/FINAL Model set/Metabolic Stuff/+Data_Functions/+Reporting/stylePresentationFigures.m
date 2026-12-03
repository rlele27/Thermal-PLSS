function stylePresentationFigures(FigureNumbers,Style)
% Apply readable line weights and typography to the requested open figures.
for Number = FigureNumbers
    Fig = findall(groot,'Type','figure','Number',Number);
    if isempty(Fig), continue; end
    set(findall(Fig,'Type','axes'),'FontSize',Style.AxisFontSize, ...
        'LabelFontSizeMultiplier',1.1,'TitleFontSizeMultiplier',1.15,'LineWidth',1.1);
    set(findall(Fig,'Type','legend'),'FontSize',Style.AxisFontSize);
    for Kind = ["line","stair","constantline","bar","scatter"]
        Objects = findall(Fig,'Type',char(Kind));
        for Object = reshape(Objects,1,[])
            Object.LineWidth = max(Object.LineWidth,Style.LineWidth);
        end
    end
    Text = findall(Fig,'Type','text');
    for Label = reshape(Text,1,[])
        Label.FontSize = max(Label.FontSize,Style.AxisFontSize);
    end
end
end
