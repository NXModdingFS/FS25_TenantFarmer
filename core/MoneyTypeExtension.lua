local modName = g_currentModName

-- Register custom money type for lease payments
MoneyType.FIELD_LEASE = MoneyType.register("statisticFieldLease", "moneyTypeFieldLease", modName)

if NXTenantFarmer and NXTenantFarmer.debug then
    print("--- MoneyTypeExtension: Registered MoneyType.FIELD_LEASE")
end