-- Adds the tenancy money types as rows of the finances statistics
local STATS = { "statisticFieldLease", "statisticFieldRent", "statisticTenancyCompensation" }

for _, name in ipairs(STATS) do
    if FinanceStats.statNameToIndex[name] == nil then
        table.insert(FinanceStats.statNames, name)
        FinanceStats.statNameToIndex[name] = #FinanceStats.statNames
    end
end

FinanceStats.new = Utils.overwrittenFunction(FinanceStats.new, function(self, superFunc, customMt)
    local result = superFunc(self, customMt)
    for _, name in ipairs(STATS) do
        FinanceStats.statNamesI18n[name] = g_i18n:getText(name)
    end
    return result
end)
