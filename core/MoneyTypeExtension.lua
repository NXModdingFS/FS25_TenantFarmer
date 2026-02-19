local modName = g_currentModName

-- Register custom money type for lease payments (player pays NPC to lease a field)
MoneyType.FIELD_LEASE = MoneyType.register("statisticFieldLease", "moneyTypeFieldLease", modName)

-- Register custom money type for rental income (NPC pays player for a rented-out field)
MoneyType.FIELD_RENT = MoneyType.register("statisticFieldRent", "moneyTypeFieldRent", modName)

if NXTenantFarmer and NXTenantFarmer.debug then
    print("--- MoneyTypeExtension: Registered MoneyType.FIELD_LEASE")
    print("--- MoneyTypeExtension: Registered MoneyType.FIELD_RENT")
end