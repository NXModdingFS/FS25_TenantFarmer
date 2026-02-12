FinanceStatsExtension = {}

-- Add our custom statistic to the list
table.insert(FinanceStats.statNames, "statisticFieldLease")
FinanceStats.statNameToIndex["statisticFieldLease"] = #FinanceStats.statNames

-- Override the FinanceStats constructor to add our localized name
function FinanceStatsExtension.new(self, superFunc, customMt)
    local returnValue = superFunc(self, customMt)
    
    -- Add localized name for our statistic
    FinanceStats.statNamesI18n["statisticFieldLease"] = g_i18n:getText("statisticFieldLease")
    
    if NXTenantFarmer and NXTenantFarmer.debug then
        print("--- FinanceStatsExtension: Added statisticFieldLease to finance tracking")
    end
    
    return returnValue
end

FinanceStats.new = Utils.overwrittenFunction(FinanceStats.new, FinanceStatsExtension.new)