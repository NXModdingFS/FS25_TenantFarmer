TenantManager = {}
TenantManager.name = "TenantManager"
TenantManager.debug = true

function TenantManager:new()
    local self = setmetatable({}, { __index = TenantManager })
    
    if TenantManager.debug then
        print("--- TenantManager initialized")
    end
    
    return self
end

--- Fetch all fields where the player is the tenant (has an active lease)
-- @return table Array of tenant field entries
function TenantManager:fetchTenantFields()
    local tenantFields = {}
    
    if not g_leaseManager then
        if TenantManager.debug then
            print("--- TenantManager: g_leaseManager not found")
        end
        return tenantFields
    end
    
    local playerFarmId = g_currentMission:getFarmId()
    
    -- Get all active leases (now from global manager using new architecture)
    local activeLeases = g_leaseManager.fieldLeaseAgreements
    
    for farmlandId, leaseAgreement in pairs(activeLeases) do
        -- Only include leases where the player is the tenant
        if leaseAgreement.farmId == playerFarmId then
            local farmland = g_farmlandManager:getFarmlandById(farmlandId)
            
            if farmland and farmland.showOnFarmlandsScreen then
                local entry = self:createTenantFieldEntry(farmland, leaseAgreement)
                table.insert(tenantFields, entry)
            end
        end
    end
    
    if TenantManager.debug then
        print(string.format("--- TenantManager: Found %d tenant fields", #tenantFields))
    end
    
    return tenantFields
end

--- Create a tenant field entry with all required information
-- @param farmland table The farmland object
-- @param leaseAgreement FieldLeaseAgreement The lease agreement object
-- @return table The tenant field entry
function TenantManager:createTenantFieldEntry(farmland, leaseAgreement)
    local entry = {
        farmland = farmland,
        lease = leaseAgreement,  -- Now a FieldLeaseAgreement object
        farmlandArea = farmland.areaInHa,
        monthlyPrice = leaseAgreement.price,  -- ✅ Use .price from FieldLeaseAgreement
        duration = leaseAgreement.duration,
        startMonth = 0  -- Not tracking start month in new architecture
    }
    
    -- Get owner information (should be NPC)
    local ownerName, ownerColor = self:getOwnerInfo(farmland, leaseAgreement)
    entry.ownerName = ownerName
    entry.ownerColor = ownerColor
    
    -- Tenant is always "You"
    entry.tenantName = g_i18n:getText("ownerYou")
    
    -- Get field information if it exists
    if farmland.field ~= nil then
        entry.fieldArea = farmland.field.areaHa
        
        -- Get crop information
        local x, z = farmland.field:getCenterOfFieldWorldPosition()
        local fruitTypeIndexPos, growthState = FSDensityMapUtil.getFruitTypeIndexAtWorldPos(x, z)
        
        if fruitTypeIndexPos ~= nil then
            local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndexPos)
            entry.cropName = fruitType.fillType.title
            entry.growthState = growthState
            entry.fruitType = fruitType
        else
            entry.cropName = "--"
            entry.growthState = nil
            entry.fruitType = nil
        end
    else
        entry.fieldArea = nil
        entry.cropName = "--"
        entry.growthState = nil
        entry.fruitType = nil
    end
    
    return entry
end

--- Get owner information for a farmland
-- @param farmland table The farmland object
-- @param leaseAgreement FieldLeaseAgreement The lease agreement (optional)
-- @return string ownerName The owner's name
-- @return table ownerColor The owner's color
function TenantManager:getOwnerInfo(farmland, leaseAgreement)
    -- If we have a lease agreement, use the original owner
    local ownerFarmId = leaseAgreement and leaseAgreement.originalOwner or farmland.farmId
    local ownerName = ""
    local ownerColor = { 0.9, 0.7, 0.3, 1 } -- Default NPC color
    
    if ownerFarmId == AccessHandler.EVERYONE or ownerFarmId == AccessHandler.NOBODY or ownerFarmId == FarmlandManager.NO_OWNER_FARM_ID then
        local npc = farmland:getNPC()
        if npc ~= nil then
            ownerName = "NPC-" .. npc.title
        else
            ownerName = "NPC"
        end
    else
        local farm = g_farmManager:getFarmById(ownerFarmId)
        if farm ~= nil then
            ownerName = farm.name
            ownerColor = Farm.COLORS[farm.color]
        else
            ownerName = "NPC"
        end
    end
    
    return ownerName, ownerColor
end

--- Get formatted lease cost string
-- @param lease table/FieldLeaseAgreement The lease information or entry
-- @return string Formatted lease cost
function TenantManager:getFormattedLeaseCost(lease)
    local price = lease.price or lease.monthlyPrice  -- Support both object types
    return g_i18n:formatMoney(price, 0, true, true) .. "/mo"
end

--- Get lease duration text
-- @param lease table The lease information
-- @return string Formatted duration text
function TenantManager:getLeaseDuration(lease)
    if lease.duration == 1 then
        return "1 " .. g_i18n:getText("ui_month")
    else
        return lease.duration .. " " .. g_i18n:getText("ui_months")
    end
end

--- Get total amount paid so far
-- @param lease table/FieldLeaseAgreement The lease information or entry
-- @return number Total paid
function TenantManager:getTotalPaid(lease)
    local price = lease.price or lease.monthlyPrice  -- Support both object types
    local duration = lease.duration or 0
    
    -- ✅ FIX: Add 1 to duration to account for the initial payment
    -- When a lease is created:
    -- - duration = 0
    -- - but you've already paid the first month
    -- After each period change:
    -- - payment is made
    -- - duration increments
    -- So total payments = duration + 1 (the initial payment)
    return price * (duration + 1)
end

--- Get crop info for a tenant field (similar to FieldManager)
-- @param entry table The tenant field entry
-- @return string cropName
-- @return string stateText
-- @return string iconFile
function TenantManager:getCropInfo(entry)
    local cropName = entry.cropName or "--"
    local stateText = "--"
    local iconFile = nil
    
    if not entry.fruitType or not entry.farmland.field then
        return cropName, stateText, iconFile
    end
    
    local ft = entry.fruitType
    local growthState = entry.growthState
    
    cropName = ft.fillType.title
    iconFile = ft.fillType.hudOverlayFilename
    
    local minHarvest = ft.minHarvestingGrowthState
    local maxHarvest = ft.maxHarvestingGrowthState
    local maxGrowing = maxHarvest
    local withered = ft.maxHarvestingGrowthState + 1
    
    if ft.minPreparingGrowthState >= 0 then
        maxGrowing = math.min(maxGrowing, ft.minPreparingGrowthState - 1)
    end
    if ft.maxPreparingGrowthState >= 0 then
        withered = ft.maxPreparingGrowthState + 1
    end
    
    if growthState == ft.cutState then
        stateText = g_i18n:getText("ui_growthMapCut")
    elseif growthState == withered then
        stateText = g_i18n:getText("ui_growthMapWithered")
    elseif growthState > 0 and growthState <= maxGrowing then
        stateText = g_i18n:getText("ui_growthMapGrowing")
                  .. " (" .. tostring(growthState) .. " / " .. tostring(maxHarvest) .. ")"
    elseif ft.minPreparingGrowthState >= 0
       and ft.minPreparingGrowthState <= growthState
       and growthState <= ft.maxPreparingGrowthState then
        stateText = g_i18n:getText("ui_growthMapReadyToPrepareForHarvest")
    elseif minHarvest <= growthState and growthState <= maxHarvest then
        stateText = g_i18n:getText("ui_growthMapReadyToHarvest")
    end
    
    return cropName, stateText, iconFile
end

--- Get statistics for tenant fields
-- @param tenantFields table Array of tenant field entries
-- @return table Statistics
function TenantManager:getTenantStatistics(tenantFields)
    local totalFields = #tenantFields
    local totalArea = 0
    local totalMonthlyRent = 0
    local totalPaid = 0
    
    for _, entry in ipairs(tenantFields) do
        totalArea = totalArea + entry.farmlandArea
        totalMonthlyRent = totalMonthlyRent + entry.monthlyPrice
        totalPaid = totalPaid + self:getTotalPaid(entry.lease)
    end
    
    return {
        totalFields = totalFields,
        totalArea = totalArea,
        totalMonthlyRent = totalMonthlyRent,
        totalPaid = totalPaid
    }
end

if TenantManager.debug then
    print("--- TenantManager loaded")
end