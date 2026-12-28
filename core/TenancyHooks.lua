-- ============================================================================
-- TenancyHooks.lua
-- Hooks into base-game screens:
--   * map: nobody may SELL land they only rent, and nobody may BUY land that
--     is let to an NPC tenant (it still belongs to its landlord)
--   * field info HUD: landlord / tenant / rent lines
-- ============================================================================

local C = NXTenancyConfig
local U = NXTenancyUtil

-- ---------------------------------------------------------------------------
-- Map buy / sell buttons
-- InGameMenuMapFrame:setMapInputContext(enterVehicle, resetVehicle, sellVehicle,
--     visitPlace, setMarker, removeMarker, buyFarmland, sellFarmland, manage)
-- ---------------------------------------------------------------------------
local ARG_BUY_FARMLAND  = 7
local ARG_SELL_FARMLAND = 8

local function setMapInputContext(self, superFunc, ...)
    local args = { ... }
    local n = select("#", ...)
    local farmland = self.selectedFarmland
    if g_nxTenancy ~= nil and farmland ~= nil and farmland.id ~= nil then
        local a = g_nxTenancy:getAgreementByFarmland(farmland.id)
        if a ~= nil then
            if a.direction == C.DIR_IN then
                args[ARG_SELL_FARMLAND] = false   -- a tenant cannot sell the landlord's land
            else
                args[ARG_BUY_FARMLAND] = false    -- let land is not for sale
            end
        end
    end
    return superFunc(self, unpack(args, 1, math.max(n, ARG_SELL_FARMLAND)))
end

if InGameMenuMapFrame ~= nil and InGameMenuMapFrame.setMapInputContext ~= nil then
    InGameMenuMapFrame.setMapInputContext = Utils.overwrittenFunction(
        InGameMenuMapFrame.setMapInputContext, setMapInputContext)
end

-- ---------------------------------------------------------------------------
-- Field info HUD
-- ---------------------------------------------------------------------------
local function fieldAddFarmland(self, data, box)
    if g_nxTenancy == nil or data == nil or data.farmlandId == nil or box == nil then return end
    local a = g_nxTenancy:getAgreementByFarmland(data.farmlandId)
    if a == nil then return end

    local m = g_nxTenancy
    if a.direction == C.DIR_IN then
        box:addLine(U.text("nxt_hud_landlord"), a.counterpartyName)
        box:addLine(U.text("nxt_hud_tenant"), U.farmName(a.tenantFarmId))
    else
        box:addLine(U.text("nxt_hud_landlord"), U.farmName(a.landlordFarmId))
        box:addLine(U.text("nxt_hud_tenant"), a.counterpartyName)
    end
    if a.rentType == C.RENT_CROP_SHARE then
        box:addLine(U.text("nxt_hud_rent"), U.text("nxt_share_pct", a.sharePct))
    else
        box:addLine(U.text("nxt_hud_rent"), U.money(a.annualRent) .. U.text("nxt_per_year"))
    end
    if a.noticeEndMonth >= 0 then
        box:addLine(U.text("nxt_hud_notice"), U.months(a.noticeEndMonth - m.monthCounter))
    end
end

if PlayerHUDUpdater ~= nil and PlayerHUDUpdater.fieldAddFarmland ~= nil then
    PlayerHUDUpdater.fieldAddFarmland = Utils.appendedFunction(PlayerHUDUpdater.fieldAddFarmland, fieldAddFarmland)
end
