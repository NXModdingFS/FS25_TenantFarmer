-- ============================================================================
-- TenancyUtil.lua
-- Shared helpers: text, money, calendar, fields, crops, crop values.
-- Only reads plain fields on Giants objects; never drives mission getters.
-- ============================================================================

NXTenancyUtil = {}
local U = NXTenancyUtil
local C = NXTenancyConfig

U.debug = false

function U.log(fmt, ...)
    print(string.format("[TenantFarmer] " .. fmt, ...))
end

function U.dlog(fmt, ...)
    if U.debug then
        print(string.format("[TenantFarmer] " .. fmt, ...))
    end
end

-- ---------------------------------------------------------------------------
-- Text
-- ---------------------------------------------------------------------------
function U.text(key, ...)
    local s = key
    if g_i18n ~= nil and g_i18n:hasText(key) then
        s = g_i18n:getText(key)
    end
    if select("#", ...) > 0 then
        local ok, res = pcall(string.format, s, ...)
        if ok then return res end
    end
    return s
end

function U.money(v)
    if g_i18n == nil then return tostring(math.floor(v or 0)) end
    return g_i18n:formatMoney(v or 0, 0, true, true)
end

function U.area(ha)
    if g_i18n == nil then return string.format("%.2f ha", ha or 0) end
    return string.format("%.2f %s", g_i18n:getArea(ha or 0), g_i18n:getAreaUnit())
end

function U.months(n)
    n = math.max(0, math.floor(n or 0))
    if n >= 12 and n % 12 == 0 then
        local y = n / 12
        return U.text(y == 1 and "nxt_one_year" or "nxt_n_years", y)
    end
    return U.text(n == 1 and "nxt_one_month" or "nxt_n_months", n)
end

function U.grade(value, thresholds)
    -- thresholds: {A, B, C}; below C = D
    if value >= thresholds[1] then return "A" end
    if value >= thresholds[2] then return "B" end
    if value >= thresholds[3] then return "C" end
    return "D"
end

function U.reliabilityGrade(r) return U.grade(r, { 0.93, 0.86, 0.78 }) end
function U.skillGrade(s)       return U.grade(s, { 1.05, 0.98, 0.90 }) end
function U.careGrade(c)        return U.grade(c, { 0.88, 0.76, 0.62 }) end

function U.notify(text, kind)
    if g_currentMission == nil or g_currentMission.addIngameNotification == nil or FSBaseMission == nil then
        return
    end
    local t = FSBaseMission["INGAME_NOTIFICATION_" .. (kind or "INFO")] or FSBaseMission.INGAME_NOTIFICATION_INFO
    g_currentMission:addIngameNotification(t, text)
end

-- ---------------------------------------------------------------------------
-- Random
-- ---------------------------------------------------------------------------
function U.randRange(a, b)
    return a + (b - a) * math.random()
end

function U.weightedIndex(weights)
    local total = 0
    for _, w in pairs(weights) do total = total + w end
    local r = math.random() * total
    local acc = 0
    for i, w in pairs(weights) do
        acc = acc + w
        if r <= acc then return i end
    end
    return next(weights)
end

function U.clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

-- ---------------------------------------------------------------------------
-- Calendar
-- ---------------------------------------------------------------------------
function U.currentPeriod()
    local env = g_currentMission ~= nil and g_currentMission.environment or nil
    return (env ~= nil and env.currentPeriod) or 1
end

-- period n months after `period` (1..12)
function U.periodAfter(period, n)
    return ((period - 1 + n) % 12) + 1
end

function U.periodName(period)
    if g_i18n ~= nil and g_i18n.formatPeriod ~= nil then
        local ok, s = pcall(g_i18n.formatPeriod, g_i18n, period, false)
        if ok and s ~= nil then return s end
    end
    return tostring(period)
end

function U.isRentDay(schedule, period)
    local days = C.RENT_DAYS[schedule] or C.RENT_DAYS[C.PAY_MONTHLY]
    return days[period] == true
end

-- Months from `period` until the next rent day (>= 1). An instalment paid on
-- a rent day (or at signing) covers exactly this many months.
function U.monthsToNextRentDay(schedule, period)
    for k = 1, 12 do
        if U.isRentDay(schedule, U.periodAfter(period, k)) then
            return k
        end
    end
    return 12
end

-- ---------------------------------------------------------------------------
-- Farmland / field
-- ---------------------------------------------------------------------------
local fieldByFarmland = nil

function U.resetCaches()
    fieldByFarmland = nil
end

function U.getFarmland(farmlandId)
    if g_farmlandManager == nil or farmlandId == nil then return nil end
    return g_farmlandManager:getFarmlandById(farmlandId)
end

function U.getField(farmland)
    if farmland == nil then return nil end
    if farmland.field ~= nil then return farmland.field end
    if fieldByFarmland == nil then
        fieldByFarmland = {}
        local fields = g_fieldManager ~= nil and g_fieldManager.fields or nil
        if fields ~= nil then
            for _, f in pairs(fields) do
                if f.farmland ~= nil and f.farmland.id ~= nil then
                    fieldByFarmland[f.farmland.id] = f
                end
            end
        end
    end
    return fieldByFarmland[farmland.id]
end

function U.fieldAreaHa(farmland)
    local field = U.getField(farmland)
    if field ~= nil and field.areaHa ~= nil and field.areaHa > 0 then
        return field.areaHa
    end
    return 0
end

function U.getOwner(farmlandId)
    if g_farmlandManager == nil then return nil end
    return g_farmlandManager:getFarmlandOwner(farmlandId)
end

function U.isNpcOwned(farmlandId)
    local owner = U.getOwner(farmlandId)
    return owner == nil or owner == FarmlandManager.NO_OWNER_FARM_ID
        or owner == AccessHandler.EVERYONE or owner == AccessHandler.NOBODY
end

function U.npcName(farmland)
    if farmland ~= nil and farmland.getNPC ~= nil then
        local ok, npc = pcall(farmland.getNPC, farmland)
        if ok and npc ~= nil and npc.title ~= nil then
            return npc.title
        end
    end
    return U.text("nxt_npc_estate")
end

function U.farmName(farmId)
    if g_farmManager == nil then return "?" end
    local farm = g_farmManager:getFarmById(farmId)
    if farm ~= nil and farm.name ~= nil then return farm.name end
    return U.text("nxt_you")
end

function U.playerFarmId()
    if g_currentMission == nil then return nil end
    return g_currentMission:getFarmId()
end

function U.setOwnership(farmlandId, farmId)
    local previous = U.getOwner(farmlandId)
    g_farmlandManager:setLandOwnership(farmlandId, farmId)
    if g_messageCenter ~= nil then
        if previous ~= nil and previous ~= FarmlandManager.NO_OWNER_FARM_ID then
            g_messageCenter:publish(MessageType.FARM_PROPERTY_CHANGED, previous)
        end
        if farmId ~= FarmlandManager.NO_OWNER_FARM_ID then
            g_messageCenter:publish(MessageType.FARM_PROPERTY_CHANGED, farmId)
        end
    end
end

-- ---------------------------------------------------------------------------
-- Crops
-- ---------------------------------------------------------------------------

-- returns fruitType (table) or nil, growthState
function U.sampleCrop(farmland)
    local field = U.getField(farmland)
    if field == nil then return nil, nil end
    local x, z
    if field.getCenterOfFieldWorldPosition ~= nil then
        local ok, a, b = pcall(field.getCenterOfFieldWorldPosition, field)
        if ok then x, z = a, b end
    end
    if x == nil then
        x, z = field.posX, field.posZ
    end
    if x == nil then return nil, nil end
    local index, growth = FSDensityMapUtil.getFruitTypeIndexAtWorldPos(x, z)
    if index == nil or g_fruitTypeManager == nil then return nil, nil end
    return g_fruitTypeManager:getFruitTypeByIndex(index), growth
end

function U.isHarvestable(ft, growth)
    if ft == nil or growth == nil then return false end
    return ft.minHarvestingGrowthState ~= nil and growth >= ft.minHarvestingGrowthState
        and growth <= ft.maxHarvestingGrowthState
end

-- 0..1, how far the crop is towards harvest
function U.growthFraction(ft, growth)
    if ft == nil or growth == nil or ft.minHarvestingGrowthState == nil or ft.minHarvestingGrowthState <= 0 then
        return 0
    end
    return U.clamp(growth / ft.minHarvestingGrowthState, 0, 1)
end

function U.cropName(ft)
    if ft ~= nil and ft.fillType ~= nil and ft.fillType.title ~= nil then
        return ft.fillType.title
    end
    return "--"
end

function U.cropIcon(ft)
    if ft ~= nil and ft.fillType ~= nil then
        return ft.fillType.hudOverlayFilename
    end
    return nil
end

function U.growthStateText(ft, growth)
    if ft == nil or growth == nil then return "--" end
    local minHarvest = ft.minHarvestingGrowthState
    local maxHarvest = ft.maxHarvestingGrowthState
    local maxGrowing = minHarvest - 1
    local withered   = maxHarvest + 1
    if ft.minPreparingGrowthState ~= nil and ft.minPreparingGrowthState >= 0 then
        maxGrowing = math.min(maxGrowing, ft.minPreparingGrowthState - 1)
    end
    if ft.maxPreparingGrowthState ~= nil and ft.maxPreparingGrowthState >= 0 then
        withered = ft.maxPreparingGrowthState + 1
    end

    if growth == ft.cutState then
        return g_i18n:getText("ui_growthMapCut")
    elseif growth == withered then
        return g_i18n:getText("ui_growthMapWithered")
    elseif growth > 0 and growth <= maxGrowing then
        return g_i18n:getText("ui_growthMapGrowing") .. string.format(" (%d/%d)", growth, minHarvest)
    elseif ft.minPreparingGrowthState ~= nil and ft.minPreparingGrowthState >= 0
        and growth >= ft.minPreparingGrowthState and growth <= ft.maxPreparingGrowthState then
        return g_i18n:getText("ui_growthMapReadyToPrepareForHarvest")
    elseif growth >= minHarvest and growth <= maxHarvest then
        return g_i18n:getText("ui_growthMapReadyToHarvest")
    end
    return "--"
end

-- ---------------------------------------------------------------------------
-- Contracts
-- ---------------------------------------------------------------------------
-- What a contract pays. FS25 leaves mission.reward at 0 and works the value
-- out in getReward() (base + rate per ha x area x difficulty).
function U.missionReward(mission)
    if mission == nil then return 0 end
    if mission.getReward ~= nil then
        local ok, r = pcall(mission.getReward, mission)
        if ok and type(r) == "number" and r > 0 then return r end
    end
    if type(mission.reward) == "number" then return mission.reward end
    return 0
end

-- ---------------------------------------------------------------------------
-- Crop economics
-- ---------------------------------------------------------------------------
local function priceMultiplier()
    if EconomyManager ~= nil and EconomyManager.getPriceMultiplier ~= nil then
        local ok, m = pcall(EconomyManager.getPriceMultiplier)
        if ok and type(m) == "number" and m > 0 then return m end
    end
    return 1
end

function U.pricePerLiter(fillType)
    if fillType == nil then return C.FALLBACK_PRICE_PER_LITER end
    local p = fillType.pricePerLiter
    if type(p) ~= "number" or p <= 0 then
        p = C.FALLBACK_PRICE_PER_LITER
    end
    return p * priceMultiplier()
end

-- Gross revenue per hectare for an average farmer growing `ft`
function U.grossPerHa(ft)
    local lpsqm = (ft ~= nil and type(ft.literPerSqm) == "number" and ft.literPerSqm > 0)
        and ft.literPerSqm or C.FALLBACK_LITER_PER_SQM
    local price = U.pricePerLiter(ft ~= nil and ft.fillType or nil)
    return lpsqm * 10000 * price
end

function U.referenceGrossPerHa()
    if g_fruitTypeManager ~= nil and g_fillTypeManager ~= nil then
        local ftIndex = g_fillTypeManager:getFillTypeIndexByName(C.REFERENCE_FILLTYPE)
        if ftIndex ~= nil and g_fruitTypeManager.getFruitTypeByFillTypeIndex ~= nil then
            local ok, ft = pcall(g_fruitTypeManager.getFruitTypeByFillTypeIndex, g_fruitTypeManager, ftIndex)
            if ok and ft ~= nil then
                return U.grossPerHa(ft)
            end
        end
    end
    return U.grossPerHa(nil)
end

-- Value of a growing crop the outgoing tenant leaves in the ground
-- (tenant right / Schedule 8 style valuation).
function U.tenantRightValue(farmland)
    local ft, growth = U.sampleCrop(farmland)
    if ft == nil or growth == nil or growth <= 0 then return 0 end
    if growth == ft.cutState then return 0 end
    if growth > (ft.maxHarvestingGrowthState or 0) then return 0 end   -- withered
    local frac = U.growthFraction(ft, growth)
    local gross = U.grossPerHa(ft) * U.fieldAreaHa(farmland)
    return math.floor(gross * (C.TENANT_RIGHT_BASE + C.TENANT_RIGHT_GROWTH * frac))
end
