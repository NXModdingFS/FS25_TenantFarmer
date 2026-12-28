-- Money types shown in the finances page
local modName = g_currentModName

-- rent the player pays to an NPC landlord
MoneyType.FIELD_LEASE = MoneyType.register("statisticFieldLease", "moneyTypeFieldLease", modName)
-- rent, crop shares and deposits the player receives from NPC tenants
MoneyType.FIELD_RENT = MoneyType.register("statisticFieldRent", "moneyTypeFieldRent", modName)
-- tenant right, surrender premiums and other end-of-tenancy settlements
MoneyType.TENANCY_COMPENSATION = MoneyType.register("statisticTenancyCompensation", "moneyTypeTenancyCompensation", modName)
