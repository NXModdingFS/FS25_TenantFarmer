FinanceStatsExtension = {}

-- Add our custom statistics to the list
table.insert(FinanceStats.statNames, "statisticFieldLease")
FinanceStats.statNameToIndex["statisticFieldLease"] = #FinanceStats.statNames

table.insert(FinanceStats.statNames, "statisticFieldRent")
FinanceStats.statNameToIndex["statisticFieldRent"] = #FinanceStats.statNames

-- Override the FinanceStats constructor to add our localized names
function FinanceStatsExtension.new(self, superFunc, customMt)
    local returnValue = superFunc(self, customMt)
    
    -- Add localized names for our statistics
    FinanceStats.statNamesI18n["statisticFieldLease"] = g_i18n:getText("statisticFieldLease")
    FinanceStats.statNamesI18n["statisticFieldRent"]  = g_i18n:getText("statisticFieldRent")
    
    if NXTenantFarmer and NXTenantFarmer.debug then
        print("--- FinanceStatsExtension: Added statisticFieldLease and statisticFieldRent to finance tracking")
    end
    
    return returnValue
end

FinanceStats.new = Utils.overwrittenFunction(FinanceStats.new, FinanceStatsExtension.new)